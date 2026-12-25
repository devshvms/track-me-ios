import SwiftUI

/// TASK-468 (SCOPE_1.9.8 §14): the card a trusted watcher sees when someone who trusts them goes
/// live, iOS's twin of Android's `LiveRideInviteCard`: "Asha started a live ride", "Watch only" and
/// Watch. It replaces the old live sharing banner while `rx_live_ride` is on.
struct LiveRideInviteCard: View {
    let invite: WatcherInboxInvite
    var activity: LiveRideActivity = .cycle
    var localeCode: String? = nil
    let onWatch: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.title3.weight(.semibold))
                .foregroundStyle(BrandColor.primary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(LiveRideHomeCopy.inviteTitle(riderName: invite.riderName, activity: activity, localeCode: localeCode))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Text(LiveRideStrings.text("liveRideWatchOnlyBadge", localeCode: localeCode) ?? "")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button(LiveRideStrings.text("liveRideWatchAction", localeCode: localeCode) ?? "", action: onWatch)
                .buttonStyle(.borderedProminent)
                .tint(BrandColor.primaryFill)
                .lineLimit(1)
                .frame(minHeight: 44)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(UIColor.secondarySystemBackground).opacity(0.94))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(BrandColor.primary.opacity(0.35), lineWidth: 1)
        )
    }
}
