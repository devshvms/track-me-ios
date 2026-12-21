import SwiftUI

/// TASK-422: My Progress → Run / Walk. Each persona's awards, the current record labelled, each one
/// opening the activity that earned it. The twin of Android's `RunWalkRecordsScreen`.
struct RunWalkRecordsView: View {
    let sections: [RunWalkRecords.Section]
    let rides: [String: Ride]
    @ObservedObject private var unitSettings = UnitSettings.shared

    /// "Run / Walk", from the existing persona names, so it needs no new translation.
    static var title: String {
        "\(LocalizationHelper.localized(RidePersona.run.displayName)) / \(LocalizationHelper.localized(RidePersona.walk.displayName))"
    }

    var body: some View {
        List {
            ForEach(sections) { section in
                Section(LocalizationHelper.localized(section.persona.displayName)) {
                    ForEach(section.entries) { entry in
                        if let ride = rides[entry.rideKey] {
                            NavigationLink {
                                RideDetailView(ride: ride)
                            } label: {
                                AwardLineView(line: AwardLine(entry.award, unit: unitSettings.unit) {
                                    LocalizationHelper.mediumDateTime($0, includeTime: false)
                                })
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(Self.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
