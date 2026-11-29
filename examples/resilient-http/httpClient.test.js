'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { requestWithRetry, ipv4FirstLookup } = require('./httpClient');

const noSleep = { sleep: async () => {}, random: () => 0 };

function sequence(...steps) {
  let i = 0;
  const calls = () => i;
  const send = async () => {
    const step = steps[Math.min(i++, steps.length - 1)];
    if (step instanceof Error) throw step;
    return { status: step, data: { ok: step === 200 } };
  };
  return { send, calls };
}

test('retries transient 503 then succeeds', async () => {
  const s = sequence(503, 503, 200);
  const res = await requestWithRetry(s.send, noSleep);
  assert.equal(res.status, 200);
  assert.equal(res.attempts, 3);
});

test('does not retry permanent 4xx (quota protection)', async () => {
  const s = sequence(400, 200);
  await assert.rejects(requestWithRetry(s.send, noSleep), /non-retryable status 400/);
  assert.equal(s.calls(), 1);
});

test('retries network EAI_AGAIN and gives up after maxRetries', async () => {
  const err = Object.assign(new Error('getaddrinfo EAI_AGAIN'), { code: 'EAI_AGAIN' });
  const s = sequence(err);
  await assert.rejects(requestWithRetry(s.send, { ...noSleep, maxRetries: 2 }), /EAI_AGAIN/);
  assert.equal(s.calls(), 3);
});

test('unknown errors are not retried', async () => {
  const s = sequence(new TypeError('bug'));
  await assert.rejects(requestWithRetry(s.send, noSleep), TypeError);
  assert.equal(s.calls(), 1);
});

test('backoff schedule uses configured delays plus jitter', async () => {
  const waits = [];
  const s = sequence(500, 500, 500, 200);
  await requestWithRetry(s.send, { sleep: async (ms) => waits.push(ms), random: () => 0.5 });
  assert.deepEqual(waits, [400, 1000, 1900]);
});

test('ipv4FirstLookup resolves localhost to an IPv4 address', async () => {
  const address = await new Promise((resolve, reject) =>
    ipv4FirstLookup('localhost', {}, (err, addr) => (err ? reject(err) : resolve(addr))));
  assert.match(address, /^\d+\.\d+\.\d+\.\d+$/);
});
