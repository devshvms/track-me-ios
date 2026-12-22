import SwiftUI

/// TASK-422: the awards a ride shows on Ride Details, lead first. The twin of Android's
/// `earnedAwardsFor`. Points are timed only when a stored fastest award needs re-checking, so most
/// rides never walk their points here.
enum EarnedAwards {
    static func shown(for ride: Ride, points: [GPSPoint], achievements: Bool, fastestSplits: Bool) -> [EarnedAchievement] {
        guard achievements, let json = ride.earnedAchievementsJson else { return [] }
        let needsTiming = fastestSplits && AwardShelf.needsTiming(json)
        let samples = needsTiming
            ? points.sorted { $0.timestamp < $1.timestamp }.map(SwiftDataAchievementStore.sample)
            : []
        let facts = AwardShelf.timed(SwiftDataAchievementStore.facts(for: ride), samples: samples, fastestSplits: needsTiming)
        return AwardShelf.shown(earnedJson: json, ride: facts, achievements: achievements, fastestSplits: fastestSplits)
    }
}

/// One award as the panel words it. The twin of Android's `AwardLine`.
struct AwardLine: Equatable {
    var title: String
    var value: String
    var previousBest: String?
    /// "Current record" while it stands, otherwise the date it was earned.
    var status: String
    var isCurrentRecord: Bool

    init(_ award: EarnedAchievement, unit: UnitSystem, localeCode: String? = nil, formatDate: (Date) -> String) {
        func figure(_ value: Double) -> String { AwardLine.figure(award.type, value, unit: unit) }
        title = award.type.title(localeCode: localeCode)
        value = figure(award.value)
        previousBest = award.previousBest.map {
            String(format: LocalizationHelper.localized("Previous best %@", localeCode: localeCode), figure($0))
        }
        if award.isCurrentRecord {
            status = LocalizationHelper.localized("Current record", localeCode: localeCode)
        } else {
            let earned = Date(timeIntervalSince1970: Double(award.earnedAtEpochMillis) / 1_000)
            status = String(format: LocalizationHelper.localized("Earned %@", localeCode: localeCode), formatDate(earned))
        }
        isCurrentRecord = award.isCurrentRecord
    }

    /// An award's figure in its own unit: a distance, or a time as a clock. Shared with the share card.
    static func figure(_ type: AchievementType, _ value: Double, unit: UnitSystem) -> String {
        switch type {
        case .fastest1K, .fastest5K, .longestMovingTime: clock(millis: Int64(value))
        case .first10K, .first5K, .longestDistance: UnitFormatter.distance(meters: value, unit: unit, decimals: 1)
        }
    }

    /// Seconds matter for a fastest kilometre, so times are a clock rather than "4 min".
    static func clock(millis: Int64) -> String {
        let total = max(0, millis / 1_000)
        let hours = total / 3_600, minutes = (total % 3_600) / 60, seconds = total % 60
        return hours > 0
            ? String(format: "%lld:%02lld:%02lld", hours, minutes, seconds)
            : String(format: "%lld:%02lld", minutes, seconds)
    }
}

/// "Earned on this run/walk": the lead award, with the rest on tap (SCOPE_1.9.6 §4). The twin of
/// Android's `EarnedAwardsCard`. Shows nothing for a ride with no award or a persona that earns none.
struct EarnedAwardsCard: View {
    let awards: [EarnedAchievement]
    let persona: RidePersona
    let unit: UnitSystem
    @State private var showAll = false

    var body: some View {
        if let heading = persona.earnedOnThisActivity(), !awards.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(heading)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(BrandColor.cardSecondaryText)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array((showAll ? awards : Array(awards.prefix(1))).enumerated()), id: \.offset) { index, award in
                    AwardLineView(line: AwardLine(award, unit: unit) { LocalizationHelper.mediumDateTime($0, includeTime: false) },
                                  lead: index == 0)
                }
                if !showAll && awards.count > 1 {
                    Button(String(format: LocalizationHelper.localized("%lld more"), awards.count - 1)) { showAll = true }
                        .font(.subheadline)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(Color(UIColor.secondarySystemBackground))
            .cornerRadius(16)
        }
    }

}

/// One award's three lines, shared by Ride Details and My Progress → Run / Walk.
struct AwardLineView: View {
    let line: AwardLine
    var lead = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(line.title)
                .font(lead ? .headline : .body.weight(.semibold))
            Text([line.value, line.previousBest].compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline)
            Text(line.status)
                .font(.caption)
                .foregroundColor(line.isCurrentRecord ? .accentColor : BrandColor.cardSecondaryText)
        }
        .accessibilityElement(children: .combine)
    }
}
