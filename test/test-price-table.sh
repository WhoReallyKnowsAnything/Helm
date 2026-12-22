#!/bin/bash
# test/test-price-table.sh
# Shape of orchestration/price-table.json plus one real priced anchor.
# Plain bash + node, no framework.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
TABLE="$REPO_ROOT/orchestration/price-table.json"

if [ ! -f "$TABLE" ]; then
    echo "FAIL: $TABLE missing"
    exit 1
fi

node - "$TABLE" <<'EOF'
const fs = require('fs');
const assert = require('assert');
const t = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const RATES = ['input', 'output', 'cacheRead', 'cacheWrite5m', 'cacheWrite1h'];
const BASES = ['anchored', 'published', 'gateway', 'assumption'];
const ok = (r) => typeof r === 'number' && Number.isFinite(r) && r > 0;

assert.ok(t.models && typeof t.models === 'object', 'models object');
for (const [id, m] of Object.entries(t.models)) {
  for (const k of RATES) assert.ok(ok(m[k]), `${id}.${k} positive number`);
  assert.ok(BASES.includes(m.basis), `${id}.basis one of ${BASES}`);
  assert.strictEqual(typeof m.useResultCost, 'boolean', `${id}.useResultCost boolean`);
  if (m.basis === 'published') assert.ok(String(t.source).includes('https'), `${id} published needs https source`);
  if (m.longPrompt) {
    assert.ok(ok(m.longPrompt.overTokens), `${id}.longPrompt.overTokens`);
    for (const k of RATES) assert.ok(ok(m.longPrompt[k]), `${id}.longPrompt.${k}`);
  }
}

const ergo = t.models['global.amazon.ergo-1.0'];
assert.ok(ergo, 'Ergo entry exists');
assert.strictEqual(ergo.useResultCost, false, 'Ergo useResultCost false');

// Anchor: a real result priced to the cent from this token mix.
const s = t.models['claude-sonnet-5-5'];
assert.strictEqual(s.basis, 'anchored');
const usd = (29440 * s.input + 8439 * s.output + 1645969 * s.cacheRead
  + 234442 * s.cacheWrite5m + 85633 * s.cacheWrite1h) / 1e6;
assert.ok(Math.abs(usd - 1.2365039) < 1e-6, `anchor ${usd}`);
EOF
rc=$?
if [ "$rc" -ne 0 ]; then
    echo "FAIL: price table checks"
    exit 1
fi
echo "PASS: price table shape and Sonnet 5.5 anchor"
