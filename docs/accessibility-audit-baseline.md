# Accessibility audit baseline

The nightly PR Checks run (and any PR labelled `run-ui-tests`) audits all
five tabs three times: default, Swedish, and at AX-XXXL text size
(`PeptideUITests.auditAllTabs`). Until 2026-12-05 it had failed every night
since at least 2026-11-04 without naming an element, because the default
handler stopped at the first issue.

`PeptideUITests/AccessibilityAuditBaseline.swift` now holds a ceiling per
tab and issue kind. More issues than the ceiling fails the run; the full
list is printed every run. Fixes only lower a ceiling.

## Starting point (2026-12-05, main da98d58)

| Tab | Contrast | Dynamic Type partial | Dynamic Type none | Text clipped |
| --- | ---: | ---: | ---: | ---: |
| Today | 7 | 4 | 1 | 0 |
| Train | 6 | 10 | 0 | 4 |
| Meals | 7 | 17 | 1 | 1 |
| Biology | 8 | 6 | 0 | 1 |
| Habits | 7 | 3 | 0 | 0 |

Ceilings are the highest count across the three passes. The per-element
list from that run is in the PR #518 job log.

## Known causes, biggest first

1. **`AppFont.scaled` is a fixed point size.** It computes the size once from
   `UIFontMetrics` and returns `.system(size:)`, so text does not follow a
   live text-size change unless its view rebuilds. The audit changes the
   size live and reports "partially unsupported" or "unsupported". It has
   about 890 call sites. A fix has to make the font scale with the SwiftUI
   environment, for example a modifier built on `@ScaledMetric` or a view
   that reads `dynamicTypeSize` and passes it as `in:`. Either way it
   touches every screen.
2. **`scrollReveal` fades cards to 35 % near the fold.** Cards that are
   partly on screen are drawn at reduced opacity, so their text fails
   contrast (most contrast hits sit in the lower half of the screen). This
   is the motion design, not a colour token.
3. **Deliberate caps.** `WeekDayStrip` and `WelcomeHeader` stop growing at
   AX2, and the `HeroMetricTrio` rings keep a fixed diameter with
   `minimumScaleFactor(0.5)` (the Today "0/3" that is fully unsupported).
   These were chosen to keep layouts intact at AX sizes.
4. **Small fixed rows.** The starter routine subtitle on Train
   (`StarterRoutineSuggestions`, 11 pt, `lineLimit(2)`) clips its muscle
   list; the water chips on Meals use `fixedSize()` inside a fixed-width chip.
