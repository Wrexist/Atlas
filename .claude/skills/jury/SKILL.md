---
name: jury
description: Run Isac's jury review on any output before it is shown, merged or shipped in the Atlas/Winday project: a panel of 3 independent judge subagents scores it against a rubric and only high scores pass. Use whenever work is about to be reported as done, a PR is about to be merged, screenshots, step pictures, recipes, copy, exercise clips or idea lists have been produced, Isac says "jury", "granska", "betygsätt", "kolla igenom allt", or you are ranking ideas. Use it even when the change looks small, because the standing rule is that nothing reaches Isac unreviewed.
---

# Jury

Isac's standing rule (2026-11-04): review ALL output in detail, and let a jury score it. Only high scores pass, and only passed work is shown to him. He has said this repeatedly because he can't re-inspect everything himself (limited time, ADHD, many projects). The jury is how he gets to trust "done" without checking. Reply to him in Swedish.

Which parts apply: always sections 1, 2 and 6. Section 3 only if the change has visible UI or pictures. Section 4 only for code. Section 5 only if you were asked to merge or ship.

## 1. Pick the artifact type and its bar

| Artifact | Judge lenses (3, always distinct) | Pass bar |
|---|---|---|
| Code / PR diff | correctness reviewer, Swift/iOS engineer (concurrency, SwiftData/CloudKit, Dynamic Type), skeptic hunting regressions and callers of changed signatures | all >= 8 |
| UI screenshots | art director (Apple/Linear feel, one accent, spacing), accessibility reviewer, Swedish-copy and layout checker | all >= 8 |
| Images / clips / step pictures | domain coach, equipment or anatomy expert, art director | all >= 8; step pictures: all >= 7 unless a real defect |
| Text (recipes, copy, step texts, translations) | domain expert checked against online references, native Swedish editor, skeptic | all >= 8 |
| Idea or gap lists | product, engineer, skeptic; weighted score A daily value .3, B fits the app .3, C done before the deadline .2, D ADHD-friendly .2 | rank, cut the bottom, show the rest |

"Real defect" for pictures means: broken hands, bar through the body, leftover background, wrong muscle colour (primary orange, secondary blue), wrong grip. A real defect fails regardless of score. Taste-only complaints at 7+ do not.

Score what the judge can actually see. Things nobody can check here (no Swift compiler, no real device or Watch, CI not yet run) are NOT a reason to score low. List them under "Not verified" in the report and cover them with CI or a screenshot run.

Why different lenses: three copies of the same judge agree with each other and with you. Different lenses disagree usefully.

## 2. Run it

1. Write the rubric once (3-7 criteria, each scored 1-10, plus a list of concrete defects with evidence: file, line, frame, pixel region). Put it in the judge prompt.
2. Spawn the judges as fresh subagents in ONE message. Give them the artifact and the rubric, never your own verdict or "I think it's good" (anchoring). For batches, ~15 items per judge. Only 2 heavy agents run well at once on the 4-CPU container, so keep image/render judges to small batches.
3. Ask for JSON back, in English, exactly: `{"scores": {"<criterion>": 1-10}, "defects": [{"item": "", "evidence": "", "severity": "blocker|real|nit"}], "not_verified": [""], "verdict": "pass|fail"}`.
   If you cannot spawn subagents, run the three lenses one after another yourself, each as a separate pass with its own JSON, and say in the report that the jury was simulated and less independent. Raise the bar of your own verification accordingly (re-read the artifact for each lens).
4. Verify every defect claim yourself against the artifact before acting. Past juries were mostly accurate, but a judge that cannot see the real file invents problems; discard claims with no evidence.
5. Decide: pass only if the bar is met by ALL judges. Do not average. One judge at 5 with a verified defect is a fail, even if the others gave 9. A score under the bar with no verified defect is not a pass either: ask that judge what concrete change would lift it. If the answer is only something unverifiable, re-score the verifiable part; if it is scope or taste, fix it or take it to Isac as an open question. Never report "pass with reservation" as a pass.
6. Fail: fix the verified defects, re-run only the failed items with fresh judges, and say what changed. Do not lower the bar silently.
7. Cap at 3 fix rounds on the same defect. If scores stop moving (hand-tuning by eye converged slowly on clips, 7/59 for rounds), stop tuning and post a decision card for Isac: keep trying, merge on what we have, or stop. Recommend the cheapest honest option. He has chosen "keep trying" before, so offer it, but ask.

## 3. Visual checks (SwiftUI)

There is no Swift compiler in the cloud, so the macOS CI is the only real render. Screenshots must be looked at, not assumed.

1. Add or reuse a capture UI test (`test_capture<Name>`). Capture light, dark, Swedish and English, and Dynamic Type up to AX5 / XXXL.
2. `gh workflow run screenshots.yml -f test_filter=<bare test name> -f publish_branch=screenshots/<name>`, wait for the run, then `git fetch origin screenshots/<name>` and view the images.
3. Capture-test lessons: close the keyboard after typing (`typeText("...\n")`), never centre-swipe over wheels (use margin swipes), open the target before scrolling, find by scrolling, cap fonts via the view's own cap (`AppFont.scaled` ignores the SwiftUI environment cap). A failed capture at XXXL is often the test, not the app: fix and re-run, then judge the pictures.
4. Judges must see the actual images (all variants), not a description. Known cosmetic leftovers should be listed in the result, not hidden.

## 4. Code gates before merge

- `python3 scripts/design-lint.py --all` at zero, `scripts/check-localization.py`, `scripts/check-extracted-strings.py`, and `scripts/check-store-metadata.py` only if store copy/paywall was touched (the app is TestFlight-only, so skip store tasks).
- CI state: `gh api` REST works (`repos/Wrexist/Atlas/pulls/<n>`, `.../commits/<sha>/check-runs`); GraphQL and `gh pr` are refused. `check-extracted-strings.py` needs a Xcode DerivedData build, so it only runs in CI.
- After merging, grep Swift callers of any changed signature. One merge broke another PR this way.
- Check the PR's `mergeable_state`: a conflict silently stops PR Checks from running. CI events for superseded head SHAs are noise.
- Tests need an explicit calendar/timezone (CI runs UTC).

## 5. Merge and ship

Standing permissions from Isac: merge green PRs when the jury and CI are both green, and never wait for dates (no spacing rules between merges). Fix red PRs and keep going. Max ONE TestFlight build per day, and only if much changed; the gate needs main's PR Checks green on the merge SHA. If auto mode blocks a merge, ask the coordinator to attach Isac's own approval before asking him.

## 6. Report

Lead with the result in Swedish. One block per item: scores per judge, what failed and how it was fixed, what was left on purpose (and why), and anything not verified on a real device or Watch. Be honest about weak spots: never write "klar" for work that passed only by a lowered bar. End with `Nästa:` and one line. Save the outcome (bar used, rounds, leftovers) to the project's memory note for the thread so the next session does not repeat the review.
