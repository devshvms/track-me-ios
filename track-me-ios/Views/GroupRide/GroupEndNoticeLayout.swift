import CoreGraphics

/// Product 27 Dec 07:05 (item 3): Home's "This group has ended" banner stays clear of the
/// 2026 | 2027 switch. On an idle Home the switch sits at the top, so the banner goes below it:
/// Classic's pill (8 + 46, the 54 its cards clear) or 2027's top row (16 + 44), plus a gap of 8,
/// and the "Try the 2027 home" bubble (32 + 6) while it shows. During a ride the switch is gone.
enum GroupEndNoticeLayout {
    static let gap: CGFloat = 8
    static let classicToggle: CGFloat = 54
    static let tryHint: CGFloat = 38
    static let worldTopRow: CGFloat = 16 + 44

    static func topClearance(toggleShown: Bool, idleHome: Bool, world: Bool, tryHintShown: Bool) -> CGFloat {
        guard toggleShown else { return 0 }
        if world { return worldTopRow + gap }
        guard idleHome else { return 0 }
        return classicToggle + (tryHintShown ? tryHint : 0) + gap
    }
}
