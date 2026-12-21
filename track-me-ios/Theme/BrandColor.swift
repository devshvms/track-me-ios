import SwiftUI

/// TrackMe Brand System v1 — iOS token layer (C2). Target-shared: this file is a
/// member of BOTH the app and the `TrackMeWidgets` extension so the Live Activity
/// stays on-brand.
///
/// Discipline (mirrors Android C1 and BRAND_SYSTEM.md):
/// brand-action controls bind to CYAN (`primary` / `primaryFill`). Green is NEVER
/// brand — it means "active / running / success" only. Red = destructive/error,
/// amber = warning. Semantic roles are strictly decoupled from the brand action
/// token so a "go/success" green can never masquerade as a primary CTA (the bug
/// that shipped a green Start button in 1.5.x while every store asset was cyan).
///
/// iOS deliberately retains this hand-picked palette in 1.8.0. Android now has
/// generated tonal ramps and is scheduled to regenerate them with the official
/// Material Color Utilities; copying its interim values here would make parity
/// unstable. The platforms share the seed and semantic contract, not exact tone
/// values. Revisit this decision after Android's regeneration lands.
///
/// Colors are built with a dynamic `UIColor` provider (Any/Dark variants) so they
/// resolve correctly in light/dark and render in WidgetKit — no asset-catalog
/// target-membership juggling required.
enum BrandColor {
    // MARK: Raw palette (BRAND_SYSTEM.md core tokens)
    static let cyanBright = Color(hex: 0x29B6F6) // AA on navy; accents on dark surfaces
    static let cyanDeep = Color(hex: 0x0277B6)   // AA on white (~5:1); interactive cyan
    static let navy900 = Color(hex: 0x12161C)
    static let navy800 = Color(hex: 0x181A20)
    static let navy700 = Color(hex: 0x23272F)
    static let greenGo = Color(hex: 0x16A34A)
    static let redDestructive = Color(hex: 0xDC2626)
    static let redTextDark = Color(hex: 0xF87171) // AA error/destructive TEXT on dark surfaces
    static let amberWarn = Color(hex: 0xF59E0B)

    // MARK: Semantic roles ---------------------------------------------------

    /// Primary brand accent. Adapts to the surface: `cyanDeep` on light,
    /// `cyanBright` on dark. Use for tints, selected states, accent icons, links.
    static let primary = dynamic(light: 0x0277B6, dark: 0x29B6F6)

    /// Small secondary text (labels, captions, dates) on `secondarySystemBackground` cards. Product,
    /// SCOPE_1.9.6 §4: small text must pass AA. `secondaryLabel` is about 3.3:1 on that card in Light
    /// Mode; `label` at 70% is about 8.0:1 in Light and 8.9:1 in Dark.
    static let cardSecondaryText = Color(UIColor.label).opacity(0.7)

    /// Fill for filled brand buttons. Constant `cyanDeep` regardless of mode so a
    /// filled control paired with `onPrimary` is always AA in both light and dark
    /// (a filled button is its own surface, not "cyan on dark").
    static let primaryFill = cyanDeep

    /// Foreground for content on `primaryFill`. White is AA (~5:1) on cyanDeep.
    static let onPrimary = Color.white

    /// Semantic success / active-running (live share broadcasting, ride active,
    /// export complete). NOT a call-to-action. Never the primary button.
    static let success = greenGo
    /// Dark success container tint (e.g. the offline-shield "active" banner).
    static let successContainerDark = Color(hex: 0x14532D)
    /// Foreground for content on `warning` (amber). Navy is AA on amber; white is not.
    static let onWarning = navy900

    /// Destructive / error. Renamed from `sos` in 1.8.4 (TASK-197) — SOS was retired in
    /// 1.6.4/1.6.5 and the old name made every call site read as an emergency surface.
    static let destructive = redDestructive
    /// Top-tier rider status. Kept distinct from the retired emergency/SOS product language.
    static let severityAlert = redDestructive
    /// A deeper red for the fully-armed destructive state.
    static let destructiveDeep = Color(hex: 0xB30000)

    /// Destructive / error as FOREGROUND TEXT. Adapts to the surface so
    /// error text is WCAG AA in BOTH appearances: deep red (#DC2626, 4.8:1 on
    /// white) on light, brightened red (#F87171, ~6.2:1 on navy) on dark. This is
    /// the iOS mirror of Android's adaptive Material `error` role (RedDestructive light /
    /// RedTextDark dark, theme/Color.kt + Theme.kt). Use for any red LABEL; keep
    /// `destructive` for fills, strokes and `.tint` markers.
    static let destructiveText = dynamic(light: 0xDC2626, dark: 0xF87171)

    /// Warning (GPS lost, paused, pending/processing).
    static let warning = amberWarn
    static let severityCaution = amberWarn
    static let severityInfo = cyanBright
    /// Adaptive foreground for warning text on app surfaces. Keep `warning` for
    /// fills/backgrounds; amber is sub-AA as normal text on a light surface.
    static let warningText = dynamic(light: 0x855300, dark: 0xFFB960)
    /// Compatibility name for caution status words; all warning foregrounds use
    /// the same semantic token.
    static let severityCautionText = warningText
    static let severityInfoText = primary

    // MARK: Data-visualization series (data encoding, not brand or state)
    static let chartSpeed = greenGo
    static let chartAltitude = amberWarn

    // MARK: Helpers ----------------------------------------------------------

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(rgb: dark) : UIColor(rgb: light)
        })
    }
}

/// UIColor variants for UIKit/CoreGraphics contexts (e.g. `ImageExporter` route
/// rendering) where a SwiftUI `Color` cannot be used directly.
enum BrandUIColor {
    static let primary = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(rgb: 0x29B6F6) : UIColor(rgb: 0x0277B6)
    }
    static let cyanBright = UIColor(rgb: 0x29B6F6)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
    }
}

extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255.0,
            green: CGFloat((rgb >> 8) & 0xFF) / 255.0,
            blue: CGFloat(rgb & 0xFF) / 255.0,
            alpha: 1.0
        )
    }
}
