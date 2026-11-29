'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { createAiAnalysisCache, memoryStore } = require('./aiAnalysisCache');

const listing = { address: '가상시 예시구 1-1', type: 'hotel', rooms: 30 };

function setup(opts = {}) {
  let clock = 0;
  let calls = 0;
  const analyze = opts.analyze || (async (input) => { calls++; return { summary: `분석:${input.address}` }; });
  const cache = createAiAnalysisCache({ store: memoryStore(), analyze, now: () => clock, ...opts });
  return { cache, advance: (h) => { clock += h * 3600_000; }, calls: () => calls };
}

test('second view within TTL is served from cache', async () => {
  const t = setup();
  await t.cache.get(1, listing);
  const r = await t.cache.get(1, listing);
  assert.equal(r.cached, true);
  assert.equal(t.calls(), 1);
});

test('expired entry triggers a new analysis', async () => {
  const t = setup();
  await t.cache.get(1, listing);
  t.advance(25);
  assert.equal((await t.cache.get(1, listing)).cached, false);
  assert.equal(t.calls(), 2);
});

test('changed input invalidates cache even within TTL', async () => {
  const t = setup();
  await t.cache.get(1, listing);
  const r = await t.cache.get(1, { ...listing, address: '가상시 예시구 2-2' });
  assert.equal(r.cached, false);
  assert.equal(t.calls(), 2);
});

test('concurrent requests share one model call', async () => {
  const t = setup();
  await Promise.all([t.cache.get(1, listing), t.cache.get(1, listing), t.cache.get(1, listing)]);
  assert.equal(t.calls(), 1);
});

test('failure degrades gracefully', async () => {
  const t = setup({ analyze: async () => { throw new Error('upstream 500'); } });
  assert.deepEqual(await t.cache.get(1, listing), { status: 'unavailable', reason: 'AI_ANALYSIS_UNAVAILABLE' });
});

test('failure after expiry serves stale result', async () => {
  let fail = false;
  const t = setup({ analyze: async () => { if (fail) throw new Error('timeout'); return { summary: 'v1' }; } });
  await t.cache.get(1, listing);
  t.advance(30); fail = true;
  const r = await t.cache.get(1, listing);
  assert.equal(r.status, 'stale');
  assert.equal(r.result.summary, 'v1');
});

test('disabled AI never calls the model', async () => {
  const t = setup({ enabled: false });
  assert.equal((await t.cache.get(1, listing)).status, 'unavailable');
  assert.equal(t.calls(), 0);
});
