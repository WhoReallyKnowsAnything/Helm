#!/usr/bin/env node
'use strict';
// failure-section.js: the text a worker's first message carries about earlier failures (Phase 7, D-17).
//
//   node failure-section.js --groups <file> --label <label> --root <root> --header <text> [--budget <n>] [--] [path...]
//
// Reads the groups file (failure-groups.json, written by failure-groups.js) and prints the header
// line and then one line per matching group, newest first:
//   - <cause> (<n> events). Tried: <t1>; <t2>
// A group matches when its labels hold the label exactly, or one of its paths equals a task path or
// lies under it. The text is cut after whole groups only, and counts at most --budget characters
// (Unicode scalars, header and newlines included). Nothing matching, nothing fitting, or any error
// prints zero bytes, exits 0 and writes nothing to stderr: the caller sends its task text unchanged.

const fs = require('fs');
const path = require('path');

const DEFAULT_BUDGET = 1500;
const MAX_TEXT = 200;
const VALUE_FLAGS = ['--groups', '--label', '--root', '--header', '--budget'];

const isObj = (x) => !!x && typeof x === 'object' && !Array.isArray(x);
const strings = (x) => (Array.isArray(x) ? x.filter((s) => typeof s === 'string') : []);
// Untrusted text to one line: control bytes become spaces, runs collapse.
const flatten = (s) => s.replace(/[\u0000-\u001f\u007f]+/g, ' ').replace(/\s+/g, ' ').trim().slice(0, MAX_TEXT);
const scalars = (s) => [...s].length;

// Project-relative form of a path: absolute under root made relative, leading ./ and trailing / removed.
// '' for a path that names nothing (empty, '.').
function normalise(p, root) {
  let s = p.trim();
  if (root && path.isAbsolute(s)) {
    const rel = path.relative(root, s);
    if (rel && !rel.startsWith('..') && !path.isAbsolute(rel)) s = rel;
  }
  s = s.replace(/^(\.\/)+/, '').replace(/\/+$/, '');
  return s === '.' ? '' : s;
}

const pathMatches = (groupPath, taskPath) => groupPath === taskPath || groupPath.startsWith(`${taskPath}/`);
const idNumber = (g) => Number((/^g(\d+)$/.exec(String(g.id)) || [0, Infinity])[1]);

function groupLine(g) {
  const n = Number.isInteger(g.events) && g.events >= 0 ? g.events : 0;
  const tried = strings(g.tried).map(flatten).filter(Boolean);
  return `- ${flatten(g.cause)} (${n} ${n === 1 ? 'event' : 'events'}).${tried.length ? ` Tried: ${tried.join('; ')}` : ''}`;
}

function build(o) {
  const parsed = JSON.parse(fs.readFileSync(o.groups, 'utf8'));
  if (!isObj(parsed) || !Array.isArray(parsed.groups)) return '';
  const taskPaths = o.paths.map((p) => normalise(p, o.root)).filter(Boolean);
  const matching = parsed.groups.filter((g) => isObj(g) && typeof g.cause === 'string' && flatten(g.cause)
    && (strings(g.labels).includes(o.label)
      || strings(g.paths).map((p) => normalise(p, o.root)).filter(Boolean).some((gp) => taskPaths.some((tp) => pathMatches(gp, tp)))));
  matching.sort((a, b) => String(b.updated).localeCompare(String(a.updated)) || idNumber(a) - idNumber(b));

  let out = `${o.header}\n`;
  let used = scalars(out);
  let shown = 0;
  for (const g of matching) {
    const line = `${groupLine(g)}\n`;
    if (used + scalars(line) > o.budget) break;
    out += line;
    used += scalars(line);
    shown += 1;
  }
  return shown ? out : '';
}

function parseArgs(argv) {
  const o = { groups: '', label: '', root: '', header: '', budget: DEFAULT_BUDGET, paths: [] };
  for (let i = 0; i < argv.length; i += 1) {
    if (argv[i] === '--') { o.paths = argv.slice(i + 1); break; }
    if (!VALUE_FLAGS.includes(argv[i]) || i + 1 >= argv.length) throw new Error('bad flag');
    o[argv[i].slice(2)] = argv[i + 1];
    i += 1;
  }
  o.budget = Number(o.budget);
  if (!o.groups || !o.label || !o.header || !Number.isFinite(o.budget)) throw new Error('missing flag');
  return o;
}

function main(argv) {
  try {
    const text = build(parseArgs(argv));
    if (text) process.stdout.write(text);
  } catch { /* every failure prints nothing */ }
  return 0;
}

if (require.main === module) process.exitCode = main(process.argv.slice(2));

module.exports = { main };
