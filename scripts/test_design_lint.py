#!/usr/bin/env python3
"""Tests for the two checkers in this directory.

These exist because of a real failure on this branch. `rule_glow` matched
only literal `.shadow(color:)`, so it could not see `AppShadow.accentGlow` —
the token every ring glow in the app actually uses — and it skipped any glow
anchored to a `.stroke()`. It reported **zero** while nine accent glows were
in the codebase, and that clean report was written into the audit as
evidence the rule was enforced.

A checker that is silently blind is worse than no checker: it converts an
unexamined area into a false assurance. So every rule gets a positive case
that must fire and a negative case that must not.

    python3 scripts/test_design_lint.py
"""

from __future__ import annotations

import importlib.util
import pathlib
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent


def _load(name: str, filename: str):
    spec = importlib.util.spec_from_file_location(name, HERE / filename)
    mod = importlib.util.module_from_spec(spec)
    # @dataclass resolves annotations via sys.modules[cls.__module__]; without
    # this the import fails with an opaque AttributeError on None.
    sys.modules[name] = mod
    spec.loader.exec_module(mod)
    return mod


lint = _load("design_lint", "design-lint.py")
contrast = _load("contrast_check", "contrast-check.py")

# (rule, filename it must be judged as, source that MUST fire,
#                                       source that MUST NOT)
CASES = [
    ("rule_title_case_copy", "Foo.swift",
     'Text("Days of Week")\n.alert("Remove Profile Photo?", isPresented: $x) { }',
     'Text("Days of week")\nButton("Connect Apple Health") { }\nText("Terms of Use")'),

    ("rule_forced_color_scheme", "Foo.swift",
     'var body: some View { Text("hi").preferredColorScheme(.dark) }',
     'var body: some View { Text("hi").preferredColorScheme(theme.displayMode.preferredScheme) }'),

    ("rule_accent_gradient_fill", "Foo.swift",
     '.foregroundStyle(AppColor.onAccent)\n.background { Capsule().fill(LinearGradient(colors: [AppColor.accentPrimary, AppColor.accentLight], startPoint: .leading, endPoint: .trailing)) }',
     '.foregroundStyle(AppColor.onAccent)\n.background { Capsule().fill(AppColor.accentFill) }'),

    ("rule_unguarded_loop", "Foo.swift",
     '.onAppear { withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { x = true } }',
     '@Environment(\\.accessibilityReduceMotion) private var reduceMotion\n.onAppear { guard !reduceMotion else { return }\nwithAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { x = true } }'),

    ("rule_motion_unaware_animation", "Foo.swift",
     '.animation(AppAnimation.springSnappy, value: isLoading)',
     '.animation(AppAnimation.motionAware(AppAnimation.springSnappy, reduceMotion: reduceMotion), value: x)\nToggle(isOn: $flag.animation(AppAnimation.springSnappy)) { }'),

    ("rule_raw_sensory_feedback", "Foo.swift",
     '.sensoryFeedback(.selection, trigger: selection)',
     '.appSensoryFeedback(.selection, trigger: selection)'),

    ("rule_raw_colour", "Foo.swift",
     '.foregroundStyle(Color(hex: 0xFF0000))',
     '.foregroundStyle(AppColor.textPrimary)'),

    ("rule_raw_colour", "Foo.swift",
     'let tint = Color(hex: UInt(habit.tintHex))',
     'let tint = HabitTintCatalog.color(for: habit.tintHex)'),

    ("rule_accent_gradient_fill", "Foo.swift",
     '.foregroundStyle(isActive ? AppColor.onAccent : AppColor.textPrimary)\n.background { Capsule().fill(isActive ? AppColor.accentPrimary : AppColor.surfaceSecondary) }',
     'case .solid: AppColor.onAccent\nCapsule().fill((tint ?? AppColor.accentPrimary).opacity(0.2))'),

    ("rule_fixed_font", "Foo.swift",
     'Text("a").font(.system(size: 13, weight: .bold))',
     'Text("a").font(AppFont.scaled(13, weight: .bold))'),

    ("rule_fixed_font", "Foo.swift",
     'Text("a").font(.system(.title2, design: .rounded, weight: .heavy))',
     'Text("a").font(AppFont.scaled(24, weight: .heavy, design: .rounded, relativeTo: .title2))'),

    ("rule_fixed_font", "Foo.swift",
     'Text("a").font(.system(size: 44, weight: .heavy))',
     'Text("a").font(AppFont.scaled(44, weight: .heavy, relativeTo: .largeTitle))'),

    ("rule_system_font_modifier", "Foo.swift",
     'Image(systemName: "photo").font(.system(size: 40))',
     'Image(systemName: "photo").font(AppFont.scaled(40, relativeTo: .largeTitle))'),

    ("rule_bare_text_style_font", "Foo.swift",
     'Image(systemName: icon).font(.caption)\nText("a").font(.title2.weight(.bold))',
     'Image(systemName: icon).font(AppFont.caption2)\nText("a").font(AppFont.title2)'),

    ("rule_accent_ink_on_wash", "Foo.swift",
     'Text(title)\n    .font(AppFont.chipText)\n    .foregroundStyle(AppColor.accentLight)\n    .padding(.horizontal, Spacing.md)\n    .background { Capsule().fill(AppColor.accentPrimary.opacity(0.18)) }',
     'Text(title)\n    .foregroundStyle(AppColor.accentInkOnWash)\n    .background { Capsule().fill(AppColor.accentPrimary.opacity(0.18)) }\nImage(systemName: "pill")\n    .foregroundStyle(AppColor.accentLight)\n    .background(Circle().fill(AppColor.accentPrimary.opacity(0.15)))'),

    ("rule_accent_ink_on_wash", "Foo.swift",
     'Text("Add set")\n    .foregroundStyle(AppColor.accentPrimary)\n    .background(Capsule().fill(AppColor.accentPrimary.opacity(0.10)))',
     'Image(systemName: "plus")\n    .foregroundStyle(AppColor.accentPrimary)\n    .background(Circle().fill(AppColor.accentPrimary.opacity(0.15)))'),

    ("rule_glow", "Foo.swift",
     'MetricRing().appShadow(AppShadow.accentGlow)',
     'MetricRing().appShadow(AppShadow.glassElevated)'),

    ("rule_glow", "Foo.swift",
     'Circle().trim(from: 0, to: p).stroke(tint, lineWidth: 8)\n.shadow(color: AppColor.accentPrimary, radius: 16, y: 4)',
     'Circle().fill(tint)\n.shadow(color: AppColor.accentPrimary, radius: 16, y: 4)'),

    ("rule_glow", "Foo.swift",
     'ZStack {\n  Circle().fill(accent.opacity(0.2)).frame(width: 84, height: 84).blur(radius: 18)\n  Image(systemName: "star")\n}',
     'ZStack {\n  Circle().fill(accent).frame(width: 84, height: 84)\n  Image(systemName: "star")\n}'),

    ("rule_placeholder_copy", "Foo.swift",
     'Text("Coming soon")',
     'Text("Log your first workout")'),

    ("rule_untargeted_animation", "Foo.swift",
     'Text("a").animation(.easeOut(duration: 0.2))',
     'Text("a").animation(.easeOut(duration: 0.2), value: count)'),

    ("rule_unnamed_motion", "Foo.swift",
     'Button { withAnimation { page += 1 } } label: { Text("Next") }',
     'Button { withAnimation(AppAnimation.springSnappy) { page += 1 } } label: { Text("Next") }'),

    ("rule_curve_literal", "Foo.swift",
     'Text("a").animation(.spring(response: 0.42, dampingFraction: 0.78), value: step)',
     'Circle().motionAwareLoop(AppAnimation.breathe, autoreverses: true, isRunning: $on)'),

    ("rule_placeholder_as_label", "Foo.swift",
     'HStack {\n  Text("Sets")\n  TextField("0", text: $sets)\n    .keyboardType(.numberPad)\n}',
     'HStack {\n  Text("Sets")\n  TextField("0", text: $sets)\n    .accessibilityLabel("Sets")\n}'),

    ("rule_raw_material", "Foo.swift",
     'Capsule().fill(.ultraThinMaterial)',
     'Text("hi").glassControl(.capsule, interactive: false)'),

    ("rule_raw_material", "Foo.swift",
     'VStack { Text("hi") }.background(.regularMaterial)',
     'VStack { Text("hi") }.presentationBackground(.ultraThinMaterial)'),

    # The real defect: the footer floats, so the ScrollView's last row is
    # unreachable behind it. The negative is the same screen done right —
    # the footer reserves its space through the design-system modifier.
    ("rule_floating_footer", "Foo.swift",
     'ZStack {\n  ScrollView { content }\n  VStack {\n    Spacer()\n    Button("Continue") { advance() }\n  }\n}',
     'ZStack {\n  ScrollView { content }\n}\n.pinnedFooter { Button("Continue") { advance() } }'),

    # A VStack that opens with a Spacer is only the bug when it strands a
    # control. Over a photo pager it is a caption, and firing on that would
    # only teach people to ignore the rule.
    ("rule_floating_footer", "Foo.swift",
     'ZStack {\n  List { rows }\n  VStack(spacing: Spacing.md) {\n    Spacer()\n    Toggle("Metric", isOn: $metric)\n  }\n}',
     'ZStack {\n  TabView { pages }\n  VStack(spacing: Spacing.md) {\n    Spacer()\n    dateChip(filename: selected)\n  }\n}'),

    # `.title` is a `Font.TextStyle` case, not a `UIFont.TextStyle` one. The
    # call sites read identically and this one broke the build.
    ("rule_text_style", "Foo.swift",
     'Text("8:14").font(AppFont.scaled(34, weight: .heavy, relativeTo: .title))',
     'Text("8:14").font(AppFont.scaled(34, weight: .heavy, relativeTo: .title1))'),

    ("rule_display_scale_ramp", "Foo.swift",
     'Image(systemName: "camera").font(AppFont.scaled(56,\n    weight: .light))',
     'Image(systemName: "camera").font(AppFont.scaled(56, weight: .light, relativeTo: .largeTitle))\nText("a").font(AppFont.scaled(16))'),

    ("rule_pure_neutral", "ColorTheme.swift",
     'static let ink = Color(light: 0x000000, dark: 0xFFFFFF)',
     'static let ink = Color(light: 0x111114, dark: 0xF7F7FA)'),
]


def run() -> int:
    failures: list[str] = []

    for rule_name, filename, positive, negative in CASES:
        rule = getattr(lint, rule_name)
        for label, source, want_hit in (("positive", positive, True),
                                        ("negative", negative, False)):
            path = lint.FEATURES / filename
            code = lint.blank_previews(lint.strip_comments(source))
            hits = rule(path, source, code)
            if bool(hits) != want_hit:
                failures.append(
                    f"{rule_name} [{label}] expected "
                    f"{'a finding' if want_hit else 'no finding'}, got {len(hits)}")

    # Preview scaffolding must never be judged as shipping UI.
    preview = '#Preview {\n    Text("x").preferredColorScheme(.dark)\n}'
    code = lint.blank_previews(lint.strip_comments(preview))
    if lint.rule_forced_color_scheme(lint.FEATURES / "Foo.swift", preview, code):
        failures.append("blank_previews: a #Preview body was judged as shipping code")

    # Services and Models are in scope for SwiftUI colours, but a UIKit
    # canvas (PDF export, sticker renders) is not a themed view.
    services = lint.SERVICES / "FooEngine.swift"
    for source, want_hit in (("return Color(red: 0.55, green: 0.5, blue: 0.85)", True),
                             ("let ink = UIColor(red: 0.38, green: 0.6, blue: 1, alpha: 1)\nUIColor.white.setFill()", False)):
        code = lint.blank_previews(lint.strip_comments(source))
        if bool(lint.rule_raw_colour(services, source, code)) != want_hit:
            failures.append(f"rule_raw_colour [Services] expected {'a finding' if want_hit else 'no finding'}")

    # Contrast maths, against values checkable by hand.
    for fg, bg, expected in ((0xFFFFFF, 0x000000, 21.0),
                             (0x000000, 0x000000, 1.0),
                             (0x767676, 0xFFFFFF, 4.54)):
        got = contrast.contrast(fg, bg)
        if abs(got - expected) > 0.02:
            failures.append(f"contrast({fg:#08x},{bg:#08x}) = {got:.2f}, expected {expected}")

    # The real tokens must parse — a silent parse failure would report zero pairs.
    tokens = contrast.parse_tokens(contrast.COLOR_THEME)
    ramps = contrast.parse_ramps(contrast.APP_THEME)
    if len(tokens) < 20:
        failures.append(f"parse_tokens found only {len(tokens)} tokens")
    if len(ramps) < 5:
        failures.append(f"parse_ramps found only {len(ramps)} ramps")
    if len(contrast.parse_categories(contrast.MODEL_COLORS)) != 7:
        failures.append("parse_categories did not find all 7 categories")
    if len(contrast.parse_tiers()) != 5:
        failures.append("parse_tiers did not find all 5 tiers")
    if len(contrast.parse_habit_tints()) < 10:
        failures.append("parse_habit_tints found too few swatches")

    for f in failures:
        print(f"FAIL  {f}")
    total = len(CASES) * 2 + 2 + 1 + 3 + 5
    print(f"\n{total - len(failures)}/{total} passed")
    return 1 if failures else 0


def unknown_rule_fails() -> int:
    """A mistyped --rule must fail loudly, never report a clean pass."""
    typo = subprocess.run([sys.executable, str(HERE / "design-lint.py"), "--rule", "no-such-rule"],
                          capture_output=True, text=True)
    if typo.returncode != 2 or "valid rules" not in typo.stderr:
        print(f"FAIL  --rule no-such-rule exited {typo.returncode}, expected 2 with the valid names")
        return 1
    print("--rule no-such-rule rejected")
    return 0


def max_warnings_gates() -> int:
    """--max-warnings must fail above the cap and only above it."""
    cases = (((0, 1, None), 0), ((0, 1, 0), 1), ((0, 0, 0), 0), ((0, 2, 2), 0), ((1, 0, None), 1))
    bad = [(args, want) for args, want in cases if lint.exit_code(*args) != want]
    for args, want in bad:
        print(f"FAIL  exit_code{args} != {want}")
    if not bad:
        print("--max-warnings gates on the warning count")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(max(run(), unknown_rule_fails(), max_warnings_gates()))
