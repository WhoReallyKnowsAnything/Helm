#!/usr/bin/env node
// bench/compare.js <base.json> <change.json>
// Prints per-task and whole-run score and cost for two results files, and the change-minus-base
// delta (D-20). It sets no threshold and names no winner; exit 0 for any comparable pair,
// exit 2 when an input fails the shape check, the two are not a base and change pair, or the
// usage is wrong.
'use strict';

const fs = require('fs');
const { check } = require('./lib/results');

function load(file) {
  let doc;
  try {
    doc = JSON.parse(fs.readFileSync(file, 'utf8'));
  } catch (e) {
    return { file, problems: [`unreadable or not JSON (${e.code || e.name})`] };
  }
  return { file, doc, problems: check(doc) };
}

// D-16: a task's score over several reps is summed passed over summed total.
function groupByTask(doc) {
  const byTask = new Map();
  for (const t of doc.tasks) {
    const g = byTask.get(t.task) || { passed: 0, total: 0, costUsd: 0 };
    g.passed += t.passed;
    g.total += t.total;
    g.costUsd += t.costUsd;
    byTask.set(t.task, g);
  }
  return byTask;
}

const pct = (g) => (g.passed / g.total) * 100;
const score = (g) => `${g.passed}/${g.total} ${pct(g).toFixed(1)}%`;
const money = (n) => `$${n.toFixed(4)}`;
// Sign comes from the rounded figure so a float residue never prints "-0.0".
function signed(n, digits, wrap) {
  const s = Math.abs(n).toFixed(digits);
  return `${n < 0 && Number(s) !== 0 ? '-' : '+'}${wrap(s)}`;
}

function row(name, b, c) {
  return [
    name, score(b), score(c),
    signed(pct(c) - pct(b), 1, (s) => `${s} pp`),
    money(b.costUsd), money(c.costUsd),
    signed(c.costUsd - b.costUsd, 4, (s) => `$${s}`),
  ];
}

function table(rows) {
  const widths = rows[0].map((_, i) => Math.max(...rows.map((r) => r[i].length)));
  return rows.map((r) => r.map((cell, i) => cell.padEnd(widths[i])).join('  ').trimEnd()).join('\n');
}

// Same rule as bench/lib/pair.sh: ids holding the alias, so a side call to another model does not count; no such id: the full list.
function mainModels(doc) {
  const own = doc.models.filter((m) => m.includes(doc.modelAlias));
  return (own.length ? own : [...doc.models]).sort().join(', ');
}

// What makes two files no base and change pair of one bench: the table would mean nothing.
function mismatches(base, change) {
  const out = [];
  if (base.variant !== 'base') out.push('first file is not a base result');
  if (change.variant !== 'change') out.push('second file is not a change result');
  for (const k of ['modelAlias', 'baseSha', 'changeSha']) {
    if (base[k] !== change[k]) out.push(`different ${k} (base ${base[k].slice(0, 12)}, change ${change[k].slice(0, 12)})`);
  }
  const [bm, cm] = [base, change].map(mainModels);
  if (bm !== cm) out.push(`different main model (base ${bm || 'none'}, change ${cm || 'none'})`);
  return out;
}

// One line per cause. The pair is flagged, never rejected: warnings change neither the table nor the exit code.
function warnings(base, change) {
  const out = [];
  const differs = (k) => base[k] !== change[k];
  if (differs('rulesFingerprint')) {
    out.push(`rules fingerprint differs (base ${base.rulesFingerprint.slice(0, 12)}, change ${change.rulesFingerprint.slice(0, 12)}): a gap may come from the rules and not from the change (D-17)`);
  }
  if (differs('claudeVersion')) {
    out.push(`claude version differs (base ${base.claudeVersion}, change ${change.claudeVersion}): a gap may come from a CLI update and not from the change (D-17)`);
  }
  if (differs('reps')) out.push(`rep count differs (base ${base.reps}, change ${change.reps})`);

  const names = (d) => new Set(d.tasks.map((t) => t.task));
  const [bn, cn] = [names(base), names(change)];
  const onlyBase = [...bn].filter((n) => !cn.has(n));
  const onlyChange = [...cn].filter((n) => !bn.has(n));
  if (onlyBase.length || onlyChange.length) {
    const left = [...onlyBase.map((n) => `${n} (base only)`), ...onlyChange.map((n) => `${n} (change only)`)];
    const common = [...bn].filter((n) => cn.has(n));
    out.push(`task sets differ; left out of the comparison: ${left.join(', ')}; compared: ${common.join(', ') || 'none'} (the all row still covers every task in each file)`);
  }

  // Totals per run, so a different rep count alone does not count.
  const totals = (d, n) => [...new Set(d.tasks.filter((t) => t.task === n).map((t) => t.total))].sort((x, y) => x - y).join('/');
  const resized = [...bn].filter((n) => cn.has(n) && totals(base, n) !== totals(change, n))
    .map((n) => `${n} (base ${totals(base, n)}, change ${totals(change, n)})`);
  if (resized.length) out.push(`number of tests differs, so the score delta cannot be trusted: ${resized.join(', ')}`);

  const cells = (pred) => [['base', base], ['change', change]]
    .flatMap(([side, d]) => d.tasks.filter(pred).map((t) => `${side} ${t.task} rep ${t.rep}`));
  const timedOut = cells((t) => t.endedBy === 'timed-out');
  if (timedOut.length) out.push(`timed-out cells: ${timedOut.join(', ')}`);
  const uncomputable = cells((t) => !t.costComputable);
  if (uncomputable.length) out.push(`cost not computable, so its cost delta cannot be trusted: ${uncomputable.join(', ')}`);
  return out;
}

function main(argv) {
  if (argv.length !== 2) {
    console.error('usage: node bench/compare.js <base.json> <change.json>');
    return 2;
  }
  const [base, change] = argv.map(load);
  const problems = [base, change].flatMap((f) => f.problems.map((p) => `${f.file}: ${p}`));
  if (!problems.length) problems.push(...mismatches(base.doc, change.doc));
  if (problems.length) {
    console.error(problems.join('\n'));
    return 2;
  }

  const b = groupByTask(base.doc);
  const c = groupByTask(change.doc);
  const rows = [['task', 'base score', 'change score', 'score delta', 'base cost', 'change cost', 'cost delta']];
  for (const [name, bg] of b) if (c.has(name)) rows.push(row(name, bg, c.get(name)));
  rows.push(row('all', base.doc.aggregate, change.doc.aggregate));

  const sha = (d, k) => d[k].slice(0, 12);
  console.log(`bench compare: ${base.doc.modelAlias}, base ${sha(base.doc, 'baseSha')} vs change ${sha(change.doc, 'changeSha')}, reps ${base.doc.reps}`);
  console.log(table(rows));
  for (const w of warnings(base.doc, change.doc)) console.log(`warning: ${w}`);
  console.log('note: with one run per cell, a gap of a few tests or a few cents can be run-to-run noise; deltas are change minus base and no verdict is given.');
  return 0;
}

process.exitCode = main(process.argv.slice(2));
