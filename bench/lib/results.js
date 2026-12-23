#!/usr/bin/env node
// bench/lib/results.js
// Checks a bench results file against the shape bench/run.sh writes (schema 1).
//   node bench/lib/results.js check <file>...
// Prints "ok <file>" per good file and "<file>: <problem>" per problem; exit 1 on any problem.
// check(obj) returns the list of problems; compare.js calls it too.
'use strict';

const fs = require('fs');

const HEX40 = /^[0-9a-f]{40}$/;
const HEX64 = /^[0-9a-f]{64}$/;
const isStr = (v) => typeof v === 'string' && v !== '';
const isNum = (v) => typeof v === 'number' && Number.isFinite(v);
const isInt = (v) => Number.isInteger(v);
const isNonNeg = (v) => isNum(v) && v >= 0;
const isFingerprint = (v) => typeof v === 'string' && (HEX64.test(v) || v === 'none' || v === 'mixed');
// D-10: derived numbers only, so no absolute path or machine string in any value.
const PATH_MARKERS = ['/Users/', '/home/', '/private/', '/tmp/', '/var/'];

function pathProblems(value, where, out) {
  if (typeof value === 'string') {
    if (value.startsWith('/') || PATH_MARKERS.some((m) => value.includes(m))) {
      out.push(`${where}: absolute path or user string in value`);
    }
  } else if (Array.isArray(value)) {
    value.forEach((v, i) => pathProblems(v, `${where}[${i}]`, out));
  } else if (value && typeof value === 'object') {
    for (const [k, v] of Object.entries(value)) pathProblems(v, `${where}.${k}`, out);
  }
}

function check(doc) {
  const p = [];
  const bad = (msg) => p.push(msg);
  if (!doc || typeof doc !== 'object' || Array.isArray(doc)) return ['not a JSON object'];

  if (doc.schema !== 1) bad('schema must equal 1');
  if (!['base', 'change'].includes(doc.variant)) bad('variant must be base or change');
  if (!['opus', 'sonnet', 'ergo'].includes(doc.modelAlias)) bad('modelAlias must be opus, sonnet or ergo');
  if (!isInt(doc.reps) || doc.reps < 1) bad('reps must be an integer of at least 1');
  if (!HEX40.test(doc.baseSha)) bad('baseSha must be 40 lowercase hex');
  if (!HEX40.test(doc.changeSha)) bad('changeSha must be 40 lowercase hex');
  if (!HEX64.test(doc.basePromptHash)) bad('basePromptHash must be 64 lowercase hex');
  if (!HEX64.test(doc.changePromptHash)) bad('changePromptHash must be 64 lowercase hex');
  if (!isStr(doc.claudeVersion)) bad('claudeVersion must be a non-empty string');
  if (!isFingerprint(doc.rulesFingerprint)) bad('rulesFingerprint must be 64 lowercase hex, none or mixed');
  if (!Array.isArray(doc.models) || !doc.models.every(isStr)) bad('models must be an array of non-empty strings');

  if (!Array.isArray(doc.tasks) || doc.tasks.length === 0) {
    bad('tasks must be a non-empty array');
  } else {
    doc.tasks.forEach((t, i) => {
      const w = `tasks[${i}]`;
      if (!t || typeof t !== 'object') return bad(`${w} must be an object`);
      if (!isStr(t.task)) bad(`${w}.task must be a non-empty string`);
      if (!isInt(t.rep) || t.rep < 1) bad(`${w}.rep must be an integer of at least 1`);
      if (!isInt(t.total) || t.total < 1) bad(`${w}.total must be an integer of at least 1`);
      if (!isInt(t.passed) || t.passed < 0) bad(`${w}.passed must be a non-negative integer`);
      else if (isInt(t.total) && t.passed > t.total) bad(`${w}.passed is above total`);
      if (!isNonNeg(t.costUsd)) bad(`${w}.costUsd must be a number of at least 0`);
      if (typeof t.costComputable !== 'boolean') bad(`${w}.costComputable must be a boolean`);
      for (const f of ['tokens', 'turns', 'wallSecs']) if (!isNonNeg(t[f])) bad(`${w}.${f} must be a non-negative number`);
      if (!['done', 'idle', 'timed-out'].includes(t.endedBy)) bad(`${w}.endedBy must be done, idle or timed-out`);
      if (!Array.isArray(t.models)) bad(`${w}.models must be an array`);
      if (typeof t.claudeVersion !== 'string') bad(`${w}.claudeVersion must be a string`);
      if (!isFingerprint(t.rulesFingerprint)) bad(`${w}.rulesFingerprint must be 64 lowercase hex, none or mixed`);
    });

    // A pass runs every task once per rep and writes all cells or nothing.
    const reps = new Map();
    for (const t of doc.tasks) {
      if (!t || !isStr(t.task) || !isInt(t.rep)) continue;
      const seen = reps.get(t.task) || new Set();
      if (seen.has(t.rep)) bad(`duplicate cell: ${t.task} rep ${t.rep}`);
      if (isInt(doc.reps) && t.rep > doc.reps) bad(`${t.task} rep ${t.rep}: rep is above reps`);
      reps.set(t.task, seen.add(t.rep));
    }
    for (const [task, seen] of reps) {
      if (seen.size < doc.reps) bad(`${task}: ${seen.size} cells for ${doc.reps} reps`);
    }

    const a = doc.aggregate;
    if (!a || typeof a !== 'object') {
      bad('aggregate is missing');
    } else {
      const sum = (f) => doc.tasks.reduce((s, t) => s + (isNum(t && t[f]) ? t[f] : 0), 0);
      for (const f of ['passed', 'total', 'tokens', 'turns', 'wallSecs']) {
        if (!isNum(a[f])) bad(`aggregate.${f} must be a number`);
        else if (a[f] !== sum(f)) bad(`aggregate.${f} is not the sum of the tasks`);
      }
      if (!isNum(a.costUsd)) bad('aggregate.costUsd must be a number');
      else if (Math.abs(a.costUsd - sum('costUsd')) > 1e-9) bad('aggregate.costUsd is not the sum of the tasks');
    }
  }

  pathProblems(doc, '$', p);
  return p;
}

function checkFile(file) {
  let doc;
  try {
    doc = JSON.parse(fs.readFileSync(file, 'utf8'));
  } catch (e) {
    return [`unreadable or not JSON (${e.code || e.name})`];
  }
  return check(doc);
}

if (require.main === module) {
  const [cmd, ...files] = process.argv.slice(2);
  if (cmd !== 'check' || files.length === 0) {
    console.error('usage: node bench/lib/results.js check <file>...');
    process.exit(2);
  }
  let bad = 0;
  for (const f of files) {
    const problems = checkFile(f);
    if (problems.length === 0) console.log(`ok ${f}`);
    for (const m of problems) {
      console.log(`${f}: ${m}`);
      bad++;
    }
  }
  process.exit(bad ? 1 : 0);
}

module.exports = { check, checkFile };
