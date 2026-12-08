# Accessibility audit baseline

The nightly PR Checks run (and any PR labelled `run-ui-tests`) audits all
five tabs three times: default, Swedish, and at AX-XXXL text size
(`PeptideUITests.auditAllTabs`). Until 2026-12-05 it had failed every night
since at least 2026-11-04 without naming an element, because the default
handler stopped at the first issue.

`PeptideUITests/AccessibilityAuditBaseline.swift` lists the issue kinds each
tab already had. Any other kind on a tab fails the run, and the full list of
issues is printed every run. Counts are not pinned: the audit only sees what
is on screen, and that moves with the time of day (night-only cards on
Biology) and scroll timing, so the same build gave 79 and 84 issues on two
runs. Remove a kind once its tab is clean; never add one to get green.

The audit can also stop with "Audit failed to complete in time" on a slow
runner; each tab gets one retry before that fails the test.

## First full count (2026-12-05, main da98d58, default pass)

| Tab | Contrast | Dynamic Type partial | Dynamic Type none | Text clipped |
| --- | ---: | ---: | ---: | ---: |
| Today | 7 | 2 | 1 | 0 |
| Train | 6 | 10 | 0 | 3 |
| Meals | 7 | 17 | 1 | 1 |
| Biology | 8 | 6 | 0 | 0 |
| Habits | 7 | 3 | 0 | 0 |

Biology also showed "unsupported" and more clipped text on a night run,
from its vitals card. The per-element lists are in the PR #518 job logs.

## Known causes, biggest first

1. **"Dynamic Type partially unsupported" is mostly not ours to fix.**
   `AppFont.scaled` used to size text once, so a live text-size change
   left it stale; since PR #576 it reads `TextSizeObserver` and redraws.
   The counts barely moved (Swedish pass: Meals 18, Train 17), and the
   check also flags text-style fonts and the system navigation title
   ("Träning"), so most of what remains is how the audit judges SwiftUI
   text in constrained rows, not a fixed size.
2. **Text under the tab bar and the top edge.** Since PR #576
   `scrollReveal` no longer dims cards resting at the bottom, but the
   audit still reports contrast on text drawn under the floating tab bar
   (y > ~800) and on the sticky title as it fades in.
3. **Deliberate caps.** `WeekDayStrip` and `WelcomeHeader` stop growing at
   AX2, and the `HeroMetricTrio` rings keep a fixed diameter with
   `minimumScaleFactor(0.5)` (the Today "0/3" that is fully unsupported).
   These were chosen to keep layouts intact at AX sizes.
4. **Small fixed rows.** The starter routine subtitle on Train
   (`StarterRoutineSuggestions`, 11 pt, `lineLimit(2)`) clips its muscle
   list; the water chips on Meals use `fixedSize()` inside a fixed-width chip.

## Running the audit on a PR

The `run-ui-tests` label runs the whole UI test target, ScreenshotTests
included, and that no longer fits in the build-check job's 75-minute limit:
the job is cancelled partway through ScreenshotTests. The audit tests run
first, so read their result from the job log ("Accessibility audit: N
issue(s)" and the `PeptideUITests.PeptideUITests` test cases), then remove
the label so the PR's own checks can finish.
