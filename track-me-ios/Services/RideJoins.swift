import CoreLocation
import Foundation
import SwiftData

/// A projection over originals. No synthetic Ride is ever inserted, uploaded, or awarded.
nonisolated struct JoinedActivity: Identifiable {
    let id: String
    let legs: [Ride]
    let gaps: [Int64]

    var meters: Double { legs.reduce(0) { $0 + $1.aggregateSnapshot.distanceMeters } }
    var eligible: [Ride] { legs.filter { RideSource.earnsProgress($0.source) && $0.qualifiesForStats } }
    var creditedMeters: Double { eligible.reduce(0) { $0 + $1.aggregateSnapshot.distanceMeters } }

    static func accepts(gap: TimeInterval, meters: Double) -> Bool {
        (0...3600).contains(gap) && (0...100).contains(meters)
    }

    static func preview(_ rides: [Ride], id: String = UUID().uuidString) -> Self? {
        let legs = rides.sorted { $0.startTime < $1.startTime }
        guard legs.count >= 2, Set(legs.map(\.joinKey)).count == legs.count,
              let first = legs.first, RidePersona(rawValue: first.persona) != nil else { return nil }
        var gaps = [Int64]()
        var previous: (Date, GPSPoint)?
        for ride in legs {
            guard ride.persona == first.persona, !ride.pendingDelete, !ride.isSample,
                  let end = ride.endTime, end > ride.startTime,
                  let points = ride.points,
                  let startPoint = points.min(by: { $0.timestamp < $1.timestamp }),
                  let endPoint = points.max(by: { $0.timestamp < $1.timestamp }),
                  CLLocationCoordinate2DIsValid(startPoint.rawCoordinate),
                  CLLocationCoordinate2DIsValid(endPoint.rawCoordinate) else { return nil }
            if let (finish, last) = previous {
                let gap = ride.startTime.timeIntervalSince(finish)
                let from = CLLocation(latitude: last.latitude, longitude: last.longitude)
                let to = CLLocation(latitude: startPoint.latitude, longitude: startPoint.longitude)
                guard last.timestamp < startPoint.timestamp,
                      accepts(gap: gap, meters: from.distance(from: to)) else { return nil }
                gaps.append(Int64((gap * 1000).rounded()))
            }
            previous = (end, endPoint)
        }
        return Self(id: id, legs: legs, gaps: gaps)
    }
}

extension Ride {
    nonisolated var joinKey: String { firestoreId ?? id.uuidString }
}

nonisolated enum RideJoins {
    enum Failure: Error { case invalid, unavailable }

    static var enabled: Bool { FeatureFlagsManager.shared.isEnabled(.rxJoinRides) }

    static func active(in context: ModelContext, rides: [Ride], enabled: Bool = RideJoins.enabled) throws -> [JoinedActivity] {
        guard enabled else { return [] }
        let groups = try context.fetch(FetchDescriptor<RideGroup>(predicate: #Predicate { $0.isActive }))
        guard !groups.isEmpty else { return [] }
        let links = Dictionary(grouping: try context.fetch(FetchDescriptor<RideGroupLeg>()), by: \.groupId)
        let byKey = Dictionary(grouping: rides, by: \.joinKey)
        return groups.compactMap { group in
            guard group.schemaVersion == 1, let membership = links[group.groupId], membership.count > 1,
                  let data = group.seamsJson.data(using: .utf8),
                  let gaps = try? JSONDecoder().decode([Int64].self, from: data),
                  gaps.count == membership.count - 1 else { return nil }
            let legs = membership.sorted { $0.legOrder < $1.legOrder }.compactMap { link -> Ride? in
                guard let matches = byKey[link.sourceRideId], matches.count == 1, let ride = matches.first,
                      !ride.pendingDelete, !ride.isSample, ride.endTime != nil,
                      ride.persona == group.persona else { return nil }
                return ride
            }
            guard legs.count == membership.count else { return nil }
            return JoinedActivity(id: group.groupId, legs: legs, gaps: gaps)
        }
    }

    @MainActor static func join(_ ids: Set<UUID>, in container: ModelContainer) throws {
        guard enabled else { throw Failure.unavailable }
        try persist(ids, in: container)
        changed(created: true, legs: ids.count)
    }

    @MainActor static func persist(_ ids: Set<UUID>, in container: ModelContainer) throws {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let rides = try context.fetch(FetchDescriptor<Ride>(predicate: #Predicate { ids.contains($0.id) }))
        let used = Set(try context.fetch(FetchDescriptor<RideGroupLeg>()).map(\.sourceRideId))
        guard rides.count == ids.count, let joined = JoinedActivity.preview(rides),
              used.isDisjoint(with: joined.legs.map(\.joinKey)) else { throw Failure.invalid }
        let seams = String(decoding: try JSONEncoder().encode(joined.gaps), as: UTF8.self)
        context.insert(RideGroup(groupId: joined.id, persona: joined.legs[0].persona, seamsJson: seams))
        for (index, ride) in joined.legs.enumerated() {
            context.insert(RideGroupLeg(sourceRideId: ride.joinKey, groupId: joined.id, legOrder: index))
        }
        try context.save()
    }

    @MainActor static func undo(_ id: String, in container: ModelContainer) throws {
        guard enabled else { throw Failure.unavailable }
        let count = try retire(id, in: container)
        if count > 0 { changed(created: false, legs: count) }
    }

    @MainActor static func retire(_ id: String, in container: ModelContainer) throws -> Int {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        guard let group = try context.fetch(FetchDescriptor<RideGroup>(
            predicate: #Predicate { $0.groupId == id && $0.isActive })).first else { return 0 }
        let links = try context.fetch(FetchDescriptor<RideGroupLeg>(predicate: #Predicate { $0.groupId == id }))
        for link in links { context.delete(link) }
        group.isSynced = false
        group.isActive = false
        group.updatedAt = max(Date(), group.updatedAt.addingTimeInterval(0.001))
        group.seamsJson = "[]"
        try context.save()
        return links.count
    }

    @MainActor private static func changed(created: Bool, legs: Int) {
        TelemetryManager.shared.trackRideJoin(created: created, legs: legs)
        HomeDashboardRepository.shared.invalidate()
        FirestoreSyncManager.shared.syncPeriodic { _ in }
    }
}
