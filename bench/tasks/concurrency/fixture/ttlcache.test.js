'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { TTLCache } = require('./ttlcache');

test('hit', async () => {
  const c = new TTLCache(10);
  const calls = [];
  await c.getOrCompute('k', async (k) => { calls.push(k); return 1; });
  await c.getOrCompute('k', async (k) => { calls.push(k); return 1; });
  assert.deepEqual(calls, ['k']);
});
