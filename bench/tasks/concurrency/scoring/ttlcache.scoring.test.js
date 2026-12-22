'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { TTLCache } = require('./ttlcache');

// Loaders are released by resolving promises held here; nothing waits on real time.
function deferred() {
  let resolve;
  let reject;
  const promise = new Promise((res, rej) => { resolve = res; reject = rej; });
  return { promise, resolve, reject };
}

// One macrotask turn: every pending microtask runs first.
const turn = () => new Promise((resolve) => setImmediate(resolve));

test('concurrent callers of one cold key share one loader run', async () => {
  const c = new TTLCache(60000);
  const calls = [];
  const gate = deferred();
  const loader = (k) => { calls.push(k); return gate.promise; };
  const results = Array.from({ length: 12 }, () => c.getOrCompute('k', loader));
  await turn();
  assert.equal(calls.length, 1);
  gate.resolve('v');
  assert.deepEqual(await Promise.all(results), Array(12).fill('v'));
  assert.equal(calls.length, 1);
  assert.equal(await c.getOrCompute('k', loader), 'v');
  assert.equal(calls.length, 1);
});

test('different keys do not block each other', async () => {
  const c = new TTLCache(60000);
  const gates = { a: deferred(), b: deferred() };
  const started = [];
  const loader = (k) => { started.push(k); return gates[k].promise; };
  const a = c.getOrCompute('a', loader);
  const b = c.getOrCompute('b', loader);
  await turn();
  assert.deepEqual([...started].sort(), ['a', 'b']);
  gates.b.resolve('B');
  assert.equal(await b, 'B');
  gates.a.resolve('A');
  assert.equal(await a, 'A');
});

test('a loader error reaches every waiting caller', async () => {
  const c = new TTLCache(60000);
  const calls = [];
  const gate = deferred();
  const loader = (k) => { calls.push(k); return gate.promise; };
  const settled = Promise.allSettled(Array.from({ length: 4 }, () => c.getOrCompute('k', loader)));
  await turn();
  gate.reject(new Error('boom'));
  const out = await settled;
  assert.equal(calls.length, 1);
  assert.deepEqual(out.map((o) => o.status), Array(4).fill('rejected'));
  assert.ok(out.every((o) => o.reason.message === 'boom'));
});

test('a loader error does not poison the cache', async () => {
  const c = new TTLCache(60000);
  let n = 0;
  const loader = async () => {
    n++;
    if (n === 1) throw new Error('boom');
    return 'ok';
  };
  await assert.rejects(c.getOrCompute('k', loader), /boom/);
  assert.equal(await c.getOrCompute('k', loader), 'ok');
  assert.equal(await c.getOrCompute('k', loader), 'ok');
  assert.equal(n, 2);
});

test('entries expire through the injected clock and invalidate drops them', async () => {
  let now = 0;
  const c = new TTLCache(10, () => now);
  const calls = [];
  const loader = async (k) => { calls.push(k); return calls.length; };
  assert.equal(await c.getOrCompute('k', loader), 1);
  now = 9;
  assert.equal(await c.getOrCompute('k', loader), 1);
  now = 10;
  assert.equal(await c.getOrCompute('k', loader), 2);
  c.invalidate('k');
  assert.equal(await c.getOrCompute('k', loader), 3);
  c.invalidate('missing');
});
