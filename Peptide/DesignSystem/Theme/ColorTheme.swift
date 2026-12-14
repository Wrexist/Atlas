import SwiftUI
import UIKit

/// The single source of truth for colour in the app.
///
/// **Rule:** feature views must use `AppColor` tokens — never a raw
/// `Color(red:…)` / `Color(hex:…)` / `Color.white` literal — so the whole app
/// stays on one theme, adapts to light *and* dark, and a palette change is one
/// edit. See `docs/PREMIUM_CONSISTENCY_PLAN.md`.
///
/// Every token that describes a *surface* or *ink* resolves per
/// `UITraitCollection`, so Display mode → System renders a correct light
/// appearance without a second palette.
///
/// **Whitelisted domain colours** (intentionally literal, do NOT tokenize):
/// the macro-ring colours (`macro*`), meal categories (`meal*`), lab panel
/// sections (`lab*`), check-in dimensions (`outcome*`), HealthKit
/// metric colours (`metric*`), `streak` / `achievement`, the anatomy
/// primary/secondary tints in
/// `MuscleMapView`, the notes mood-rating scale in `ProtocolNotesTimeline`,
/// and the deliberately-distinct Screenshot-mode dev row. These encode a real-world
/// concept, not the brand — but they still carry a light variant where the
/// dark-mode value would fail contrast on a light surface.
enum AppColor {
    // MARK: - Surfaces
    //
    // The dark values are lifted off pure black (was `0x0A0A0A`) so Liquid
    // Glass has something to refract; a true-black backdrop makes the iOS 26
    // material read as flat grey.
    //
    // Both schemes are one design: solid cards on a warm page, not glass.
    // Light is warm paper with near-white cards lifted by a soft shadow;
    // dark is warm near-black with charcoal cards. See `glassSurface`.

    static let background = Color(light: 0xF4F4F2, dark: 0x0D0D0C)
    static let surfaceElevated = Color(light: 0xFEFEFD, dark: 0x1A1A18)
    /// Inset wells inside a card (inputs, set rows, chips at rest). In light
    /// mode a step darker than the page so a well still reads on a white
    /// paper card.
    static let surfaceSecondary = Color(light: 0xF3F3F0, dark: 0x151514)

    /// The warm peach wash at the top of a light-mode premium backdrop.
    static let paperGlow = Color(light: 0xF2A27A, dark: 0xF2A27A)
    /// The foot of a card's top-lit fill. `surfaceElevated` is the top, so
    /// text contrast is checked against the lighter end; the card darkens a
    /// step towards the bottom the way a lit object does.
    static let surfaceElevatedLow = Color(light: 0xF8F8F5, dark: 0x161614)
    /// The lit top rim of a card. A light catching the upper edge is what
    /// makes a flat fill read as a raised object, in both schemes.
    static let cardRim = Color.adaptive(
        light: Color.white.opacity(0.95),
        dark: Color.white.opacity(0.09),
        highContrastLight: Color.white.opacity(0.95),
        highContrastDark: Color.white.opacity(0.2)
    )

    /// An `IconTile`'s raised face: lit at the top, a step deeper at the
    /// foot. Sits a shade below the card so the tile reads as a key set
    /// into it rather than a white square on white.
    static let tileTop = Color(light: 0xF7F7F4, dark: 0x2A2A27)
    static let tileBottom = Color(light: 0xE9E8E3, dark: 0x1F1F1D)

    // MARK: - Exercise demonstration

    static let trainingPrimaryMuscle = Color(light: 0xB84813, dark: 0xFFAC73)
    static let trainingSecondaryMuscle = Color(light: 0x2465DF, dark: 0x80ADFF)
    /// Tints multiplied onto the grey body figure. Brighter than the text
    /// colours above because a multiply darkens them to the orange and blue
    /// the exercise pictures use (#F2782E / #3E82F5) in both modes.
    static let trainingPrimaryMuscleTint = Color(light: 0xFF9C3B, dark: 0xFF9C3B)
    static let trainingSecondaryMuscleTint = Color(light: 0x50A7FF, dark: 0x50A7FF)
    /// The heat-map load ramp: pale peach for a muscle only just picked up,
    /// the exercise-picture orange, then burnt orange for the most-trained.
    /// Multiplied onto the figure like the tints above, so one value per
    /// stop reads the same in both modes.
    static let trainingHeatLow = Color(light: 0xFFCC9E, dark: 0xFFCC9E)
    static let trainingHeatMid = Color(light: 0xFF8C38, dark: 0xFF8C38)
    static let trainingHeatHigh = Color(light: 0xDB451A, dark: 0xDB451A)

    // MARK: - Skill figures

    /// The clay of a calisthenics figure (`SkillPoseFigure`), lit from the
    /// upper left: each limb runs from `skillClayLit` on its lit edge to
    /// `skillClayShade` on the far one, so it reads as round, like the
    /// grey anatomy figure. Muscles take the exercise pictures' orange and
    /// blue, lit the same way.
    static let skillClayLit = Color(light: 0xF0EFEB, dark: 0xE8E7E3)
    static let skillClayBase = Color(light: 0xB8B7B2, dark: 0xB3B2AD)
    static let skillClayShade = Color(light: 0x767570, dark: 0x5F5E5A)
    static let skillPrimaryLit = Color(light: 0xFFB672, dark: 0xFFB672)
    static let skillPrimaryBase = Color(light: 0xF2782E, dark: 0xF2782E)
    static let skillPrimaryShade = Color(light: 0xA9420F, dark: 0xA9420F)
    static let skillSecondaryLit = Color(light: 0x9CCBFF, dark: 0x9CCBFF)
    static let skillSecondaryBase = Color(light: 0x3E82F5, dark: 0x3E82F5)
    static let skillSecondaryShade = Color(light: 0x1F4FAE, dark: 0x1F4FAE)
    /// Laid over the far arm and leg so they sit, solid and darker, behind
    /// the body.
    static let skillFarVeil = Color.adaptive(
        light: Color.black.opacity(0.22),
        dark: Color.black.opacity(0.42)
    )
    /// Light catching the shaded edge of each limb, which lifts the figure
    /// off a dark card.
    static let skillRim = Color.adaptive(
        light: Color.white.opacity(0.45),
        dark: Color.white.opacity(0.3)
    )
    /// A hairline just inside every limb's silhouette, so overlapping
    /// limbs separate and the clay holds its shape on a white card.
    static let skillEdge = Color.adaptive(
        light: Color.black.opacity(0.28),
        dark: Color.black.opacity(0.35)
    )
    /// The soft shadow the figure casts on the floor.
    static let skillContactShadow = Color.adaptive(
        light: Color.black.opacity(0.2),
        dark: Color.black.opacity(0.55)
    )
    static let skillFloor = Color.adaptive(
        light: Color.black.opacity(0.1),
        dark: Color.white.opacity(0.12)
    )
    /// Every bar, rail, post and pole, and the edge of every box: one
    /// flat metal tone, so the equipment reads as one kit.
    static let skillProp = Color(light: 0x8C8B86, dark: 0x8A8984)
    /// The faces of boxes, pads, the wall and the ankle roller.
    static let skillPropFill = Color(light: 0xE8E7E3, dark: 0x3A3936)
    /// The dip belt, its chain and the plate it carries.
    static let skillBelt = Color(light: 0x54534F, dark: 0x686763)

    // MARK: - Bar plates

    // Competition plate bands (25 red, 20 blue, 15 yellow, 10 green,
    // 5 white, change plates grey), muted a step so a loaded bar sits on
    // the training panels without shouting. "White" stays a light grey in
    // light mode so it still reads against the panel.
    static let plateRed = Color(light: 0xC2413B, dark: 0xE0605A)
    static let plateBlue = Color(light: 0x2F63C0, dark: 0x5B8FE6)
    static let plateYellow = Color(light: 0xC99A12, dark: 0xE8C04A)
    static let plateGreen = Color(light: 0x2F8A4E, dark: 0x5CBF7C)
    static let plateWhite = Color(light: 0xC9CED6, dark: 0xE4E7EC)
    static let plateGrey = Color(light: 0x7D848E, dark: 0x8A919B)

    // MARK: - Brand accents
    //
    // The one accent, in one hue per theme. What it may paint:
    // - selection and focus (a chosen chip, a link, a toggle's on state);
    // - progress toward a goal (`MetricRing`, `GlassProgressBar`) and a
    //   finished state (`success`, a done checkmark);
    // - the single current or highlighted point of a chart.
    // What it may not: a history series. Bars, lines and sparklines over
    // past days are ink (`textPrimary`, or `textSecondary` for context) so
    // the accent on today's point still stands out, and two series on one
    // chart take two domain colours, never two steps of the accent ramp,
    // which share a hue and can't be told apart. Green that means "done"
    // is `success`, not `positive`: `positive` is a direction (a trend that
    // improved, a lab value in range), and as a second green beside the
    // accent it reads as a stray theme colour.

    static var accentPrimary: Color { ThemeManager.shared.theme.primary }
    static var accentLight: Color { ThemeManager.shared.theme.light }
    static var accentDark: Color { ThemeManager.shared.theme.dark }
    static var accentGlow: Color { ThemeManager.shared.theme.primary.opacity(0.3) }
    static var glassTint: Color { ThemeManager.shared.theme.primary.opacity(0.15) }

    // MARK: - Ink

    // Light inks are warm like the paper they sit on; a blue-grey ink on a
    // warm page looks like a different app's text pasted in.
    static let textPrimary = Color(light: 0x1A1A17, dark: 0xF7F7FA)
    static let textSecondary = Color(
        light: 0x5E5D58, dark: 0xA0A0A0,
        highContrastLight: 0x46453F, highContrastDark: 0xC4C4C4
    )
    /// Deepened from `#666666` to clear WCAG AA (4.5:1) against the dark
    /// background and elevated surfaces. The previous value sat at ~3:1.
    static let textTertiary = Color(
        light: 0x6E6D67, dark: 0x888888,
        highContrastLight: 0x52514C, highContrastDark: 0xADADAD
    )
    static var textHighlight: Color { ThemeManager.shared.theme.highlight }
    /// Ink for text on the accent's own translucent wash (`.tinted` badges,
    /// `.primary` glass buttons), where `accentLight` falls below AA in light
    /// mode.
    static var accentInkOnWash: Color { ThemeManager.shared.theme.washInk }

    /// Ink for content painted **on top of** an accent-filled or photographic
    /// surface (filled buttons, vial glyphs, gradient hero cards). Constant
    /// across schemes on purpose — the surface underneath is always dark.
    ///
    /// Very slightly off pure white, like every other neutral here: `#FFF`
    /// against a saturated fill is harsher than it needs to be, and the
    /// difference is the kind you feel rather than see.
    static let onAccent = Color(hex: 0xFCFCFD)

    /// The accent stop to *fill* with when `onAccent` is printed on top.
    ///
    /// `accentPrimary` can't do this job in both schemes: it's read as ink
    /// on the background 280 times, so the dark-scheme value is a bright
    /// brand colour — and near-white on emerald-500 is 2.5:1. The ramp's
    /// dark stop carries `onAccent` at 5.3:1 or better in every theme and
    /// both schemes, which is why filled accent surfaces use this instead.
    static var accentFill: Color { ThemeManager.shared.theme.dark }

    // MARK: - Status

    static let destructive = Color(light: 0xD32F2F, dark: 0xFF4444)
    /// Label ink on a `destructive` wash (the destructive `GlassButton`).
    /// The wash pulls the backdrop toward red, so `destructive` itself drops
    /// under 4.5:1 as headline text; this is the same red a step deeper in
    /// light mode and a step lighter in dark.
    static let destructiveInk = Color(light: 0xB71C1C, dark: 0xFF6B6B)
    static let warning = Color(light: 0x9A6B00, dark: 0xFFB800)
    /// Value ink on a `warning` wash (the out-of-range nightly vital).
    /// The wash pulls the cream backdrop toward amber, so `warning` itself
    /// drops under 4.5:1 as body text in light mode; dark already clears it.
    static let warningInk = Color(light: 0x7A5400, dark: 0xFFB800)
    /// An ink, never a fill: it is `accentPrimary`, so `onAccent` on it
    /// drops below 3:1 in the dark scheme. Fill with `accentFill`.
    static var success: Color { ThemeManager.shared.theme.primary }

    // MARK: - Glass

    /// Hairline separating a glass surface from the backdrop. Light mode
    /// borrows a dark hairline; dark mode a light one. Under Increase
    /// Contrast it is the only edge a card has, so it firms up.
    static let glassBorder = Color.adaptive(
        light: Color.black.opacity(0.07),
        dark: Color.white.opacity(0.08),
        highContrastLight: Color.black.opacity(0.25),
        highContrastDark: Color.white.opacity(0.25)
    )
    /// The light-mode paper card's edge. Barely there: the soft shadow
    /// carries the lift, and a visible outline is what makes a card look
    /// drawn rather than printed. Firms up under Increase Contrast.
    static let paperEdge = Color.adaptive(
        light: Color.black.opacity(0.035),
        dark: Color.white.opacity(0.06),
        highContrastLight: Color.black.opacity(0.25),
        highContrastDark: Color.white.opacity(0.25)
    )
    static var glassBorderActive: Color { ThemeManager.shared.theme.primary.opacity(0.3) }
    /// The accent wash on a tinted light-mode paper card. Fainter than
    /// `glassTint`: painted over an opaque white card it would otherwise
    /// read as a coloured slab instead of a pastel.
    static var paperTint: Color { ThemeManager.shared.theme.primary.opacity(0.07) }
    /// The faint wash that lifts a card off the backdrop on pre-iOS-26 OSes.
    static let cardOverlay = Color.adaptive(
        light: Color.black.opacity(0.03),
        dark: Color.white.opacity(0.04)
    )

    /// The unfilled part of a ring or progress bar. A neutral overlay rather
    /// than a surface colour: `surfaceElevated` is near-identical to the
    /// light cards it sits on, so the track vanished in light mode.
    static let track = Color.adaptive(
        light: Color.black.opacity(0.09),
        dark: Color.white.opacity(0.12),
        highContrastLight: Color.black.opacity(0.2),
        highContrastDark: Color.white.opacity(0.2)
    )

    /// Past periods in a history bar chart (Biology's training load): ink,
    /// per the accent rule above, so the current bar alone takes colour.
    /// Lighter in light mode, where tertiary ink at the dark scheme's
    /// opacity sat on a white card as a heavy grey slab. Firms up under
    /// Increase Contrast.
    static let chartHistory = Color.adaptive(
        light: Color(hex: 0x6E6D67).opacity(0.32),
        dark: Color(hex: 0x888888).opacity(0.35),
        highContrastLight: Color(hex: 0x52514C).opacity(0.35),
        highContrastDark: Color(hex: 0xADADAD).opacity(0.35)
    )

    /// Light on a raised ring (`MetricRing(raised:)`): the sheen on the
    /// tube's lit side, the shade on its far side, the bright crest along
    /// its centre, and the groove shadow inside the track it sits in.
    static let ringSheen = Color.adaptive(
        light: Color.white.opacity(0.2),
        dark: Color.white.opacity(0.2)
    )
    static let ringShade = Color.adaptive(
        light: Color.black.opacity(0.08),
        dark: Color.black.opacity(0.26)
    )
    static let ringCrest = Color.adaptive(
        light: Color.white.opacity(0.12),
        dark: Color.white.opacity(0.24)
    )
    static let ringGroove = Color.adaptive(
        light: Color.black.opacity(0.12),
        dark: Color.black.opacity(0.55)
    )
    /// The groove's lower lip catching the light, so the track reads as
    /// cut into the card rather than painted on it.
    static let ringGrooveLip = Color.adaptive(
        light: Color.white.opacity(0.7),
        dark: Color.white.opacity(0.16)
    )

    // MARK: - Directional feedback
    //
    // "This moved the right way" / "this moved the wrong way". Distinct from
    // `success` (which follows the brand accent) and `destructive` (which
    // means a irreversible action), these read as *data* commentary and were
    // previously ~20 near-identical inline `Color(red:green:blue:)` literals
    // scattered across Labs, Biology, Meals, Train and the weekly recap.

    /// Improving trend, in-range lab value, on-track streak.
    static let positive = Color(light: 0x23784A, dark: 0x66C78C)
    /// Regressing trend or an above-range lab value. Softer than
    /// `destructive` — it's an observation, not an error.
    static let negative = Color(light: 0xB4573C, dark: 0xEE8C70)
    /// Below-range lab value — cool counterpart to `negative`.
    static let belowRange = Color(light: 0x2F6E96, dark: 0x8CC7EB)

    // MARK: - Feature accents

    /// Indigo that identifies the weekly-recap surfaces (hero card, detail
    /// view, past-weeks list) and the screenshot/demo chrome.
    static let recap = Color(light: 0x5A5FCF, dark: 0x7A80EB)

    /// The two stops of the paywall / quick-log call-to-action fill. Constant
    /// across brand themes so the single most important button in the app
    /// is always the same button: an ink pill in light mode, a near-white
    /// pill in dark mode.
    static let ctaGradientStart = Color(light: 0x1A1A17, dark: 0xF4F4F2)
    static let ctaGradientEnd = Color(light: 0x34332E, dark: 0xE2E1DC)
    /// Ink printed on a `textPrimary`-coloured fill: the CTA pill and the
    /// selected segment. Light on the light-mode ink pill, dark on the
    /// dark-mode near-white one.
    static let inverseInk = Color(light: 0xFCFCFD, dark: 0x1A1A17)
    /// Drop shadow under the CTA fill. Neutral, so no theme colour glows
    /// under a neutral button.
    static let ctaGlow = Color.black.opacity(0.18)

    /// Hero-ring identities. Adherence follows the brand accent; Recovery and
    /// Sleep get their own hues so the three rings stay tellable apart at a
    /// glance even in a screenshot. Recovery is a yellow-lime no theme ramp
    /// uses: the old green sat right beside the default emerald adherence
    /// ring. Stops run light → deep so the arc reads as having direction.
    static let ringRecoveryStart = Color(light: 0x689417, dark: 0xE4F25A)
    static let ringRecoveryEnd = Color(light: 0x557E12, dark: 0xB9D33A)
    static let ringSleepStart = Color(light: 0x6B63C4, dark: 0xA89EF5)
    static let ringSleepEnd = Color(light: 0x453FA8, dark: 0x7366D9)

    /// Sleep stages in the stage bar and its legend. Theme-independent, so
    /// Core never collides with REM under a warm accent: two steps of the
    /// sleep ring's violet for Deep and Core, and a teal for REM.
    static let sleepDeep = Color(light: 0x453FA8, dark: 0x7366D9)
    static let sleepCore = Color(light: 0x6B63C4, dark: 0xA89EF5)
    static let sleepREM = Color(light: 0x2A8792, dark: 0x4CB8C4)

    /// Cool purple for a protocol's wash-out phase. Printed as the
    /// cycle card's eyebrow, so the light value is deepened to 4.5:1.
    static let cycleWashout = Color(light: 0x5A50B0, dark: 0x8C80D9)

    // MARK: - Semantic accents
    //
    // Theme-independent colors for icons whose meaning is tied to a real-world
    // concept (a flame is always warm orange, gold is always achievement). Pulled
    // out of inline hex literals so every site that renders the same idea uses
    // the same color and a future palette tweak is one edit.

    /// Warm orange used for streak flames and "consecutive days" affordances.
    static let streak = Color(light: 0xA5561C, dark: 0xE88D4F)

    /// Soft gold used for achievement / trophy iconography.
    static let achievement = Color(light: 0x7F6110, dark: 0xD4A844)

    /// Warm amber for the workout "perceived effort" indicator.
    static let perceivedEffort = Color(light: 0x935F08, dark: 0xFFB347)

    /// Canonical macro colors. Match the rings + legend on the Nutrition card
    /// so the same idea reads consistently across the app. Every ring and
    /// bar on that card owns exactly one hue, so no two metrics share one.
    /// Calories are the default brand emerald the Watch and widgets
    /// already use (`WatchPalette.calories`).
    static let macroCalories = Color(light: 0x077A55, dark: 0x10B981)
    static let macroCaloriesLight = Color(light: 0x1A9A6E, dark: 0x6EE7B7)
    /// The light half sits at the lightest amber that still sets protein
    /// figures at 4.5:1, and its gradient stop at the lightest that clears
    /// 3:1, so the Meals ring reads as amber on paper rather than brown.
    static let macroProtein = Color(light: 0x9A5E08, dark: 0xEF9F27)
    static let macroProteinLight = Color(light: 0xC27A1E, dark: 0xF5C56C)
    static let macroWater = Color(light: 0x1F6FC0, dark: 0x378ADD)
    static let macroWaterLight = Color(light: 0x3F8BD6, dark: 0x7CC5FF)
    /// Water blue as small *text* on its own 0.18 wash (the quick-add
    /// chips). `macroWaterLight` is a gradient stop and too pale in light
    /// mode; `macroWater` is too dark on the dark wash.
    static let macroWaterInk = Color(light: 0x1A5386, dark: 0x7CC5FF)
    /// Water blue as a *fill* under `onAccent` text. The dark-scheme
    /// `macroWater` is an ink tuned for a dark surface, and near-white on it
    /// is 3.5:1, so the fill keeps the deep stop in both schemes.
    static let macroWaterFill = Color(light: 0x1F6FC0, dark: 0x1F6FC0)
    /// Carbs and fat. Protein already had a token; these two did not, so any
    /// surface breaking a meal into P/C/F had no colours to do it with.
    /// Chosen to stay clear of `macroCalories`' emerald, `macroProtein`'s
    /// amber and `macroWater`'s blue, and darkened in light mode like every other ink here so they
    /// clear 4.5:1 on all three surfaces.
    static let macroCarbs = Color(light: 0x6D4FC2, dark: 0xA78BFA)
    static let macroFat = Color(light: 0x9E4055, dark: 0xE8899F)

    /// Meal categories, warm to cool through the day: sunrise orange,
    /// midday yellow, dusk indigo, leafy snack green. Darkened in light
    /// mode — the midday yellow is unreadable as an icon on a white card.
    static let mealBreakfast = Color(light: 0xB85A12, dark: 0xFF9E4D)
    static let mealLunch = Color(light: 0x7F6110, dark: 0xFAC733)
    static let mealDinner = Color(light: 0x5A5FCF, dark: 0x7A80EB)
    static let mealSnack = Color(light: 0x2A7A47, dark: 0x5CC78C)

    /// Daily check-in dimensions, shared by the sliders, timeline rows and
    /// correlation card. Darkened in light mode like the meal categories.
    static let outcomeEnergy = Color(light: 0x7F6110, dark: 0xFFC733)
    static let outcomeSleepQuality = Color(light: 0x5A5FCF, dark: 0x7A80EB)
    static let outcomeRecovery = Color(light: 0x2A7A47, dark: 0x5CC78C)
    static let outcomeMood = Color(light: 0xB04452, dark: 0xF2808C)
    static let outcomeFocus = Color(light: 0x1F6FA8, dark: 0x66BDEB)

    /// HealthKit metric category colors. Each represents a physiological
    /// signal, not the brand — they intentionally stay constant across themes,
    /// but darken in light mode so they clear contrast on a white card.
    static let metricHeartRate = Color(light: 0xA84343, dark: 0xCF7272)
    static let metricHRV = Color(light: 0x6B44A3, dark: 0x9B72CF)
    static let metricSleep = Color(light: 0x7F6110, dark: 0xD4A844)
    static let metricActivity = Color(light: 0x35603F, dark: 0x4A7C59)
}

enum AppOpacity {
    /// Applied to a whole disabled control — surface and label together.
    static let disabled: Double = 0.4
}

extension Color {
    init(hex: UInt, opacity: Double = 1.0) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: opacity
        )
    }

    /// A token that resolves to a different hex per interface style, so one
    /// `AppColor` entry serves both light and dark without a parallel palette.
    init(light: UInt, dark: UInt, opacity: Double = 1.0) {
        self.init(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .light ? light : dark, alpha: opacity)
        })
    }

    /// A token with stronger stops for Increase Contrast — for the inks
    /// and hairlines that are deliberately quiet by default.
    init(light: UInt, dark: UInt, highContrastLight: UInt, highContrastDark: UInt) {
        self.init(uiColor: UIColor { traits in
            let highContrast = traits.accessibilityContrast == .high
            let hex = traits.userInterfaceStyle == .light
                ? (highContrast ? highContrastLight : light)
                : (highContrast ? highContrastDark : dark)
            return UIColor(hex: hex, alpha: 1)
        })
    }

    /// Trait-resolving pair for tokens whose two halves aren't plain hexes
    /// (translucent overlays, hairlines). The optional high-contrast halves
    /// apply under Increase Contrast.
    static func adaptive(
        light: Color,
        dark: Color,
        highContrastLight: Color? = nil,
        highContrastDark: Color? = nil
    ) -> Color {
        Color(uiColor: UIColor { traits in
            let highContrast = traits.accessibilityContrast == .high
            if traits.userInterfaceStyle == .light {
                return UIColor(highContrast ? highContrastLight ?? light : light)
            }
            return UIColor(highContrast ? highContrastDark ?? dark : dark)
        })
    }
}

private extension UIColor {
    convenience init(hex: UInt, alpha: CGFloat) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: alpha
        )
    }
}
