#!/usr/bin/env node
// Checks every Cadence touch point Helm depends on (scripts/cadence-touchpoints.txt) against an installed Cadence.
// Usage: node scripts/cadence-compat-check.mjs [cadence-root]   (else $CADENCE_ROOT, else installed_plugins.json)
// Exit 0 all present, 1 any MISS line, 2 bad root, unreadable manifest or unknown kind.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const die = (message) => { console.error(message); process.exit(2); };
const read = (file) => { try { return fs.readFileSync(file, 'utf8'); } catch { return null; } };

let root = process.argv[2] || process.env.CADENCE_ROOT;
if (!root) {
  const home = process.env.HOME ?? os.homedir();
  try {
    const installPath = JSON.parse(read(path.join(home, '.claude/plugins/installed_plugins.json'))).plugins['cadence@cadence'][0].installPath;
    if (typeof installPath === 'string') root = installPath;
  } catch { /* no root */ }
}
if (!root) die('No Cadence root: pass it as an argument, set CADENCE_ROOT, or install cadence@cadence.');
const file = (rel) => path.join(root, rel);
let version;
try { version = JSON.parse(read(file('.claude-plugin/plugin.json'))).version; } catch { /* checked next */ }
if (typeof version !== 'string') die(`Not a Cadence install: no readable version in ${file('.claude-plugin/plugin.json')}`);

const manifest = process.env.CADENCE_TOUCHPOINTS ?? path.join(path.dirname(fileURLToPath(import.meta.url)), 'cadence-touchpoints.txt');
const text = read(manifest);
if (text === null) die(`Cannot read the touch point list: ${manifest}`);

let contracts, contractsError;
try { contracts = (await import(pathToFileURL(file('cadence-core/bin/lib/arg-contract.mjs')).href)).CONTRACTS; }
catch (error) { contractsError = String(error.message).split('\n')[0]; }
const schema = read(file('cadence-core/config.schema.json')) ?? '';

// each check returns null when the touch point is there, else the reason it is not
const exists = (rel) => (fs.existsSync(file(rel)) ? null : `no ${rel}`);
const checks = {
  major: (rest) => (version.split('.')[0] === rest ? null : `plugin.json version is ${version}`),
  skill: (rest) => exists(`skills/${rest}/SKILL.md`),
  agent: (rest) => exists(`agents/${rest}.md`),
  bin: (rest) => exists(`cadence-core/bin/${rest}`),
  config: (rest) => (schema.includes(`"${rest}":`) ? null : 'key not in config.schema.json'),
  text: (rest) => {
    const [, rel, needle] = rest.match(/^(\S+)\s+(.+)$/) ?? [];
    const body = needle && read(file(rel));
    return body === null || body === undefined ? `cannot read ${rel}` : body.includes(needle) ? null : `${rel} no longer has: ${needle}`;
  },
  call: (rest) => {
    const [script, ...words] = rest.split(/\s+/);
    if (!contracts) return `cannot load arg-contract.mjs: ${contractsError}`;
    const rows = contracts[script];
    if (!rows) return `no contract for ${script}`;
    const sub = words.filter((w) => !w.startsWith('--')).join(' ');
    const row = rows[sub];
    if (!row) return `${script} has no subcommand "${sub}"`;
    const missing = words.filter((w) => w.startsWith('--') && !(w in row) && !(w in (rows['*'] ?? {})));
    return missing.length ? `flag not accepted: ${missing.join(' ')}` : null;
  },
};

const points = [];
for (const raw of text.split('\n')) {
  const line = raw.replace(/\s+@\s(.*)$/, '').trim();
  if (!line || line.startsWith('#')) continue;
  const kind = line.split(/\s+/)[0];
  if (!checks[kind]) die(`Unknown touch point kind "${kind}" in ${manifest}: ${line}`);
  points.push({ kind, rest: line.slice(kind.length).trim(), ref: (raw.match(/\s+@\s(.*)$/) ?? [])[1] ?? 'no ref' });
}

console.log(`Cadence ${version} at ${root}`);
let missing = 0;
for (const { kind, rest, ref } of points) {
  const reason = checks[kind](rest);
  if (reason) { missing += 1; console.log(`MISS ${kind} ${rest}: ${reason}  (${ref})`); }
}
console.log(`${points.length} touch points, ${missing} missing`);
process.exit(missing ? 1 : 0);
