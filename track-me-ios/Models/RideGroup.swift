import Foundation
import SwiftData

/// TASK-418 / SCOPE_1.9.6 §4 — additive SwiftData models for reversible ride joins.
///
/// Syncs to sibling `users/{uid}/ride_groups/{groupId}` (never into `users/{uid}/rides`).
/// Full join/undo/projection logic ships behind `rx_join_rides` in `TASK-427`.
@Model
final class RideGroup {
    @Attribute(.unique) var groupId: String
    var schemaVersion: Int = 1
    var persona: String
    var createdAt: Date
    var updatedAt: Date
    var isActive: Bool = true
    var isSynced: Bool = false
    var seamsJson: String = "[]"
    var title: String? = nil

    init(
        groupId: String,
        schemaVersion: Int = 1,
        persona: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isActive: Bool = true,
        isSynced: Bool = false,
        seamsJson: String = "[]",
        title: String? = nil
    ) {
        self.groupId = groupId
        self.schemaVersion = schemaVersion
        self.persona = persona
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isActive = isActive
        self.isSynced = isSynced
        self.seamsJson = seamsJson
        self.title = title
    }
}

@Model
final class RideGroupLeg {
    @Attribute(.unique) var sourceRideId: String
    var groupId: String
    var legOrder: Int

    init(sourceRideId: String, groupId: String, legOrder: Int) {
        self.sourceRideId = sourceRideId
        self.groupId = groupId
        self.legOrder = legOrder
    }
}
