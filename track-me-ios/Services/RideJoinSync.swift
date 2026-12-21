import FirebaseAuth
import FirebaseFirestore
import Foundation
import SwiftData

/// The id is immutable. Undo is a permanent tombstone; a later re-join gets a fresh UUID.
nonisolated struct RideJoinRecord: Equatable, Sendable {
    let id: String
    let persona: String
    let created: Int64
    let updated: Int64
    let active: Bool
    let sources: [String]
    let seams: String
    let imported: [String]

    init?(id: String, fields: [String: Any]) {
        guard fields["schemaVersion"] as? Int == 1,
              let persona = fields["persona"] as? String,
              RidePersona(rawValue: persona) != nil,
              let created = fields["createdAtMillis"] as? Int64,
              let updated = fields["updatedAtMillis"] as? Int64,
              let active = fields["isActive"] as? Bool,
              let sources = fields["sourceRideIds"] as? [String],
              let seams = fields["seamsJson"] as? String,
              let gaps = try? JSONDecoder().decode([Int64].self, from: Data(seams.utf8)),
              !active || (sources.count >= 2 && sources.count == Set(sources).count
                && gaps.count == sources.count - 1 && gaps.allSatisfy { (0...3_600_000).contains($0) }),
              sources.allSatisfy({ !$0.isEmpty && !$0.contains("/") && $0 != "." && $0 != ".." }) else { return nil }
        self.id = id
        self.persona = persona
        self.created = created
        self.updated = updated
        self.active = active
        self.sources = active ? sources : []
        self.seams = seams
        self.imported = (fields["importedSourceRideIds"] as? [String] ?? []).filter { sources.contains($0) }
    }

    var fields: [String: Any] {
        ["groupId": id, "schemaVersion": 1, "persona": persona, "createdAtMillis": created,
         "updatedAtMillis": updated, "isActive": active, "sourceRideIds": sources,
         "seamsJson": seams, "importedSourceRideIds": imported]
    }

    static func winners(_ records: [Self]) -> Set<String> {
        var used = Set<String>()
        var ids = Set<String>()
        for row in records.filter(\.active).sorted(by: { ($0.updated, $0.id) > ($1.updated, $1.id) }) {
            guard used.isDisjoint(with: row.sources) else { continue }
            ids.insert(row.id)
            used.formUnion(row.sources)
        }
        return ids
    }
}

@MainActor
enum RideJoinSync {
    static func reconcile(db: Firestore, uid: String, container: ModelContainer) async throws {
        guard RideJoins.enabled, Auth.auth().currentUser?.uid == uid else { return }
        let ref = db.collection("users").document(uid)
        let groups = ref.collection("ride_groups")
        let snapshot = try await groups.getDocuments(source: .server)
        let records = snapshot.documents.compactMap { RideJoinRecord(id: $0.documentID, fields: $0.data()) }
        var missing = Set<String>()
        for source in Set(records.flatMap(\.sources)) {
            let doc = try await ref.collection("rides").document(source).getDocument(source: .server)
            if !doc.exists { missing.insert(source) }
        }
        guard Auth.auth().currentUser?.uid == uid, RideJoins.enabled else { return }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let pending = try merge(records, missing: missing, in: context)
        if context.hasChanges {
            try context.save()
            HomeDashboardRepository.shared.invalidate()
            NotificationCenter.default.post(name: .rideJoinsChanged, object: nil)
        }
        for row in pending {
            guard Auth.auth().currentUser?.uid == uid, RideJoins.enabled else { return }
            let document = groups.document(row.id)
            // A delayed create must never overwrite a tombstone. Group content is immutable.
            let result = try await db.runTransaction { transaction, errorPointer -> Any? in
                do {
                    let existing = try transaction.getDocument(document)
                    if existing.exists && row.active {
                        return existing.data()?["isActive"] as? Bool == true
                    }
                    transaction.setData(row.fields, forDocument: document, merge: true)
                    return true
                } catch {
                    errorPointer?.pointee = error as NSError
                    return nil
                }
            }
            guard result as? Bool == true, RideJoins.enabled, Auth.auth().currentUser?.uid == uid else { continue }
            let ack = ModelContext(container)
            let key = row.id
            if let local = try ack.fetch(FetchDescriptor<RideGroup>(predicate: #Predicate { $0.groupId == key })).first,
               local.isActive == row.active, epoch(local.updatedAt) == row.updated {
                local.isSynced = true
                try ack.save()
            }
        }
    }

    private static func epoch(_ value: Date) -> Int64 {
        Int64((value.timeIntervalSince1970 * 1000).rounded())
    }

    static func merge(_ remote: [RideJoinRecord], missing: Set<String>, in context: ModelContext) throws -> [RideJoinRecord] {
        let local = try context.fetch(FetchDescriptor<RideGroup>())
        guard !remote.isEmpty || !local.isEmpty else { return [] }
        let rides = Dictionary(grouping: try context.fetch(FetchDescriptor<Ride>()), by: \.joinKey)
        let members = try context.fetch(FetchDescriptor<RideGroupLeg>())
        let byGroup = Dictionary(grouping: members, by: \.groupId)
        let bySource = Dictionary(uniqueKeysWithValues: members.map { ($0.sourceRideId, $0) })
        let byID = Dictionary(uniqueKeysWithValues: local.map { ($0.groupId, $0) })
        var rows = Dictionary(uniqueKeysWithValues: remote.map { ($0.id, $0) })
        var pending = Set<String>()
        for group in local where group.schemaVersion == 1 {
            let ids = (byGroup[group.groupId] ?? []).sorted { $0.legOrder < $1.legOrder }.map(\.sourceRideId)
            let imported = ids.filter { rides[$0]?.first?.source == RideSource.imported }
            guard let record = RideJoinRecord(id: group.groupId, fields: [
                "schemaVersion": 1, "persona": group.persona, "createdAtMillis": epoch(group.createdAt),
                "updatedAtMillis": epoch(group.updatedAt), "isActive": group.isActive, "sourceRideIds": ids,
                "seamsJson": group.seamsJson, "importedSourceRideIds": imported
            ]) else { continue }
            if let other = rows[group.groupId], !other.active || (record.active && other.updated >= record.updated) {
                continue
            }
            rows[group.groupId] = record
            if !group.isSynced || !record.active { pending.insert(group.groupId) }
        }

        let viable = rows.values.filter { row in
            missing.isDisjoint(with: row.sources) &&
                !row.sources.contains { rides[$0]?.first?.pendingDelete == true }
        }
        let winning = RideJoinRecord.winners(viable)
        var keep = Set<String>()
        var uploads = [RideJoinRecord]()
        for row in rows.values {
            let group = byID[row.id] ?? RideGroup(groupId: row.id, persona: row.persona,
                createdAt: Date(timeIntervalSince1970: Double(row.created) / 1000))
            if byID[row.id] == nil { context.insert(group) }
            group.updatedAt = Date(timeIntervalSince1970: Double(row.updated) / 1000)
            group.isActive = winning.contains(row.id)
            group.seamsJson = group.isActive ? row.seams : "[]"
            group.isSynced = !pending.contains(row.id)
            if group.isActive {
                for (index, source) in row.sources.enumerated() {
                    keep.insert(source)
                    if let link = bySource[source] {
                        link.groupId = row.id
                        link.legOrder = index
                    } else {
                        context.insert(RideGroupLeg(sourceRideId: source, groupId: row.id, legOrder: index))
                    }
                    if row.imported.contains(source) { rides[source]?.first?.source = RideSource.imported }
                }
                if !group.isSynced && row.sources.allSatisfy({ rides[$0]?.first?.isSynced == true }) {
                    uploads.append(row)
                }
            } else if row.active {
                // Permanently retire the losing membership, including on devices that sync later.
                group.updatedAt = max(Date(), group.updatedAt.addingTimeInterval(0.001))
                group.isSynced = false
                var fields = row.fields
                fields["isActive"] = false
                fields["sourceRideIds"] = [String]()
                fields["updatedAtMillis"] = epoch(group.updatedAt)
                fields["seamsJson"] = "[]"
                if let tombstone = RideJoinRecord(id: row.id, fields: fields) { uploads.append(tombstone) }
            } else if !group.isSynced {
                uploads.append(row)
            }
        }
        for link in members where !keep.contains(link.sourceRideId) && rows[link.groupId] != nil {
            context.delete(link)
        }
        return uploads
    }
}

extension Notification.Name {
    nonisolated static let rideJoinsChanged = Notification.Name("trackme.rideJoinsChanged")
}
