# Daily reminder cap (A3, January): design

Roadmap A3 asks for one shared cap on how many reminders ring per day
("Max påminnelser per dag"), with medication never counted, merged or
dropped. This document inventories what schedules pending requests
today, counts them for a heavy realistic setup against iOS's limit of
64 pending requests per app, and picks the design.

## 1. Every scheduling call site

| # | Source | Scheduler | Trigger shape | Pending requests it creates | Own share |
|---|---|---|---|---|---|
| 1 | Dose reminders (weekly protocols) | `NotificationService.scheduleNotifications` | Weekly repeat per (weekday, time); a taken dose becomes a one-shot a week later | One per (weekday, time) per protocol. Daily 1x = 7, daily 2x = 14 | Whatever is left (`64 - everything else pending`) |
| 2 | Dose reminders (every-N-days, cycle edges) | same, `appendIntervalRequestsForProtocol` / `appendCycleBoundedWeeklyRequests` | Dated one-shots | 12 occurrences x times per day; up to 14 days near a cycle edge | same |
| 3 | Dose snoozes | `NotificationDelegate` | Time-interval one-shot | 1 per snooze | none |
| 4 | Workout, breakfast, lunch, dinner, weigh-in | `DailyReminderScheduler` via `DailyReminderEngine` + `ReminderTriggerEngine` | One every-day repeat per kind; 7 weekly repeats when the weekdays differ (work schedule moves it, workout on picked days, a kind already done today); work exceptions become one-shots on their day (`moved` closure) | 1 to 7 per kind | 21 |
| 5 | Supplements | `DailyReminderScheduler` via `SupplementEngine.reminderPlan` | Same as 4, one request per merged time | 1 to 7 per time | 12 |
| 6 | Habits | `NotificationService.scheduleHabitReminders` via `HabitReminderEngine` | Same as 4, batched by identical trigger | 1 to 7 per habit time | 26 |
| 7 | Fridge use-by | `FridgeReminderScheduler` | Dated one-shot (18:00 the evening before, or 08:00) | 1 | none |
| 8 | Prep boxes to eat | `PrepBoxReminderScheduler` | Dated one-shot (18:00 the evening before) | 1 | none |
| 9 | Fasting done / still fasting | `FastingStore` via `scheduleOneShot` | Time-interval one-shots | 2 | none |
| 10 | Weekly recap | `WeeklySummaryNotificationScheduler` | Dated one-shot, Sunday 09:00 | 1 | none |
| 11 | Bedtime wind-down, evening close | `BedtimeReminderScheduler` | Dated one-shots; the close joins the wind-down when that rings near it, else rings on its own as a `close` item, ranked right after bedtime (see 3.1.1) | 1 to 2 | none |
| 12 | Rest timer, cooking timers, trial ending | `WorkoutSessionService`, `CookingTimers`, `NotificationService` | One-shots | 1 each while running | none |

## 2. Pending total in a heavy setup

Setup: 3 meals, weigh-in, workout on 4 picked days, 4 habits, 3
supplements at separate times, 2 dose protocols (A: daily at 08:00, B:
every 2 days at 21:00), fridge, prep box, fasting, weekly recap, bedtime.

| Source | Quiet day, no work schedule | Busy day, work schedule on, two kinds logged early |
|---|---|---|
| Doses A (7) + B (12) | 19 | 19 |
| Daily kinds | weigh-in 1 + meals 3 + workout 4 = 8 | weigh-in 7, breakfast 7, lunch 7 (moved at work), dinner 1, workout 4 = 26, capped to 21 |
| Supplements | 3 | 1 + 7 (lunch one moved at work) + 1 = 9 |
| Habits | 4 | 7 + 7 + 1 + 1 = 16 |
| Fridge, prep box, fasting 2, recap, bedtime | 6 | 6 |
| **Total** | **40 / 64** | **71 / 64** |

Today the busy day already overflows. The dose pass gives doses
`64 - (everything else pending)` = 64 - 52 = 12, so 7 dose reminders are
dropped (the dropped-protocol banner shows) — medication gets what is
left, the reverse of the rule. Worse, the passes run in separate tasks
on every activation, so a daily or habit pass that grows after the dose
pass pushes the total past 64, and iOS silently discards requests
beyond the limit without telling us which.

A day-by-day one-shot design cannot fit at all: 7 days x about 10
non-dose moments = 70 requests before a single dose.

## 3. Design

### 3.1 Keep repeating triggers; cap per weekday when planning

Every reminder stays a repeating calendar trigger, exactly as today, so
nothing stops when Atlas is not opened. The cap is applied while
planning, per weekday:

1. Every planned trigger is expanded to its (weekday, minute)
   occurrences: an every-day repeat counts on all 7 weekdays, a weekly
   repeat on its weekday, a one-shot (a skipped day, or a work-schedule
   `moved` day) on the weekday it fires. So a moved one-shot is counted
   on its own day at its moved time.
2. `ReminderBudgetEngine.plan` walks each weekday in priority order:
   dose > workout > meals > weigh-in > supplements > habits (the full
   order, with the one-offs, is in 3.1.1).
   A *moment* is a distinct minute something non-medical rings.
   - Doses are never counted, never moved and never a merge target.
   - Workout, meals and weigh-in are fixed: always kept, always counted.
     They are the anchors `ReminderMergeEngine` already uses, they carry
     their own actions, and they are skipped on days the thing is
     logged. With all five on, they already fill a cap of 5.
   - A supplement or habit at a minute that already rings joins it.
   - Otherwise it is kept as a new moment while the weekday has fewer
     moments than the cap.
   - Past the cap it moves to the nearest kept moment that day (any
     distance; the earlier on a tie). This is `ReminderMergeEngine`'s
     30-minute merge with the window lifted for capped items.
   - A moment within 10 minutes of a dose is not a target (the existing
     `crossTypeCooldownMinutes` rule). If no target is left, the item
     rings on its own: over the cap, never dropped.
3. `ReminderBudgetEngine.applied` rewrites the supplement and habit
   triggers: an every-day repeat whose weekdays move differently becomes
   seven weekly repeats; a weekly repeat changes its time; a one-shot
   moves within its day, and keeps its time if the new one has passed.

"Merge" means the moved reminder rings in the same minute as its host,
stacking with it (habits share the host's thread, as the 30-minute merge
already does). It stays its own request with its own sound and "Done"
action rather than text inside the host's body, because a meal reminder
is skipped on a day the meal is logged: a supplement folded into its
body would then silently vanish.

#### 3.1.1 Evening cap (K5)

A work evening could still ring eight times: the bedtime wind-down,
the close, the user's own reminders ("Tonight" is 20:00), the energy
dip heads-up, the fridge's and the prep boxes' "by tomorrow" were not
counted. With the cap on they now are, from `ReminderBudgetPlanner`,
each on the day it rings (one-offs further than a week out are left
out: a weekday stands for one date). The order is:

dose > bedtime > close > workout > meals > weigh-in > own reminders >
supplements > habits > fridge > prep box > energy dip.

- Bedtime and the user's own reminders are fixed like the anchors: a
  chosen bedtime and a time set by hand are never moved.
- From 17:00 (`eveningStartMinute`) the evening also has its own cap,
  half the daily one rounded up (4 gives 2, 6 gives 3, 8 gives 4). A
  movable reminder past either cap joins the nearest kept moment.
- The fridge and prep box one-shots only ever join a *later* moment
  (`ReminderBudgetEngine.placed`), so "use by tomorrow" never comes
  early; with only an earlier one to join they keep their time.
- The energy dip is last and is dropped past the cap rather than
  moved: "Energy dip around 19:45" at 21:30 would be wrong.
- Fasting, the weekly recap, the blood test reminder and timers stay
  uncapped, as before.

The daily, supplement and habit passes plan against the repeating
reminders and doses only. A one-off rings on one date but would be
counted on its weekday, so it would move that weekday's repeat for
every week after and split an every-day repeat into seven weekly ones.
Bedtime and the close are planned for tonight only, so they are left
out there too. The close, fridge, prep box and dip passes place their
one-off against everything: the repeating reminders, every one-off the
coming week holds (a close that joins the wind-down is not a moment of
its own, and what a pause holds is left out) and themselves. The
repeating reminders go in *committed*, at the times their own plan gives
them: they ring there whatever the one-offs do, so they count toward
both caps but are never moved or dropped, even below a one-off's rank.
A close with no evening room left rides on a later wind-down that
night, else rings at the moment it joined, else at its own time: it
is never lost.

### 3.2 Pending-request budget guard (always on)

Independent of the cap setting. The planned ceiling is 60, leaving 4 of
iOS's 64 for snoozes and timers added between passes. Sources rank
dose > external one-shots > daily kinds > supplements > habits:

- Doses may use `64 - external one-shots`: medication gets slots first,
  and a dose-only user keeps all 64 as today.
- Every other source gets `min(its share, 60 - everything ranked above
  it)`, counted from what iOS actually has pending. A source short of
  room keeps whole reminders in priority order and falls back to the
  next occurrence as a one-shot (`ReminderTriggerEngine.capped`), and
  is only dropped when even one request does not fit. Logged.
- When a higher-ranked pass grows (new protocol, more daily kinds) the
  pass evicts the lowest-ranked pending requests first (habits, then
  supplements, then daily kinds; never doses or external) so the total
  never goes past 60 between passes. Logged. The evicted source re-plans
  into the room left at its next pass (every foreground and background).

With the busy day above: doses keep all 19, daily 21, supplements 9,
habits get 60 - 19 - 6 - 30 = 5: two habits fall back to one-shots
instead of iOS dropping doses.

### 3.3 Setting

Settings > Reminders gets "Max påminnelser per dag": Av, 4, 5, 6, 8,
with "Medicin räknas aldrig." under it. Stored with the daily reminder
settings on the device (`DailyReminderSettings.dailyCap`), not synced:
a cap belongs to the phone that buzzes.

**Default: Av.** The roadmap schedules the cap for January week 3 and
asks for no behaviour changes in the first two weeks of strict use; an
off default lets this ship inert and be switched on deliberately.
The evening cap is the exception (2026-12-18): with the daily cap off,
evenings from 17:00 still ring at most `defaultEveningCap` (3) moments,
because a work evening could otherwise ring eight times.
**Recommended value when switched on: 6** — the five fixed anchors plus
one free moment, so supplements and habits fold into meals instead of
the meals themselves being squeezed. 4 and 5 are below the anchors'
own count and fold every supplement and habit into them.

### 3.4 Failure modes considered

| Failure | Why it can't silently stop reminders |
|---|---|
| App not opened for days | All reminders stay repeating triggers; the cap only changes their minutes. |
| Cap merges into a meal that is then skipped (meal logged) | The moved reminder is its own request; it rings alone at that minute. |
| Merge target moved to before now today | Repeat moves to the target; at worst that one occurrence today is missed, the weekday keeps repeating (same as an edited time today). One-shots keep their time instead. |
| Target near a dose | Excluded; doses are never joined. |
| No target at all | Item keeps its own moment, over the cap. |
| Expansion to 7 weekly triggers raises the count | Applied before each source's `capped` limit, so the share and budget still hold. |
| Doses plus others over 64 | Guard: doses first, lower sources shrink and evict, total ≤ 60. |
| Pass ordering races on activation | Each pass reads iOS's real pending list; higher passes evict lower ones before they could overflow. |
| Cap off | Only the evening cap applies; a quiet evening passes through unchanged (regression-tested). |
| Next week differs from this week (a single work exception) | The budget uses the next 7 days. A repeat placed around an exception is re-planned on the next foreground or background; until then it rings at the placed minute, never not at all. |
