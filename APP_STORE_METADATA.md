# App Store Connect — Winday v1.0.0

> **Rebrand note.** Bundle ID and StoreKit product IDs keep the legacy
> `com.peptidesai.app` prefix so existing TestFlight history and
> subscriber records stay intact. Every user-visible string uses **Winday**.

---

## App Information

| Field | Value |
|---|---|
| **App Name** | `Winday: Fitness & Recovery` *(26 / 30)* |
| **Subtitle** | `Workout Log, Macros & Habits` *(28 / 30)* |
| **Primary Category** | Health & Fitness |
| **Secondary Category** | Sports |
| **Bundle ID** | `com.peptidesai.app` |
| **SKU** | `peptidex-ios-1` |
| **Primary Language** | English (U.S.) |

> **Why this name + subtitle combination:**
> Apple's algorithm treats the Name and Subtitle fields as searchable.
> "Winday: Fitness & Recovery" captures *fitness* and *recovery* — two
> high-volume, conversion-intent terms. The subtitle adds *workout log*
> (a high-intent compound phrase), *macros*, and *habits* — covering
> training, nutrition, and behavior tracking without any overlap.
> The keyword field then fills in terms not already covered.

---

## URLs

> Deploy GitHub Pages before submitting — App Store Connect validates
> the Privacy Policy URL at submission time.
>
> The `docs/` folder ships pure static HTML (no Jekyll, no build step).
> A `.nojekyll` file disables Jekyll preprocessing so files are served
> byte-for-byte. URLs include `.html` exactly as given below.

| Field | Value |
|---|---|
| Marketing URL | `https://wrexist.github.io/Atlas/` |
| Privacy Policy URL | `https://wrexist.github.io/Atlas/privacy.html` |
| Support URL | `https://wrexist.github.io/Atlas/support.html` |
| Terms of Use (EULA) | `https://www.apple.com/legal/internet-services/itunes/dev/stdeula/` |

```bash
# Verify before submitting — each must return HTTP/2 200
curl -sI https://wrexist.github.io/Atlas/             | head -1
curl -sI https://wrexist.github.io/Atlas/privacy.html | head -1
curl -sI https://wrexist.github.io/Atlas/support.html | head -1
curl -sI https://www.apple.com/legal/internet-services/itunes/dev/stdeula/ | head -1
curl -sI https://wrexist.github.io/Atlas/terms.html   | head -1
```

> **Terms of Use is not an App Store Connect field.** App Store Connect
> only exposes a EULA field for *custom* agreements
> (App Information → License Agreement). Winday uses Apple's **standard**
> EULA, so Guideline 3.1.2 is satisfied by putting the link in the
> **App Description** — which the SUBSCRIPTION TERMS block below does.
> `terms.html` on the marketing site points at the same Apple EULA so the
> website footer has a real destination; it is a pointer page, not a
> custom agreement, so nothing needs to be pasted into the License
> Agreement field.

---

## Promotional Text *(170 chars — update anytime without a new build)*

```
Tap a muscle for a session built to grow it, plan meal prep from 163 recipes, and scan a meal in one photo. Wake up to your recovery score. Free to start, no ads.
```
*(162 / 170)*

> Swap this out for launch events, seasonal campaigns, or new-feature
> announcements without needing a build review. Keep the hook punchy
> and lead with a free-tier action so the preview isn't gated. Leave the
> version number out — here and in What's New. The TestFlight workflow
> picks the version at upload time (above Apple's highest, floor 1.6 —
> `AUTO_VERSION_FLOOR` in `ios-testflight.yml`), so any "New in 1.x"
> written ahead of the build can name the wrong number.

---

## Keywords *(100 char limit — comma-separated, NO spaces after commas)*

```
calorie counter,gym,nutrition,hrv,sleep,strength,protein,food,recipe,meal,prep,barcode,muscle,weight
```
*(100 / 100)*

> **ASO rationale — no keyword is wasted:**
> The Name field already indexes *atlas*, *fitness*, *recovery*.
> The Subtitle field already indexes *workout*, *log*, *macros*, *habits*.
> The keyword field adds distinct search intents that are NOT
> covered above:
>
> | Term | Why it's here |
> |---|---|
> | `calorie counter` | Top-5 most-searched nutrition term on App Store |
> | `gym` | Highest-volume single-word fitness intent |
> | `nutrition` | Broad nutrition discovery (distinct from *macros*) |
> | `hrv` | High-intent recovery audience; low competition |
> | `sleep` | Cross-sell from Sleep category searches |
> | `strength` | Differentiates from cardio/yoga apps; weight-training intent |
> | `protein` | High-volume macro-tracking sub-term |
> | `food` | Catches food-diary and food-log queries |
> | `strength` / `muscle` | Weight-training intent the session builder and training screens serve |
> | `meal` / `barcode` | Food-logging queries ("meal log", "barcode scanner") |
> | `recipe` / `prep` | Recipe library and weekly meal prep; Apple combines `meal` + `prep` |
> | `weight` | Weight-tracking and weight-loss discovery |
>
> `peptide`, `supplement` and `biohacker` were dropped in 1.3: they invite
> App Review scrutiny of unapproved-compound content (Guideline 1.4.3).

---

## Description *(4000 char limit)*

```
Tap a muscle and get a session built for growth. Log food by barcode, photo or exact grams, and cook from 163 recipes. Wake up to a Recovery Score built from your HRV, sleep and resting heart rate.

Your logs stay on your device and in your iCloud. No account, no ads, no tracking.

——

WORKOUTS
Winday pre-fills your last weight and reps — confirm or adjust and move on.
• Session builder: tap a muscle, or let Winday pick one that's recovered and short of weekly volume
• Remaining sets adapt as you train, lighter on low-recovery days and deload weeks
• 870+ exercises with animated demos, plus unlimited custom lifts
• Automatic PR detection, supersets and a rest timer on your Lock Screen
• Muscle volume heatmap and full history, including Apple Health cardio

——

NUTRITION
Snap a photo or scan a barcode — macros logged in seconds.
• AI photo meal scanner — 3 free scans a week, never stored by Winday
• Barcode database with millions of products (Open Food Facts)
• Daily calorie and macro rings with TDEE-based targets, plus micronutrients
• Optional one-way sync to Apple Health

——

RECIPES, MEAL PREP & FRIDGE
• 163 recipes ranked for what you still need today — heart your favourites
• Weekly meal prep that plans your boxes and builds the grocery list
• Fridge inventory by photo or barcode, with use-by reminders and recipes from what you have

——

RECOVERY
• Daily Recovery Score (HRV + resting HR + sleep)
• Biological Age metric
• Biomarker trending: weight, body fat, waist, blood pressure
• Lab value tracking: testosterone, vitamin D, lipids, custom panels

——

EVERY DAY
Habits with a 6-month momentum heatmap, daily supplement check-offs, a step
goal, a fasting timer on your Lock Screen, a weekly check-in and Siri shortcuts.

——

APPLE WATCH
Run a full workout from your wrist, even with your iPhone at home. Recovery,
Sleep Score, habit and calorie rings, one-tap dose and water logging, and
watch-face complications.

——

PEPTIDE PROTOCOL TRACKING  (Advanced)
For users following clinician-advised protocols. 208-compound research
database with citations, dose logging, and a cycle calendar.
• Up to 3 active protocols (free) — unlimited with Winday Pro

Winday does not prescribe, recommend, or calculate doses for any compound.
Research and self-tracking only. Medical disclaimer required at first launch.

——

WINDAY PRO
• Unlimited AI meal photo scans (3 free every week)
• Biological Age + full Biology tab — body composition + lab panels
• AI Research assistant and the Sunday AI weekly recap
• Unlimited active protocols
• Full data export (CSV, JSON and PDF)

Always free: workouts, barcodes, recovery, iCloud sync, Watch and widgets.

Monthly $9.99 · Annual $49.99 (save 58%) · Lifetime $169
Free trial: 7 days on Monthly and Annual · Cancel anytime

SUBSCRIPTION TERMS
Winday Pro Monthly ($9.99, renews monthly) and Winday Pro Annual ($49.99, renews
yearly) are auto-renewable. Winday Pro Lifetime ($169) is a one-time purchase and
does not renew. Payment is charged to your Apple Account at confirmation.
Subscriptions renew unless auto-renew is turned off at least 24 hours before the
period ends. Manage or cancel in Settings → your name → Subscriptions.
Unused free-trial time is forfeited on purchase.

Terms of Use (EULA): https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
Privacy Policy: https://wrexist.github.io/Atlas/privacy.html

——

PRIVATE BY DEFAULT
• No ads, no tracking, no data brokers
• Your logs stay on-device or in your private iCloud — we cannot see them
• AI features send only what's needed (a meal photo, weekly averages), never stored by Winday

——

MEDICAL DISCLAIMER
Winday is an educational reference and personal tracking journal. It is not a
medical device and does not provide medical advice, diagnose conditions,
recommend doses, or replace a clinician. Always consult a licensed healthcare
provider before starting, changing, or stopping any training, nutrition,
supplement, or peptide protocol.
```

*(3 983 / 4 000 — 17 chars of headroom. The SUBSCRIPTION TERMS block and
both links are required by Guideline 3.1.2 — do not trim them to make room
for copy.)*

---

## "What's New" *(4000 char limit)*

```
A coach for every set, a kitchen that plans the week, and a whole new look.

SMARTER TRAINING
• Tap a muscle, or let Winday pick, and get a session built around what's recovered and short of weekly volume
• Your remaining sets adjust while you train when a set lands under or over target
• Lighter suggestions on low-recovery days and deload weeks
• Routines carry supersets and progress your weights for you
• Animated exercise demos above the muscle map
• Apple Health workouts, cardio included, now show in your history
• Run a whole workout on Apple Watch with your iPhone left at home
• Export your workouts as CSV for a coach (Pro)

RECIPES, MEAL PREP AND FRIDGE
• 163 recipes ranked for what you still need today, with one-tap favourites
• Weekly meal prep: plan your boxes, shop from one grocery list, get a nudge before they expire
• Fridge: add food by photo or barcode, get use-by reminders, cook from what you have
• Copy a meal or a whole day onto today
• Track sodium, potassium, iron, calcium, vitamin D and B12, read from scans and labels

EVERY DAY
• Daily supplements with one-tap check-offs on Today
• A daily step goal
• Your running fast on the Lock Screen and in a widget
• A weekly check-in with your weight trend and how closely you kept to plan
• Siri shortcuts for workouts, weigh-ins and fasting

BIOLOGY
• Ask Winday: chat about your Biological Age (Pro)
• Two weeks of sleep stages, timing and sleep debt
• Log body fat, waist, blood pressure and temperature, on charts with a range picker
• See how your VO2 max and resting heart rate compare with people your age
• A health journal, and scanned lab reports that stay on your device

A NEW LOOK
• A premium redesign with a new light mode
• New icons and sliding tabs
• Winday now speaks Swedish

Feedback → support@peptidesai.com
```

*(1 806 / 4 000)*
---

## Age Rating

**Recommended: 17+**

| Question | Answer |
|---|---|
| Unrestricted Web Access | No |
| Gambling | No |
| Contests | No |
| Medical / Treatment Information | **Frequent / Intense** |
| Drug, Alcohol, or Tobacco References | **Infrequent / Mild** |
| Sexual Content, Nudity, Violence, Profanity, Horror | None |
| User-Generated Content | No |

> 17+ is the correct and expected rating for a protocol-tracking app.
> Setting it accurately prevents back-and-forth with App Review and
> signals transparency. Do not attempt to rate it lower.

---

## App Privacy (Privacy Nutrition Label)

| Question | Answer |
|---|---|
| Do you or your third-party partners collect data from this app? | **Yes** |
| Tracking (ATT)? | **No** |

Declare exactly four data types: two collected by the RevenueCat SDK
(observer mode, subscription infrastructure — configured in
`PeptideApp.swift`), and two by the crash reports `CrashReportUploader`
posts to the Winday proxy, which forwards them to Sentry (MetricKit
diagnostics; on by default, Settings → Share crash reports):

| Category | Data type | Linked to identity | Tracking | Purpose |
|---|---|---|---|---|
| Purchases | Purchase History | No | No | App Functionality |
| Identifiers | User ID (anonymous RevenueCat app-user ID) | No | No | App Functionality |
| Diagnostics | Crash Data | No | No | App Functionality |
| Diagnostics | Performance Data (hangs, CPU / disk-write exceptions, slow launches) | No | No | App Functionality |

If App Review questions the HealthKit entitlement: HealthKit data is
analyzed on-device and is not retained off-device. The one exception is
the opt-in Pro weekly summary, which sends weekly *averages* of HRV,
resting heart rate, and sleep hours (no raw samples, no identifiers) to
our AI proxy to generate the recap; the request is processed transiently
and not stored, which is why it is not a collected-data category. Meal
photos sent to the AI meal scanner are handled the same way.

### Before adding any upload of user data

The app's only upload outside user-invoked AI features is the crash
report above: onboarding funnel events stay on-device. A build that
starts sending anything new off the device MUST first:

1. Update this nutrition label.
2. Update the `PrivacyInfo.xcprivacy` collected-data-types arrays.
3. Update `PrivacySummaryView` ("no backend / data never leaves your
   phone" claims) and the screenshot deck slot that renders it.
4. Update `docs/privacy.html`.

### Privacy manifest coverage

| Target | File | Declared Required-Reason API |
|---|---|---|
| Peptide (main app) | `Peptide/Resources/PrivacyInfo.xcprivacy` | `UserDefaults` → reason `CA92.1` (same-app access) |
| PeptideWidgets | `PeptideWidgets/PrivacyInfo.xcprivacy` | None — file I/O via App Group only |
| PeptideWatch | `PeptideWatch/PrivacyInfo.xcprivacy` | None — file I/O via App Group only |

Re-audit before each release if new persistence, file I/O, or
performance-monitoring code lands.

---

## Export Compliance

`ITSAppUsesNonExemptEncryption = false` is set in `project.yml`.
No further export-compliance questions will be asked.

---

## Subscriptions (In-App Purchases)

| Product | Product ID | Type | Price | Trial |
|---|---|---|---|---|
| Winday Pro Monthly | `com.peptidesai.app.pro.monthly` | Auto-Renewable | $9.99 / mo | 7 days |
| Winday Pro Annual | `com.peptidesai.app.pro.annual` | Auto-Renewable | $49.99 / yr | 7 days |
| Winday Pro Lifetime | `com.peptidesai.app.pro.lifetime` | Non-Consumable | $169.00 | — |

**Subscription group name:** `Winday Pro`

> Product IDs keep the `com.peptidesai.app` prefix so existing
> subscribers and StoreKit sandbox history are not disrupted.
> Only the display names switch from "PeptideX Pro" to "Atlas Pro", and later to "Winday Pro".

### Guideline 3.1.2 disclosure requirements

Because two of these products auto-renew, **every one** of the following
must appear in the App Description (see the SUBSCRIPTION TERMS block) —
having them only on the in-app paywall is what got build 1.2.0 (135)
rejected:

| Required | Where it lives in the description |
|---|---|
| Subscription title | `Winday Pro Monthly` / `Winday Pro Annual` |
| Length of subscription | "renews monthly" / "renews yearly" |
| Price per period | `$9.99` / `$49.99` |
| Functional Terms of Use (EULA) link | `https://www.apple.com/legal/internet-services/itunes/dev/stdeula/` |
| Functional Privacy Policy link | `https://wrexist.github.io/Atlas/privacy.html` |

The same two links must also stay tappable on the paywall
(`PaywallView.swift`) and the onboarding trial offer
(`TrialOfferView.swift`).

### Localization copy

App Store Connect caps an in-app purchase description at 45 characters.
List only what Winday Pro actually unlocks: the Watch, widgets, Live
Activities and iCloud sync are free, as the App Description says.

**Winday Pro Monthly**
- Display Name: `Winday Pro Monthly`
- Description: `AI meal scans, Biology, Research and export`

**Winday Pro Annual**
- Display Name: `Winday Pro Annual`
- Description: `A full year of Winday Pro. Save 58%.`

**Winday Pro Lifetime** *(Non-Consumable IAP, not a subscription)*
- Display Name: `Winday Pro Lifetime`
- Description: `Winday Pro forever. One payment, no renewals.`

---

## Screenshots

> A dedicated Claude prompt for generating polished screenshot mockups is in
> `SCREENSHOT_PROMPT.md`. Paste it into Claude.ai to get a full HTML/CSS
> mockup for each of the 8 slots below.

### Device sizes required

| Device class | Canvas size | Notes |
|---|---|---|
| **iPhone 6.9"** (16 Pro Max) | **1320 × 2868 px** | Required — primary set |
| iPhone 6.5" (11 Pro Max) | 1242 × 2688 px | Optional legacy fallback |
| **iPad Pro 13"** (M4) | **2064 × 2752 px** | Required if iPad-targeted |
| **Apple Watch Ultra 3** | **422 × 514 px** | Required while the Watch app ships — or Series 11/10 at 416 × 496 |

The Apple Watch sets are rendered, not captured: `node render.mjs --watch`
in `marketing/app-store/` draws every watch slot from `screens-watch/`.
`marketing/app-store/README.md` maps each App Store Connect slot to its folder.

Capture with: `xcrun simctl io booted screenshot ~/Desktop/ss-01.png`
or Xcode Device toolbar → Screenshot button on a physical device.

### Overlay anatomy (apply to every screenshot)

```
┌─────────────────────────────────┐
│                                 │
│   [STATUS BAR — real or fake]   │
│                                 │
│   ┌─────────────────────────┐   │
│   │                         │   │
│   │    ACTUAL APP UI        │   │  ← 75–80% of frame height
│   │   (populated with       │   │
│   │    realistic data)      │   │
│   │                         │   │
│   └─────────────────────────┘   │
│                                 │
│   HEADLINE TEXT                 │  ← 32–36pt bold, white
│   Sub-caption line              │  ← 18–20pt regular, 70% white
│   [ATLAS PRO badge if gated]    │  ← pill: accent colour, 14pt
│                                 │
└─────────────────────────────────┘
```

Background: deep charcoal (`#0D0D12`) or the app's own dark gradient.
Font: SF Pro Display (or close equivalent in mockup tools).
Pro badge pill: `#7B5CFF` background, white text, 6pt corner radius.

---

### Screenshot 1 — Today / Recovery Dashboard  *(FREE)*

**What to show**
Today tab fully loaded. Large Recovery Score ring at 78% (green), three
stat tiles below it: HRV 62 ms · RHR 54 bpm · Sleep 7.4 h. Below that,
a workout card ("Push Day · 6 exercises") and a macro ring (1,840 / 2,400
kcal). Status bar: 9:41 AM, full battery/signal.

**App state to set up**
Connect Apple Health test data or manually enter: HRV 62, RHR 54, sleep
7.4 h. Have an active workout template named "Push Day". Log a breakfast
with ~500 kcal earlier in the day.

**Overlay copy**
- Headline: `Know if you're ready to train.`
- Sub-caption: `Recovery Score · HRV · Sleep · Resting HR`
- Pro badge: **none**

**Composition note**
Crop so the Recovery Score ring is the top visual anchor. This is the
first screenshot a browser sees — it must convey "daily intelligence"
at a glance.

---

### Screenshot 2 — Active Workout / Set Logging  *(FREE)*

**What to show**
Active workout view mid-session. Exercise "Bench Press" is selected. The
set row shows: Set 3 · 90 kg · 8 reps (pre-filled from last session in
lighter text). Rest timer circle visible at bottom edge counting 1:24.
Muscle heatmap strip at very bottom showing chest/anterior delt lit up.

**App state to set up**
Start a workout with Bench Press already logged twice (so Set 3 pre-fills
correctly). Do not dismiss the rest timer.

**Overlay copy**
- Headline: `Log sets in 2 taps.`
- Sub-caption: `Pre-filled from last session · Auto rest timer · PR detection`
- Pro badge: **none**

**Composition note**
Show the pre-filled value visually distinct (lighter / ghost text) from
confirmed sets so the "2-tap" hook is obvious without reading the caption.

---

### Screenshot 3 — Meal Scanner: Per-Item Review  *(FREE)*

**What to show**
Photo meal scanner review screen. Detected items: "Chicken breast · 180g
· 297 kcal", "Brown rice · 150g · 195 kcal", "Broccoli · 120g · 41 kcal".
Each item has a portion stepper and a checkmark toggle. "Add 3 items" CTA
button at bottom. Macro breakdown ring visible in the background.

**App state to set up**
Scan a real plate of food with the photo scanner. Alternatively capture
the review UI with realistic mock data already populated.

**Overlay copy**
- Headline: `Snap a photo. Every item logged.`
- Sub-caption: `AI identifies each food · Edit portions · Save to library`
- Pro badge: **none**

**Composition note**
The per-item breakdown is the key differentiator vs. competitors — make
sure at least 2 distinct food items are visible. Show the portion stepper
on at least one item.

---

### Screenshot 4 — Biology Tab: Biological Age  *(ATLAS PRO)*

**What to show**
Biology tab. Bio Age dial front-and-centre showing "28.4" in large
mint-green text (user is chronologically 32 — 3.6 years younger). Delta
badge reads "3.6 years younger", over "Chronological age 32 · High
confidence". Below the hero, the "What's driving it" card: diverging
bars for HRV −2.5 y, resting heart rate −1.8 y, sleep +0.7 y. Deep
cosmic/purple gradient background.

**App state to set up**
Enable Pro in debug settings. Have at least 7 days of HealthKit data
(HRV, RHR, sleep). Profile age: 32. The Bio Age engine will compute the
displayed value from real data.

**Overlay copy**
- Headline: `See your Biological Age.`
- Sub-caption: `HRV · Sleep · Resting HR · Biological Age`
- Pro badge: `Winday Pro — subscription required`

**Composition note**
The cosmic background and glowing dial are the visual hook. Frame the
dial as the hero — it should occupy at least 40% of the screenshot
height. This is the biggest Pro conversion screenshot.

---

### Screenshot 5 — Nutrition Targets Editor  *(FREE)*

**What to show**
Nutrition targets editor open. Hero calorie display: "2,340 kcal".
Proportional macro bar below it (protein orange, carbs blue, fat yellow
at roughly 35/45/20 split). "Recommended for you" banner showing
goal-derived suggestion. Three glass input cards: Protein 195 g, Carbs
265 g, Fat 52 g. Goal chip "Build Muscle" lit at the top.

**App state to set up**
Open Profile → Nutrition Targets. Body metrics set (male, 80 kg, 178 cm,
28 y, moderately active, goal: Build Muscle). Tap "Recommended for you"
to populate the values before screenshotting.

**Overlay copy**
- Headline: `Targets built for your goal.`
- Sub-caption: `Goal-aware recommendations · Live macro preview`
- Pro badge: **none**

---

### Screenshot 6 — Habits: 6-Month Heatmap  *(FREE)*

**What to show**
Habits tab with two habits visible. "Morning walk" — 47-day streak,
heatmap below filled 80% green with a few orange/empty gaps. "Cold
shower" — 12-day streak. The 6-month grid is the main visual. Week labels
on the left edge (Mon / Wed / Fri), month labels across the top.

**App state to set up**
Create habits and manually seed 6 months of completion data in the test
device (or use a pre-seeded simulator snapshot). Aim for mostly green
with realistic gaps — perfection looks fake.

**Overlay copy**
- Headline: `Build momentum that sticks.`
- Sub-caption: `Daily streaks · 6-month heatmap · Smart reminders`
- Pro badge: **none**

---

### Screenshot 7 — Protocols: Dose Logging  *(FREE / PRO)*

**What to show**
Protocol detail view. Active protocol "BPC-157 + TB-500" with a compliance
ring at 87%. Today's dose card: "BPC-157 · 250 mcg · 7:30 AM · Sub-Q
abdomen" marked as taken (green checkmark). Timeline below showing 5 days
of dose history. Research citation chip visible at the top.

**App state to set up**
Create a 2-compound protocol with today's dose already logged. This shows
the free tier working without a Pro badge.

**Overlay copy**
- Headline: `Track every protocol. Down to the dose.`
- Sub-caption: `208 compounds · Dose log · Reminders · Community protocols`
- Pro badge: **none** (up to 3 protocols is free)

**Composition note**
Keep the medical disclaimer chip visible somewhere on screen — it signals
to App Review that the disclaimer is in-app, not just in the description.

---

### Screenshot 8 — Paywall  *(REQUIRED BY APP REVIEW)*

**What to show**
Paywall full screen. Three plan rows stacked full-width:
- Annual · $49.99/year · "7-day free trial" · "SAVE 58%" chip
- Monthly · $9.99/month · "7-day free trial"
- Lifetime · $169 · "FOREVER" chip · "One-time purchase"

Auto-renew disclosure visible above the CTA. Terms of Use and Privacy
Policy links visible at the bottom. "Winday Pro" headline at top with 5–6
feature bullets below it.

**App state to set up**
Navigate to Profile → Upgrade. Paywall renders live from StoreKit in
Sandbox — prices auto-populate.

**Overlay copy**
- Headline: `Try free. Upgrade when ready.`
- Sub-caption: `7-day free trial · Cancel anytime in Settings`
- Pro badge: **none** (this IS the paywall screen)

**Critical:** This screenshot is checked by App Review. The disclosure
text, Terms link, and Privacy link must be legible at screenshot size.
Do not crop them out.

---

### Guideline 2.3.2 — Pro-feature labeling checklist

| Screenshot | Pro-gated? | Badge required? |
|---|---|---|
| 1 — Today Dashboard | No | No |
| 2 — Workout Logging | No | No |
| 3 — Meal Scanner | No | No |
| 4 — Biology / Bio Age | **Yes** | **Yes — `Winday Pro — subscription required`** |
| 5 — Nutrition Targets | No | No |
| 6 — Habits | No | No |
| 7 — Protocols | No (free up to 3) | No |
| 8 — Paywall | n/a — is the paywall | No |

Free features: workout logging (rest timer, PR detection), barcode + photo
meal scanning (3 AI scans a week), four base biomarkers (weight, HRV, RHR,
sleep), Recovery, habit tracking, up to 3 active protocols, dose logging,
local reminders, peptide library, iCloud sync, Apple Watch app and
complications, Home Screen widgets, Live Activities.

Pro features (badge required on screenshots): unlimited AI meal scans,
Biological Age and the full Biology tab (body composition + lab panels),
AI Research assistant and the weekly AI recap, unlimited protocols, full
data export (CSV, JSON, PDF).

---

## Review Information

### Contact

| Field | Value |
|---|---|
| First name | `<YOUR FIRST NAME>` |
| Last name | `<YOUR LAST NAME>` |
| Phone | `<YOUR PHONE>` |
| Email | `review@peptidesai.com` |

### Notes for App Review

```
Thank you for reviewing Winday.

SIGN-IN
Sign in with Apple is optional. Every feature works without an account
— on the onboarding name screen, enter a name and tap Continue without
touching the Sign in with Apple button.
If you do sign in: Profile → Account exposes Sign Out and Delete Account.
Delete Account wipes all SwiftData records and the Keychain entry, then
propagates the delete through the user's private CloudKit zone.

HEALTHKIT
HealthKit access is requested from the optional "Connect Apple Health"
row on the onboarding "Stay on track" screen, or later from the Profile tab — the user always initiates
it. Winday reads six metrics from Apple Health: HRV, resting heart
rate, VO2 max, sleep, sleeping wrist temperature, and step count. It
optionally writes meal macros (calories, protein, carbs, fat) if the
user enables "Write meals to Apple Health" from Profile, and finished
workouts, weigh-ins and water (reading weight back from scales) if the
user enables "Sync workouts, weight and water". Both
NSHealthShareUsageDescription and NSHealthUpdateUsageDescription are
declared in Info.plist with strings describing their exact use,
including the one off-device flow: the opt-in Pro weekly summary sends
weekly averages of HRV, resting heart rate, and sleep hours (no raw
samples, no identifiers) to our AI proxy to write the recap; nothing is
stored. Denying Health access hides the recovery surfaces only — no
other feature is blocked.

NOTIFICATIONS
Requested from the optional "Stay on track" screen in onboarding, or the
first time a reminder is enabled. Denying disables reminders only;
nothing else is blocked.

PEPTIDE CONTENT
The peptide database is educational — 208 compounds with research
citations. Winday does not sell, prescribe, source, or recommend any
compound. The medical disclaimer is acknowledged during onboarding
(two-tap confirmation, timestamp persisted) and visible on every peptide
detail screen. Peptides are referenced as research chemicals; language
such as "buy," "order," "vendor," or "source" does not appear in the app.

SUBSCRIPTIONS
Profile → Upgrade opens the paywall. Sandbox accounts work without
setup. Trial lengths: 7 days on both Monthly and Annual. Lifetime is a
one-time non-consumable IAP. Restore Purchases is on the paywall.
All three products (Monthly, Annual, Lifetime) must be approved in App
Store Connect before submission.

PRIVACY
No developer-operated backend for user data; no advertising or tracking
SDKs, no third-party crash-reporting SDK, no advertising identifiers. Three optional AI
features (meal photo scanning, the Pro research assistant, the Pro
weekly summary) call our proxy server, which forwards the request to
Anthropic's Claude API — the proxy holds the API key, requests are
processed transiently and not stored, and the weekly summary sends only
weekly averages (no raw Health samples, no identifiers). The RevenueCat
SDK runs in observer mode for subscription infrastructure and receives
StoreKit transaction data under an anonymous ID; the app's privacy
label and PrivacyInfo.xcprivacy declare Purchase History and User ID
(not linked to identity, no tracking). Other network use: StoreKit 2,
Sign in with Apple (optional), CloudKit (user's private zone, developer
cannot access), Open Food Facts for barcode lookups, and MetricKit crash
reports (app/OS version, device model, where in the code the fault
occurred; no identifiers or health data) sent through our proxy, on by
default and switchable in Settings — declared as Crash Data and
Performance Data, not linked. Each binary ships its own
PrivacyInfo.xcprivacy with NSPrivacyTracking = false.

Support: support@peptidesai.com
```

---

## Submission Pre-Flight Checklist

Run through every item before hitting Submit in App Store Connect.

**URLs**
- [ ] `https://wrexist.github.io/Atlas/` returns HTTP/2 200
- [ ] `https://wrexist.github.io/Atlas/privacy.html` returns HTTP/2 200 and renders readable text without JavaScript
- [ ] `https://wrexist.github.io/Atlas/support.html` returns HTTP/2 200
- [ ] `https://wrexist.github.io/Atlas/terms.html` returns HTTP/2 200
- [ ] `https://www.apple.com/legal/internet-services/itunes/dev/stdeula/` returns HTTP/2 200

**Guideline 3.1.2 — subscription metadata** *(cause of the 1.2.0 (135) rejection)*
- [ ] Description contains the SUBSCRIPTION TERMS block with title, length, and price for both auto-renewable products
- [ ] Description contains the Terms of Use (EULA) URL as plain text so App Store Connect renders it as a tappable link
- [ ] Description contains the Privacy Policy URL
- [ ] Both links open in Safari from the live App Store listing after the description is saved
- [ ] Paywall and onboarding trial offer still show Terms + Privacy links

**Build & Device**
- [ ] TestFlight build uploaded and installable
- [ ] Cold launch tested on a real iPhone (not Simulator only)
- [ ] HealthKit, paywall, widget, Watch app verified on device
- [ ] Zero crashes in Xcode device logs during the full user flow

**App Store Connect fields**
- [ ] App Name: `Winday: Fitness & Recovery`
- [ ] Subtitle: `Workout Log, Macros & Habits`
- [ ] Keywords pasted exactly (90 chars, no spaces after commas)
- [ ] Promotional Text pasted (155 chars)
- [ ] Description pasted (3 983 chars)
- [ ] What's New pasted
- [ ] Age rating set to 17+
- [ ] App Privacy questionnaire: Yes, the four data types in "App Privacy" above (RevenueCat + Diagnostics), no tracking
- [ ] Review Notes pasted verbatim from above

**Screenshots**
- [ ] 6–8 screenshots uploaded for 6.9" iPhone (1320 × 2868)
- [ ] 6–8 screenshots uploaded for 13" iPad (2064 × 2752)
- [ ] 6 Apple Watch screenshots uploaded, one size used in every localization: Ultra 3 (422 × 514, `marketing/app-store/screenshots-watch-ultra3/`) or Series 11/10 (416 × 496, `screenshots-watch-s10/`)
- [ ] Every Pro-feature screenshot carries `Winday Pro — subscription required` badge
- [ ] Paywall screenshot (slot 8) present and shows auto-renew disclosure + Terms + Privacy links
- [ ] No screenshots show a splash, login, or empty state

**IAPs**
- [ ] Winday Pro Monthly (`com.peptidesai.app.pro.monthly`) — approved, 7-day trial set
- [ ] Winday Pro Annual (`com.peptidesai.app.pro.annual`) — approved, 7-day trial set
- [ ] Winday Pro Lifetime (`com.peptidesai.app.pro.lifetime`) — approved
- [ ] Subscription group named `Winday Pro`

**Final**
- [ ] `review@peptidesai.com` inbox is monitored
- [ ] If rejected: reply in Resolution Center within 24 h to preserve queue position
