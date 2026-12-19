/**
 * Vercel proxy route for Atlas's AI weekly summary. Auth, limits and
 * the upstream call are the shared `forwardToAnthropic` path; this
 * route owns the whole prompt, because the client sends only an
 * aggregate, never text.
 *
 * iOS env vars (Info.plist or scheme env):
 *   WEEKLY_SUMMARY_ENDPOINT = https://<deploy>/api/weekly-summary
 *   WEEKLY_SUMMARY_SECRET   = the PROXY_SHARED_SECRET value
 *
 * Payload from the iOS client: `{ aggregate: WeeklyAggregate }`.
 * The aggregate is anonymized — no peptide names, no UUIDs, no raw
 * dates beyond `weekStart`. See `Peptide/Models/WeeklySummary.swift`
 * for the full privacy contract. `aggregate.body` (optional) carries up
 * to four structured "your body this week" facts from Apple Health; they
 * reach the model as short fixed-template lines, never as client text.
 * `aggregate.behavior` (optional) carries "is it working?" numbers: day
 * scores, habits, the week's own plan, weight change and the top lift's
 * estimated 1-rep max; they become fixed-template lines the same way.
 *
 * Returns: `{ text: string, generatedAt: ISOString }`.
 *
 * A verified Pro entitlement is required (403 `pro_required`
 * otherwise); the app falls back to its offline recap on any refusal.
 */
import { forwardToAnthropic, THINKING_OFF } from './_lib/anthropic-proxy.js';
import { localeTag } from './_lib/locale.js';
import { intEnv } from './_lib/rate-limit.js';

const MODEL = 'claude-sonnet-5';
// ~400 words: the ~150-word target with room to finish a sentence.
// A reply that still hits the cap is refused, never cached half-done.
const MAX_TOKENS = 500;
// The aggregate is tiny; nothing larger is legitimate.
const MAX_BODY_BYTES = 64 * 1024;

const SYSTEM_PROMPT = [
  "You are Winday's weekly coach. Summarize the user's last 7 days in 2-3 short paragraphs, ~150 words total.",
  "",
  "Tone: honest, encouraging, never alarmist. Personal but not familiar — like a thoughtful coach, not a friend.",
  "",
  "Rules:",
  "• Never make medical claims. Avoid: \"should\", \"must\", \"proven\", \"treat\", \"cure\", \"diagnose\", \"prescribe\".",
  "• Don't speculate on causation. Say \"trended with\" or \"alongside\", never \"caused\" or \"because of\".",
  "• If a stat or section is missing or marked null, don't mention it — never invent data. The aggregate leaves out anything the user doesn't track.",
  "• No compound names, dosages, or Protocol specifics — the aggregate doesn't carry them, and you must not guess.",
  "• Use the numbers provided verbatim. Percentages arrive as whole numbers: if pctPercent is 86, say 86 %, not \"strong\" or \"most\".",
  "• Check-in averages (energyAvg, sleepQualityAvg, recoveryAvg, moodAvg, focusAvg) are 1-5 self-ratings, not hours or percentages. sleepQualityAvg is how well the user rated their sleep, not hours slept.",
  "• compositeDelta is the change in the average 1-5 check-in score versus the previous week. Mention it only when it is at least 0.2 either way, and then in words (up or down), never as a raw number. A smaller value, including 0, may mean there was no earlier week to compare with, so say nothing about it.",
  "• bodyThisWeek, when present, holds up to 4 short lines from Apple Health on how the user's body did this week, each already set against the user's own usual. Mention them in at most two sentences, as information only: never diagnose, never advise, and never call a value good, bad, worrying or healthy. A line marked steady is within ordinary week-to-week variation. A recovery pattern is a pattern in the user's own data, not proof: say \"tended to\" or \"alongside\", never \"caused\".",
  "• behaviorThisWeek, when present, holds short lines on what the user did this week: day scores, habits, their own weekly plan, weight change and their most-trained lift. Mention at most two of them, plainly and with their numbers. A weight change is information, never praise or criticism, and a plan not reached is never a failure: say how far it got.",
  "• nutrition.uncountedDays, when present, is how many days the user paused or marked as incomplete. They are already left out of the nutrition averages: never call them missed or off-target, and mention them at most once, plainly.",
  "• Write in the language named after the aggregate.",
  "• Never use emoji.",
  "",
  "Structure:",
  "1. One sentence opener: how the week went overall.",
  "2. 2-3 specific observations grounded in the numbers present. Lead with training days, nutrition, HRV, and check-in averages such as sleep. Protocols are an optional extra: never open with doses, and give adherence and streak at most one short clause near the end, only when they're present.",
  "3. One forward-looking line for next week — encouraging, not prescriptive.",
  "",
  "Output: plain text, no markdown, no bullet points, no headings. The iOS card renders the paragraphs as-is."
].join("\n");

/**
 * Rebuilds the aggregate from an explicit allowlist of known fields
 * (see `WeeklyAggregate` in `Peptide/Models/WeeklySummary.swift`) with
 * a per-field type check. Returns null when `weekStart` is missing or
 * a block is malformed. Unknown keys — and any free-text a tampered
 * client may have appended — are dropped, so only this bounded shape
 * ever reaches the model prompt: a client cannot smuggle a large
 * adversarial blob into the prompt or inflate the token count.
 *
 * Blocks with nothing to report are left out: the app always sends
 * compliance, streak and labs, and a user who tracks no protocols or
 * labs was getting "you completed 0 % of your doses" or "you logged
 * 0 lab panels" in their recap.
 */
function asNum(v) {
  return typeof v === 'number' && Number.isFinite(v) ? v : undefined;
}
// Averages arrive as raw quotients (3.6666666666666665); the prompt
// quotes numbers verbatim, so they are rounded to one decimal here.
function asRounded(v) {
  const n = asNum(v);
  return n === undefined ? undefined : Math.round(n * 10) / 10;
}
function asInt(v) {
  const n = asNum(v);
  return n === undefined ? undefined : Math.trunc(n);
}

// The client sends 0–1 fractions; the prompt quotes whole percentages.
function asPercent(v) {
  return Math.round(Math.min(Math.max(asNum(v) ?? 0, 0), 1) * 100);
}

// The only values the app sends (see `HomeView`); anything else would
// be a free-text channel into the prompt.
const INSIGHT_CATEGORIES = new Set(['positive', 'warning', 'neutral']);

function sanitiseAggregate(agg) {
  if (!agg || typeof agg !== 'object') return null;
  // Strict ISO-date (no time component). The iOS encoder emits
  // `YYYY-MM-DD` (10 chars); a looser cap let a truncated datetime
  // through which could narrow down the user's timezone if correlated
  // externally.
  if (typeof agg.weekStart !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(agg.weekStart)) return null;

  const clean = { weekStart: agg.weekStart };

  const c = agg.compliance;
  if (c !== undefined) {
    if (!c || typeof c !== 'object') return null;
    const completed = asInt(c.completed);
    const total = asInt(c.total);
    if (completed === undefined || total === undefined) return null;
    if (total < 0 || total > 200) return null; // a week can't exceed this; reject blatant noise
    if (total > 0) {
      clean.compliance = {
        completed: Math.min(Math.max(completed, 0), total),
        total,
        pctPercent: asPercent(c.pct),
        bestDayPercent: asPercent(c.bestDayPct),
        activeDaysCount: asInt(c.activeDaysCount) ?? 0,
      };
    }
  }

  const s = agg.streak;
  if (s && typeof s === 'object') {
    const streak = { current: asInt(s.current) ?? 0, best: asInt(s.best) ?? 0 };
    if (streak.current > 0 || streak.best > 0) clean.streak = streak;
  }

  const o = agg.outcomes;
  if (o && typeof o === 'object') {
    // Left out when the app sent none rather than reported as a flat week.
    const compositeDelta = asRounded(o.compositeDelta);
    clean.outcomes = {
      energyAvg: asRounded(o.energyAvg) ?? 0,
      // Renamed so the model can't read a 1-5 rating as hours slept.
      sleepQualityAvg: asRounded(o.sleepAvg) ?? 0,
      recoveryAvg: asRounded(o.recoveryAvg) ?? 0,
      moodAvg: asRounded(o.moodAvg) ?? 0,
      focusAvg: asRounded(o.focusAvg) ?? 0,
      ...(compositeDelta === undefined ? {} : { compositeDelta }),
      checkInsCount: asInt(o.checkInsCount) ?? 0,
    };
  }

  const n = agg.nutrition;
  if (n && typeof n === 'object') {
    clean.nutrition = {
      avgCalories: asInt(n.avgCalories) ?? 0,
      targetCalories: asInt(n.targetCalories) ?? 0,
      mealLoggingDays: asInt(n.mealLoggingDays) ?? 0,
      proteinAvgG: asInt(n.proteinAvgG) ?? 0,
      proteinTargetG: asInt(n.proteinTargetG) ?? 0,
    };
    const uncounted = asInt(n.uncountedDays);
    if (uncounted > 0 && uncounted <= 7) clean.nutrition.uncountedDays = uncounted;
  }

  const b = agg.biometrics;
  if (b && typeof b === 'object') {
    const bio = {};
    if (asInt(b.hrvAvg) !== undefined) bio.hrvAvg = asInt(b.hrvAvg);
    if (asInt(b.hrvDelta) !== undefined) bio.hrvDelta = asInt(b.hrvDelta);
    clean.biometrics = bio;
  }

  const tr = agg.training;
  if (tr && typeof tr === 'object') {
    const sessionDays = asInt(tr.sessionDays);
    if (sessionDays !== undefined && sessionDays > 0 && sessionDays <= 7) {
      clean.training = { sessionDays };
    }
  }

  const l = agg.labs;
  if (l && typeof l === 'object' && asInt(l.newPanelsLogged) > 0) {
    clean.labs = { newPanelsLogged: asInt(l.newPanelsLogged) };
  }

  if (INSIGHT_CATEGORIES.has(agg.topInsightCategory)) {
    clean.topInsightCategory = agg.topInsightCategory;
  }

  const body = bodyLines(agg.body);
  if (body) clean.bodyThisWeek = body;

  const behavior = behaviorLines(agg.behavior);
  if (behavior) clean.behaviorThisWeek = behavior;

  return clean;
}

// "Your body this week" (see `WeeklyBodyEngine` in the app). The client
// sends structured facts; each becomes one fixed-template line here, so
// only allowlisted words and bounded numbers ever reach the prompt.
const MAX_BODY_FACTS = 4;
const BODY_DIRECTIONS = new Map([
  ['up', 'up'],
  ['down', 'down'],
  ['steady', 'steady, within ordinary week-to-week variation'],
]);
const PATTERN_HABITS = new Map([
  ['lateMeal', 'a last meal under 3 h before sleep'],
  ['hardTraining', 'a hard training day'],
  ['shortSleep', 'a night 45 min or more shorter than usual'],
]);

function inRange(v, min, max) {
  const n = asNum(v);
  return n !== undefined && n >= min && n <= max ? n : undefined;
}

function hoursMinutes(seconds) {
  const minutes = Math.round(seconds / 60);
  return `${Math.floor(minutes / 60)} h ${minutes % 60} min`;
}

function patternLine(fact) {
  const percent = inRange(fact.value, -100, 100);
  const habit = PATTERN_HABITS.get(fact.factor);
  if (percent === undefined || !habit || Math.round(percent) === 0) return undefined;
  const way = percent > 0 ? 'higher' : 'lower';
  return `Recovery pattern in the user's own recent nights (a pattern, not proof): overnight HRV tended to run ${Math.abs(Math.round(percent))}% ${way} on nights after ${habit}.`;
}

function bodyLine(fact) {
  if (!fact || typeof fact !== 'object') return undefined;
  if (fact.kind === 'recoveryPattern') return patternLine(fact);
  const direction = BODY_DIRECTIONS.get(fact.direction);
  if (!direction) return undefined;
  const pair = (min, max) => {
    const value = inRange(fact.value, min, max);
    const reference = inRange(fact.reference, min, max);
    return value === undefined || reference === undefined ? undefined : [value, reference];
  };
  let values;
  switch (fact.kind) {
    case 'sleep':
      if (!(values = pair(0, 86_400))) return undefined;
      return `Sleep: averaged ${hoursMinutes(values[0])} asleep a night, vs ${hoursMinutes(values[1])} the week before (${direction}).`;
    case 'hrv':
      if (!(values = pair(1, 300))) return undefined;
      return `Overnight HRV: median ${Math.round(values[0])} ms this week vs the user's 28-day normal of ${Math.round(values[1])} ms (${direction}).`;
    case 'restingHeartRate':
      if (!(values = pair(20, 250))) return undefined;
      return `Resting heart rate: median ${Math.round(values[0])} bpm this week vs the user's 28-day normal of ${Math.round(values[1])} bpm (${direction}).`;
    case 'trainingLoad':
      if (!(values = pair(0, 100_000))) return undefined;
      return `Training load (workout minutes × effort 1-10): ${Math.round(values[0])} vs the user's usual week of ${Math.round(values[1])} (${direction}).`;
    case 'stress':
      if (!(values = pair(0, 100))) return undefined;
      return `Stress while sitting still (the app's 0-100 estimate from heart rate and HRV against the user's own normal, not a diagnosis): averaged ${Math.round(values[0])} a day vs ${Math.round(values[1])} the week before (${direction}).`;
    default:
      return undefined;
  }
}

function bodyLines(body) {
  if (!Array.isArray(body)) return undefined;
  const kinds = new Set();
  const lines = [];
  for (const fact of body.slice(0, MAX_BODY_FACTS)) {
    const line = bodyLine(fact);
    if (!line || kinds.has(fact.kind)) continue;
    kinds.add(fact.kind);
    lines.push(line);
  }
  return lines.length > 0 ? lines : undefined;
}

// "Is it working?" (see `WeeklyBehaviorEngine` in the app). Numbers and
// allowlisted codes only; each fact becomes one fixed-template line.
const PLAN_GOALS = new Map([
  ['sessions', (n) => `${n} training sessions`],
  ['protein', (n) => `protein target reached on ${n} days`],
  ['bedtime', (n) => `in bed by the planned time on ${n} nights`],
  ['steps', (n) => `step goal reached on ${n} days`],
]);

function oneDecimal(v) {
  return Math.round(v * 10) / 10;
}

function dayScoreLine(score) {
  if (!score || typeof score !== 'object') return undefined;
  const average = inRange(score.average, 0, 100);
  const days = inRange(score.closedDays, 1, 7);
  if (average === undefined || days === undefined) return undefined;
  const closed = Math.trunc(days) === 1 ? '1 closed day' : `${Math.trunc(days)} closed days`;
  const previous = inRange(score.previousAverage, 0, 100);
  const vs = previous === undefined ? '' : `, vs ${Math.round(previous)} the week before`;
  return `Day score (the app's 0-100 rating of how much of the user's own daily plan they did): averaged ${Math.round(average)} over ${closed}${vs}.`;
}

function planLine(plan) {
  if (!plan || typeof plan !== 'object') return undefined;
  const goal = PLAN_GOALS.get(plan.kind);
  const target = inRange(plan.target, 1, 14);
  if (!goal || target === undefined) return undefined;
  const line = `The user's own plan for the week: ${goal(Math.trunc(target))}`;
  const done = inRange(plan.done, 0, 14);
  if (done === undefined) return `${line}.`;
  return Math.trunc(done) >= Math.trunc(target)
    ? `${line}; goal reached.`
    : `${line}; ${Math.trunc(done)} of ${Math.trunc(target)} done.`;
}

function weightLine(kg) {
  const change = inRange(kg, -5, 5);
  if (change === undefined) return undefined;
  const amount = oneDecimal(Math.abs(change));
  if (amount === 0) return "Weight: the last 7 days' average weigh-in was unchanged from the 7 days before.";
  return `Weight: the last 7 days' average weigh-in was ${amount} kg ${change > 0 ? 'higher' : 'lower'} than the 7 days before.`;
}

function liftLine(lift) {
  if (!lift || typeof lift !== 'object') return undefined;
  const latest = inRange(lift.latestKg, 1, 1_000);
  const change = inRange(lift.changeKg, -500, 500);
  if (latest === undefined || change === undefined) return undefined;
  const rounded = oneDecimal(change);
  return `Most-trained lift over the last 4 weeks: estimated 1-rep max ${oneDecimal(latest)} kg, ${rounded > 0 ? '+' : ''}${rounded} kg since the first of those workouts.`;
}

function behaviorLines(behavior) {
  if (!behavior || typeof behavior !== 'object') return undefined;
  const habits = inRange(behavior.habitsDone, 0, 1);
  const lines = [
    dayScoreLine(behavior.dayScore),
    habits === undefined ? undefined : `Habits: ${Math.round(habits * 100)}% of due habit days done.`,
    planLine(behavior.plan),
    weightLine(behavior.weightChangeKg),
    liftLine(behavior.topLift),
  ].filter(Boolean);
  return lines.length > 0 ? lines : undefined;
}

// The app ships English and Swedish. The body's `locale` (the app's UI
// language plus region) picks the recap language; older builds sent only
// Accept-Language, so that header is the fallback. Either way the tag goes
// through the shared, capped check before it reaches the prompt, and any
// language other than Swedish gets English.
function recapLocale(req) {
  if (req.body?.locale !== undefined) return localeTag(req.body.locale);
  const header = req.headers?.['accept-language'];
  return localeTag(typeof header === 'string' ? header.split(',')[0].split(';')[0].trim() : undefined);
}

function recapLanguage(locale) {
  return locale.split(/[-_]/)[0].toLowerCase() === 'sv' ? 'Swedish' : 'English';
}

function buildUserPrompt(aggregate, locale) {
  // Pretty-printed JSON is what the model reads best.
  return [
    "Here is the user's aggregate for the past week. Write the summary.",
    "",
    "```json",
    JSON.stringify(aggregate, null, 2),
    "```",
    "",
    `User locale: ${locale}. Write the summary in ${recapLanguage(locale)}.`
  ].join("\n");
}

// The aggregate goes in the user message, never the system prompt.
// No prompt caching: the prompt is far below the minimum cacheable
// length, so `cache_control` would be a no-op.
function buildSummaryRequest(body, locale) {
  const aggregate = sanitiseAggregate(body?.aggregate);
  if (!aggregate) return null;
  return {
    model: MODEL,
    max_tokens: MAX_TOKENS,
    // MAX_TOKENS is sized for the recap alone; see THINKING_OFF.
    thinking: THINKING_OFF,
    system: SYSTEM_PROMPT,
    // The aggregate is numbers only, so without the locale the model
    // has no text to mirror and always answered in English.
    messages: [{ role: 'user', content: buildUserPrompt(aggregate, locale) }],
  };
}

function readSummary(data) {
  // A summary cut off at the token cap would be cached for the whole
  // week; a 502 sends the client to its offline formatter instead.
  if (data?.stop_reason === 'max_tokens') {
    console.error('[weekly-summary] reply hit max_tokens');
    return { status: 502, body: { error: { message: 'Truncated response from model' } } };
  }
  const text = Array.isArray(data?.content)
    ? data.content
        .filter((b) => b && b.type === 'text' && typeof b.text === 'string')
        .map((b) => b.text)
        .join('\n\n')
        .trim()
    : '';
  if (!text) {
    console.error('[weekly-summary] empty text in response');
    return { status: 502, body: { error: { message: 'Empty response from model' } } };
  }
  if (data.usage) {
    console.log('[weekly-summary] usage', JSON.stringify({
      input: data.usage.input_tokens ?? 0,
      output: data.usage.output_tokens ?? 0,
    }));
  }
  return { status: 200, body: { text, generatedAt: new Date().toISOString() } };
}

export default async function handler(req, res) {
  await forwardToAnthropic(req, res, {
    logLabel: 'weekly-summary',
    buildBody: (body) => buildSummaryRequest(body, recapLocale(req)),
    readResponse: readSummary,
    maxBodyBytes: MAX_BODY_BYTES,
    // Weekly summaries fire at most once per week per user, so 6/min is
    // generous — anything higher is retry-loop noise or abuse.
    rateLimitRpm: intEnv('WEEKLY_RPM', 6),
    // Pro-only in the app (`WeeklySummaryService.isAvailable`); the app
    // sends its StoreKit transaction in X-Atlas-Entitlement.
    requirePro: true,
  });
}
