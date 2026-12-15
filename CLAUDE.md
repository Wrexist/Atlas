# Atlas — health & fitness iOS app

## Project Overview
Atlas is a native iOS SwiftUI health & fitness app — training,
nutrition (barcode + photo meal scanner via Claude vision), biology /
recovery (HRV, RHR, sleep, Performance Age), AI-assisted research
chat, and optional supplement / protocol tracking. iOS 18+, Swift 5 language mode with targeted strict concurrency,
SwiftData (CloudKit-backed), companion Watch app + two widget targets
+ Live Activities. See `README.md` for the directory layout and
`HANDOFF.md` for the most-recent in-flight state. The Vercel proxy in
`server/` holds the Anthropic key so the iOS binary never ships one.

The repo's legacy name is "Peptide-ai" / "PeptideX" — the product
positioning is Atlas, a health & fitness app. The bundled peptide
database (208 entries) and protocol-tracking surfaces remain
available for the advanced-user audience, but onboarding and the App
Store framing lead with training / nutrition / recovery.

The product name is now **Winday** (renamed from Atlas 2026-12-15); repo
and code identifiers keep their Atlas / Peptide names.

This file configures Claude Code for the codebase's conventions.

## Code Standards
- Write clean, minimal code. No premature abstractions.
- Prefer composition over inheritance.
- Functions should do one thing. If a function needs a comment explaining what it does, split it.
- No unused imports, variables, or dead code. Delete, don't comment out.
- Service convention: stateful services are `final class` singletons (`.shared`); stateless namespaces are caseless `enum`s with static members; pure-computation types are named `*Engine`.
- Design system: colour comes from `AppColor`, type from `AppFont` (use `AppFont.scaled(_:)` rather than `Font.system(size:)` — the latter ignores Dynamic Type), glass from `glassSurface` / `glassControl`, radii and hit targets from `Spacing`. See the "Design system" section of `README.md`. Run `python3 scripts/design-lint.py --all` before committing UI work — it gates CI and is currently at zero errors and zero warnings.
- Error handling at system boundaries only (user input, external APIs, file I/O). Trust internal code.
- IMPORTANT: Never commit secrets, API keys, or credentials. Use environment variables.

## App Store Metadata
- IMPORTANT: The App Description in `APP_STORE_METADATA.md` MUST always
  carry the Terms of Use (EULA) link
  `https://www.apple.com/legal/internet-services/itunes/dev/stdeula/`, the
  Privacy Policy link, and the title, length, and price of every
  auto-renewable product. Apple rejects under Guideline 3.1.2 without them —
  it happened to build 1.2.0 (135).
- App Store Connect has no Terms of Use field for Apple's standard EULA.
  The App Description is the only place that link can live, so it is not
  optional copy — it is the compliance artifact.
- The 4 000-character limit is met by trimming feature copy, never the
  SUBSCRIPTION TERMS block or the two links.
- The same two links must stay tappable on every purchase surface:
  `PaywallView.swift` and `TrialOfferView.swift`.
- Run `python3 scripts/check-store-metadata.py` after touching store copy,
  paywall links, or IAP pricing. It gates CI.

## Git Workflow
- Branch naming: `feature/<name>`, `fix/<name>`, `refactor/<name>`
- Commit messages: imperative mood, under 72 chars, explain WHY not WHAT
- One logical change per commit. Don't mix refactoring with feature work.
- IMPORTANT: Never force-push to main/master without explicit permission.
- Run tests before committing. Don't commit broken code.

## Testing
- Write tests for business logic and edge cases, not trivial getters/setters.
- Test behavior, not implementation. Tests should survive refactoring.
- Prefer integration tests over unit tests for API endpoints.
- Use descriptive test names: `test_<scenario>_<expected_behavior>`

## Context Management
- YOU MUST use subagents for codebase investigation to preserve main context.
- Use /clear between unrelated tasks. Don't let context accumulate.
- Scope explorations narrowly. Never read every file in a directory.
- When investigating, report findings concisely. Don't dump raw file contents.
- For large tasks: explore -> plan -> implement -> verify. Don't skip steps.

## Installed Plugins
These plugins are available. Use them appropriately:
- **superpowers**: TDD, debugging, brainstorming skills. Use for structured workflows.
- **context7**: Live documentation lookup. Use BEFORE writing code that uses external libraries.
- **code-review**: Structured reviews. Use before PRs.
- **security-guidance**: Vulnerability scanning. Runs automatically via hooks.
- **commit-commands**: Git automation. Use for commits and PRs.
- **feature-dev**: End-to-end feature workflow. Use for new features.
- **frontend-design**: UI generation. Use for any frontend work.

## Performance Tips
- Use `/effort max` for architecture decisions and complex debugging.
- Use `/effort high` (default) for implementation work.
- Use `/effort low` for linting fixes, simple renames, formatting.
- Use `/fast` when iterating rapidly on small changes.
- Use `opusplan` mode to plan with Opus and implement with Sonnet (saves tokens).
- Trigger deep reasoning with "ultrathink" in prompts for one-off complex turns.

## File Structure
```
.claude/
  settings.json    - Hooks (safety guards)
  skills/          - Reusable workflows (/explore-codebase, /fix-issue, /deep-debug, /new-feature)
  agents/          - Specialized subagents (security-reviewer, code-reviewer, test-writer)
```
