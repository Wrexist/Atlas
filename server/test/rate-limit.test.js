import test from 'node:test';
import assert from 'node:assert/strict';
import {
  allowRate,
  isBlocked,
  recordLimitStrike,
  costForBody,
  costForBytes,
  dailyBudgetLimit,
  refundSpend,
  withinDailyBudget,
  withinDeviceQuota,
} from '../api/_lib/rate-limit.js';

// The module keeps one in-memory Map for the life of the process, so
// every test uses its own `name` to stay isolated. Tests that mock
// Date pin it far in the past (1970) — any key they leave behind is
// window-expired for tests running at real time.

function setEnv(t, vars) {
  const saved = {};
  for (const [k, v] of Object.entries(vars)) {
    saved[k] = process.env[k];
    if (v === undefined) delete process.env[k];
    else process.env[k] = v;
  }
  t.after(() => {
    for (const [k, v] of Object.entries(saved)) {
      if (v === undefined) delete process.env[k];
      else process.env[k] = v;
    }
  });
}

const NO_REDIS = {
  UPSTASH_REDIS_REST_URL: undefined,
  UPSTASH_REDIS_REST_TOKEN: undefined,
};

function stubFetch(t, impl) {
  const real = globalThis.fetch;
  const calls = [];
  globalThis.fetch = async (...args) => {
    calls.push(args);
    return impl(...args);
  };
  t.after(() => {
    globalThis.fetch = real;
  });
  return calls;
}

test('memory: allows up to the limit, denies past it', async (t) => {
  setEnv(t, NO_REDIS);
  const opts = { name: 'mem-basic', key: '1.2.3.4', limit: 2, windowSeconds: 60 };
  assert.equal(await allowRate(opts), true);
  assert.equal(await allowRate(opts), true);
  assert.equal(await allowRate(opts), false);
});

test('memory: distinct names and keys do not share a bucket', async (t) => {
  setEnv(t, NO_REDIS);
  assert.equal(await allowRate({ name: 'mem-iso-a', key: 'ip', limit: 1, windowSeconds: 60 }), true);
  assert.equal(await allowRate({ name: 'mem-iso-b', key: 'ip', limit: 1, windowSeconds: 60 }), true);
  assert.equal(await allowRate({ name: 'mem-iso-a', key: 'other', limit: 1, windowSeconds: 60 }), true);
  assert.equal(await allowRate({ name: 'mem-iso-a', key: 'ip', limit: 1, windowSeconds: 60 }), false);
});

test('memory: window expiry resets the count', async (t) => {
  setEnv(t, NO_REDIS);
  t.mock.timers.enable({ apis: ['Date'], now: 1_000_000 });
  const opts = { name: 'mem-window', key: 'ip', limit: 1, windowSeconds: 60 };
  assert.equal(await allowRate(opts), true);
  assert.equal(await allowRate(opts), false);
  t.mock.timers.tick(60_001);
  assert.equal(await allowRate(opts), true);
});

test('non-finite or non-positive limit disables the check', async (t) => {
  setEnv(t, NO_REDIS);
  for (const limit of [NaN, 0, -5]) {
    assert.equal(await allowRate({ name: 'mem-off', key: 'ip', limit, windowSeconds: 60 }), true);
  }
});

test('redis: post-increment count governs allow/deny', async (t) => {
  setEnv(t, {
    ...NO_REDIS,
    UPSTASH_REDIS_REST_URL: 'https://fake.upstash.test',
    UPSTASH_REDIS_REST_TOKEN: 'tok',
  });
  let n = 0;
  const calls = stubFetch(t, async () => {
    n += 1;
    return new Response(JSON.stringify([{ result: n }, { result: 1 }]), { status: 200 });
  });

  const opts = { name: 'redis-basic', key: '1.2.3.4', limit: 2, windowSeconds: 60 };
  assert.equal(await allowRate(opts), true);
  assert.equal(await allowRate(opts), true);
  assert.equal(await allowRate(opts), false);

  assert.equal(calls.length, 3);
  const [url, init] = calls[0];
  assert.equal(url, 'https://fake.upstash.test/pipeline');
  assert.equal(init.headers.Authorization, 'Bearer tok');
  const [incr, expire] = JSON.parse(init.body);
  // INCRBY, not INCR: a request can consume more than one unit so the
  // budget tracks payload size rather than bare request count.
  assert.deepEqual([incr[0], incr[2]], ['INCRBY', '1']);
  assert.match(incr[1], /^rl:redis-basic:1\.2\.3\.4:\d+$/);
  assert.deepEqual(expire, ['EXPIRE', incr[1], '120']);
});

test('redis: unreachable or non-2xx falls back to memory', async (t) => {
  setEnv(t, {
    ...NO_REDIS,
    UPSTASH_REDIS_REST_URL: 'https://fake.upstash.test',
    UPSTASH_REDIS_REST_TOKEN: 'tok',
  });
  let mode = 'throw';
  stubFetch(t, async () => {
    if (mode === 'throw') throw new Error('connect refused');
    return new Response('oops', { status: 500 });
  });

  const opts = { name: 'redis-down', key: 'ip', limit: 1, windowSeconds: 60 };
  assert.equal(await allowRate(opts), true); // memory count 1
  mode = '500';
  assert.equal(await allowRate(opts), false); // memory count 2 > limit
});

test('budget: unset env disables; set env caps per UTC day', async (t) => {
  setEnv(t, { ...NO_REDIS, ANTHROPIC_DAILY_REQUEST_BUDGET: undefined });
  assert.equal(await withinDailyBudget(), true);

  setEnv(t, { ANTHROPIC_DAILY_REQUEST_BUDGET: '2' });
  t.mock.timers.enable({ apis: ['Date'], now: 86_400_000 }); // 1970-01-02
  assert.equal(await withinDailyBudget(), true);
  assert.equal(await withinDailyBudget(), true);
  assert.equal(await withinDailyBudget(), false);
  t.mock.timers.tick(86_400_001); // next day → fresh budget
  assert.equal(await withinDailyBudget(), true);
});

test('budget: a rejected request does not consume the shared allowance', async (t) => {
  // The failure this guards: an oversized request arriving with one
  // unit left is rejected, but if it still charges its cost the
  // counter is pushed past the budget and every small request behind
  // it 503s for the rest of the day — without a single upstream token
  // having been spent.
  setEnv(t, { ...NO_REDIS, ANTHROPIC_DAILY_REQUEST_BUDGET: '3' });
  // Day 9: the memory fallback keys on one global bucket, so each test
  // touching it needs its own day or it inherits the previous test's count.
  t.mock.timers.enable({ apis: ['Date'], now: 9 * 86_400_000 });

  assert.equal(await withinDailyBudget({ cost: 2 }), true);   // 2/3
  assert.equal(await withinDailyBudget({ cost: 5 }), false);  // would be 7 — refunded
  assert.equal(await withinDailyBudget({ cost: 1 }), true);   // 3/3, still fits
  assert.equal(await withinDailyBudget({ cost: 1 }), false);  // genuinely full
});

test('cost: a large body costs more than a small one', () => {
  assert.equal(costForBytes(0), 1);
  assert.equal(costForBytes(1024), 1);
  assert.equal(costForBytes(256 * 1024), 1);
  assert.equal(costForBytes(256 * 1024 + 1), 2);
  assert.equal(costForBytes(7 * 1024 * 1024), 28);
  assert.equal(costForBytes('not-a-number'), 1);
});

// ---------------------------------------------------------------------------
// Abuse controls
//
// These are the limits that decide whether one caller with an extracted
// secret can (a) run the bill up and (b) take the service down for everyone
// else. Each test states the abuse it's preventing.
// ---------------------------------------------------------------------------

test('device quota bounds one principal without touching another', async (t) => {
  setEnv(t, { ...NO_REDIS, DEVICE_DAILY_QUOTA: '3' });
  const abuser = { principal: 'quota-test-abuser' };
  const bystander = { principal: 'quota-test-bystander' };

  assert.equal(await withinDeviceQuota(abuser), true);
  assert.equal(await withinDeviceQuota(abuser), true);
  assert.equal(await withinDeviceQuota(abuser), true);
  assert.equal(await withinDeviceQuota(abuser), false, 'fourth request is over quota');
  // The whole point: one bad actor must not consume anyone else's allowance.
  assert.equal(await withinDeviceQuota(bystander), true);
});

test('device quota charges the request cost, not one per call', async (t) => {
  setEnv(t, { ...NO_REDIS, DEVICE_DAILY_QUOTA: '10' });
  const principal = 'quota-cost-test';
  assert.equal(await withinDeviceQuota({ principal, cost: 8 }), true);
  assert.equal(await withinDeviceQuota({ principal, cost: 8 }), false);
});

test('test_refusedDeviceQuotaRequest_givesUnitsBackSoSmallerRequestFits', async (t) => {
  setEnv(t, { ...NO_REDIS, DEVICE_DAILY_QUOTA: '10' });
  const principal = 'quota-refund-test';
  assert.equal(await withinDeviceQuota({ principal, cost: 8 }), true);
  assert.equal(await withinDeviceQuota({ principal, cost: 5 }), false);
  assert.equal(await withinDeviceQuota({ principal, cost: 5 }), false, 'a retry is refused the same way');
  assert.equal(await withinDeviceQuota({ principal, cost: 2 }), true, 'the refused charges were given back');
});

test('test_refundAfterUtcMidnight_returnsTheDayThatWasCharged', async (t) => {
  // A scan charged seconds before UTC midnight whose upstream fails
  // after it: the refund must clear the old day, not hand the new day
  // extra headroom. Days 41-42 keep the global budget bucket to itself.
  setEnv(t, { ...NO_REDIS, DEVICE_DAILY_QUOTA: '10', ANTHROPIC_DAILY_REQUEST_BUDGET: '10' });
  const chargedAt = 42 * 86_400_000 - 10_000;
  t.mock.timers.enable({ apis: ['Date'], now: chargedAt });
  const principal = 'quota-midnight-refund';
  assert.equal(await withinDeviceQuota({ principal, cost: 8, at: chargedAt }), true);
  assert.equal(await withinDailyBudget({ cost: 8, at: chargedAt }), true);

  t.mock.timers.tick(20_000);
  await refundSpend({ principal, cost: 8, at: chargedAt });

  assert.equal(await withinDeviceQuota({ principal, cost: 10, at: chargedAt }), true, 'old day quota back to 0');
  assert.equal(await withinDailyBudget({ cost: 10, at: chargedAt }), true, 'old day budget back to 0');
  assert.equal(await withinDeviceQuota({ principal, cost: 10 }), true);
  assert.equal(await withinDeviceQuota({ principal, cost: 1 }), false, 'new day quota untouched');
  assert.equal(await withinDailyBudget({ cost: 10 }), true);
  assert.equal(await withinDailyBudget({ cost: 1 }), false, 'new day budget untouched');
});

test('device quota disabled at 0', async (t) => {
  setEnv(t, { ...NO_REDIS, DEVICE_DAILY_QUOTA: '0' });
  for (let i = 0; i < 50; i += 1) {
    assert.equal(await withinDeviceQuota({ principal: 'quota-off' }), true);
  }
});

test('daily budget fails CLOSED when redis is configured but unreachable', async (t) => {
  setEnv(t, {
    ...NO_REDIS,
    UPSTASH_REDIS_REST_URL: 'https://fake.upstash.test',
    UPSTASH_REDIS_REST_TOKEN: 'tok',
    ANTHROPIC_DAILY_REQUEST_BUDGET: '100',
    BUDGET_FAIL_OPEN: undefined,
  });
  stubFetch(t, async () => {
    throw new Error('redis down');
  });
  // A spend ceiling that stops applying during an outage is not a ceiling:
  // an outage is exactly when a runaway client would go unnoticed.
  assert.equal(await withinDailyBudget({ cost: 1 }), false);
});

test('daily budget fail-closed is opt-out for deployments that accept the risk', async (t) => {
  setEnv(t, {
    ...NO_REDIS,
    UPSTASH_REDIS_REST_URL: 'https://fake.upstash.test',
    UPSTASH_REDIS_REST_TOKEN: 'tok',
    ANTHROPIC_DAILY_REQUEST_BUDGET: '100',
    BUDGET_FAIL_OPEN: '1',
  });
  stubFetch(t, async () => {
    throw new Error('redis down');
  });
  assert.equal(await withinDailyBudget({ cost: 1 }), true);
});

test('daily budget still uses the memory window when redis was never configured', async (t) => {
  setEnv(t, { ...NO_REDIS, ANTHROPIC_DAILY_REQUEST_BUDGET: '2', BUDGET_FAIL_OPEN: undefined });
  // The memory fallback keys on a single global bucket, so pin a distinct
  // day the way the budget test above does — otherwise this inherits
  // whatever count earlier tests left in the current window.
  t.mock.timers.enable({ apis: ['Date'], now: 5 * 86_400_000 }); // 1970-01-06
  // No Redis configured is not an outage — small deployments keep the
  // best-effort per-instance behaviour rather than being locked out.
  assert.equal(await withinDailyBudget({ cost: 1 }), true);
  assert.equal(await withinDailyBudget({ cost: 1 }), true);
  assert.equal(await withinDailyBudget({ cost: 1 }), false);
});

test('repeat limit strikes escalate to a block', async (t) => {
  setEnv(t, {
    ...NO_REDIS,
    UPSTASH_REDIS_REST_URL: 'https://fake.upstash.test',
    UPSTASH_REDIS_REST_TOKEN: 'tok',
    ABUSE_STRIKES: '3',
    ABUSE_BLOCK_SECONDS: '900',
  });
  let counter = 0;
  const calls = stubFetch(t, async (_url, init) => {
    const [cmd] = JSON.parse(init.body);
    if (cmd[0] === 'INCRBY') {
      counter += 1;
      return new Response(JSON.stringify([{ result: counter }, { result: 1 }]), { status: 200 });
    }
    return new Response(JSON.stringify([{ result: 'OK' }]), { status: 200 });
  });

  const principal = 'striker';
  assert.equal(await recordLimitStrike({ principal }), false);
  assert.equal(await recordLimitStrike({ principal }), false);
  assert.equal(await recordLimitStrike({ principal }), false);
  // Fourth strike crosses the threshold and writes the block key.
  assert.equal(await recordLimitStrike({ principal }), true);

  const setCall = calls.map(([, init]) => JSON.parse(init.body)[0]).find((c) => c[0] === 'SET');
  assert.deepEqual(setCall, ['SET', 'block:striker', '1', 'EX', '900']);
});

test('isBlocked reports an active cooldown and is off when disabled', async (t) => {
  setEnv(t, {
    ...NO_REDIS,
    UPSTASH_REDIS_REST_URL: 'https://fake.upstash.test',
    UPSTASH_REDIS_REST_TOKEN: 'tok',
    ABUSE_BLOCK_SECONDS: '900',
  });
  let stored = null;
  stubFetch(t, async () => new Response(JSON.stringify([{ result: stored }]), { status: 200 }));

  assert.equal(await isBlocked({ principal: 'p' }), false);
  stored = '1';
  assert.equal(await isBlocked({ principal: 'p' }), true);

  process.env.ABUSE_BLOCK_SECONDS = '0';
  assert.equal(await isBlocked({ principal: 'p' }), false, 'disabled by config');
});

test('text-heavy bodies cost their estimated tokens, not their bytes', () => {
  const longText = 'x'.repeat(200_000); // ~50k tokens, under one 256 KB byte unit
  const body = { max_tokens: 800, messages: [{ role: 'user', content: longText }] };
  assert.equal(costForBytes(200_000), 1);
  assert.equal(costForBody(body, 200_000), 13);
});

test('a short question still costs one unit', () => {
  const body = { max_tokens: 800, messages: [{ role: 'user', content: 'hi' }] };
  assert.equal(costForBody(body, 100), 1);
});

test('production gets a daily budget even when none is set', (t) => {
  setEnv(t, { VERCEL_ENV: 'production', ANTHROPIC_DAILY_REQUEST_BUDGET: undefined });
  assert.equal(dailyBudgetLimit(), 20_000);
});

test('an explicit zero budget still disables the cap, and previews default to none', (t) => {
  setEnv(t, { VERCEL_ENV: 'production', ANTHROPIC_DAILY_REQUEST_BUDGET: '0' });
  assert.equal(dailyBudgetLimit(), 0);
  process.env.VERCEL_ENV = 'preview';
  delete process.env.ANTHROPIC_DAILY_REQUEST_BUDGET;
  assert.equal(dailyBudgetLimit(), 0);
});

test('an image costs its high-resolution token estimate', () => {
  const body = { max_tokens: 800, messages: [{ role: 'user', content: [{ type: 'image' }] }] };
  assert.equal(costForBody(body, 100), 1); // 3 800 tokens
  body.messages[0].content.push({ type: 'image' });
  assert.equal(costForBody(body, 100), 2); // 6 800 tokens
});

test('Opus output is weighted by its price over the Sonnet baseline', () => {
  const body = { max_tokens: 6000, messages: [{ role: 'user', content: 'hi' }] };
  assert.equal(costForBody(body, 100), 2);
  assert.equal(costForBody({ ...body, model: 'claude-opus-5-5' }, 100), 3);
});

test('memory cleanup by a per-minute check keeps live daily buckets', async (t) => {
  setEnv(t, { ...NO_REDIS, DEVICE_DAILY_QUOTA: '2' });
  t.mock.timers.enable({ apis: ['Date'], now: 20 * 86_400_000 });
  const principal = 'k:cleanup-daily';
  assert.equal(await withinDeviceQuota({ principal, cost: 2 }), true);

  for (let i = 0; i < 10_001; i += 1) {
    await allowRate({ name: 'cleanup-minute', key: `k:${i}`, limit: 5, windowSeconds: 60 });
  }
  t.mock.timers.tick(61_000);
  // Past 10 000 entries in a fresh minute window: this call prunes.
  await allowRate({ name: 'cleanup-minute', key: 'k:last', limit: 5, windowSeconds: 60 });

  assert.equal(await withinDeviceQuota({ principal, cost: 1 }), false, 'daily quota survived the prune');
});

test('a shared IPv4 principal gets scaled limits; IPv6 and attested keys do not', async (t) => {
  setEnv(t, { ...NO_REDIS, DEVICE_DAILY_QUOTA: '2', SHARED_IP_LIMIT_SCALE: '10' });
  assert.equal(await withinDeviceQuota({ principal: 'ip:100.64.0.1', cost: 20 }), true);
  assert.equal(await withinDeviceQuota({ principal: 'ip:2001:db8::1', cost: 3 }), false);
  assert.equal(await withinDeviceQuota({ principal: 'k:shared-ip-key', cost: 3 }), false);
});

test('a shared IPv4 principal is never abuse-blocked', async (t) => {
  setEnv(t, { ...NO_REDIS, ABUSE_STRIKES: '1', ABUSE_BLOCK_SECONDS: '900' });
  const principal = 'ip:100.64.0.2';
  assert.equal(await recordLimitStrike({ principal }), false);
  assert.equal(await recordLimitStrike({ principal }), false);
  assert.equal(await isBlocked({ principal }), false);
});

test('the abuse block holds in memory when redis is not configured', async (t) => {
  setEnv(t, { ...NO_REDIS, ABUSE_STRIKES: '1', ABUSE_BLOCK_SECONDS: '900' });
  t.mock.timers.enable({ apis: ['Date'], now: 30 * 86_400_000 });
  const principal = 'k:memory-block';
  assert.equal(await recordLimitStrike({ principal }), false);
  assert.equal(await recordLimitStrike({ principal }), true);
  assert.equal(await isBlocked({ principal }), true);
  t.mock.timers.tick(900_001);
  assert.equal(await isBlocked({ principal }), false);
});

test('refundSpend returns units to the device quota and the budget', async (t) => {
  setEnv(t, { ...NO_REDIS, DEVICE_DAILY_QUOTA: '3', ANTHROPIC_DAILY_REQUEST_BUDGET: '3' });
  t.mock.timers.enable({ apis: ['Date'], now: 31 * 86_400_000 });
  const principal = 'k:refund';
  assert.equal(await withinDeviceQuota({ principal, cost: 3 }), true);
  assert.equal(await withinDailyBudget({ cost: 3 }), true);
  await refundSpend({ principal, cost: 3 });
  assert.equal(await withinDeviceQuota({ principal, cost: 3 }), true);
  assert.equal(await withinDailyBudget({ cost: 3 }), true);
});

test('refundSpend sets a TTL so a refund never leaves a key that outlives its window', async (t) => {
  setEnv(t, {
    ...NO_REDIS,
    UPSTASH_REDIS_REST_URL: 'https://fake.upstash.test',
    UPSTASH_REDIS_REST_TOKEN: 'tok',
    DEVICE_DAILY_QUOTA: '3',
    ANTHROPIC_DAILY_REQUEST_BUDGET: '3',
  });
  const calls = stubFetch(t, async () => new Response(JSON.stringify([{ result: -1 }, { result: 1 }])));
  await refundSpend({ principal: 'k:refund-ttl', cost: 1 });
  assert.equal(calls.length, 2);
  for (const [, init] of calls) {
    const [[decr, key], [expire, expireKey, ttl]] = JSON.parse(init.body);
    assert.equal(decr, 'DECRBY');
    assert.equal(expire, 'EXPIRE');
    assert.equal(expireKey, key);
    assert.equal(ttl, String(86_400 * 2));
  }
});
