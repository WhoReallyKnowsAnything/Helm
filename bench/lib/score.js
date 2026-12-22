#!/usr/bin/env node
// bench/lib/score.js <worktree> <task-dir>
// Scores a worker's final worktree: copies <task-dir>/scoring/*.test.js into the
// worktree root (only now, never earlier) and runs them with node:test. Prints
// one JSON line {"passed":P,"total":T} and exits 0 whatever the score; a missing
// argument or folder exits 2.
//
// Scoring files may use ONLY top-level test() calls (no describe, no subtests):
// `total` is the count of lines starting `test(` in the scoring files, so a file
// that fails to load or hangs leaves its tests counted as failed. `passed` counts
// top-level (nesting 0) test:pass events from the programmatic run() stream;
// reporter text is never parsed (it changes between Node versions).
//
// The whole run lives in one detached child, so it leads its own process group.
// Once the run ends, or the limit passes, the parent SIGKILLs that group, which
// takes down hung workers' code and any grandchild a scoring test spawned.
// shortcut: a scoring test that detaches its own child into a new session or
// group escapes the kill; scoring tests here never do, so upgrade by scanning
// them for `detached`.
//
// Limit: BENCH_SCORE_TIMEOUT_MS (default 60000) for the whole run.
'use strict';

const fs = require('node:fs');
const path = require('node:path');
const { spawn } = require('node:child_process');

const LIMIT_MS = Number(process.env.BENCH_SCORE_TIMEOUT_MS) || 60000;
const TEST_TIMEOUT_MS = 10000;
const KILL_GRACE_MS = 1500;

if (process.argv[1] !== __filename) {
  yieldBetweenTests(); // preloaded into a scoring file's own process
} else if (process.argv[2] === '--child') {
  childMain(process.argv[3], process.argv.slice(4));
} else {
  parentMain();
}

// Preload for each scoring file's process: a test body starts only after a macrotask
// turn. Without it a synchronous hang in test N+1 starts inside the microtasks that
// follow test N, before test N's pass event is flushed, and the pass is lost.
// Scoring tests take no callback argument (the wrapper would hide it).
function yieldBetweenTests() {
  const Module = require('node:module');
  const load = Module._load;
  let wrapped;
  Module._load = function (request, ...rest) {
    const exp = load.call(this, request, ...rest);
    if (request !== 'node:test') return exp;
    wrapped = wrapped || Object.assign(function test(...args) {
      const i = args.findIndex((a) => typeof a === 'function');
      if (i >= 0) {
        const fn = args[i];
        args[i] = async (...a) => { await new Promise(setImmediate); return fn(...a); };
      }
      return exp.apply(this, args);
    }, exp);
    return wrapped;
  };
}

// Child: run the files, write one "P" line per passing top-level test.
async function childMain(worktree, files) {
  const { run } = require('node:test');
  process.chdir(worktree);
  // each scoring file's process inherits this and preloads this file
  process.env.NODE_OPTIONS = `${process.env.NODE_OPTIONS || ''} --require ${JSON.stringify(__filename)}`;
  const stream = run({
    files: files.map((f) => path.join(worktree, f)),
    timeout: TEST_TIMEOUT_MS,
    signal: AbortSignal.timeout(LIMIT_MS),
  });
  try {
    for await (const ev of stream) {
      if (ev.type === 'test:pass' && ev.data.nesting === 0 && ev.data.details?.type !== 'suite') {
        process.stdout.write('P\n');
      }
    }
  } catch {
    // an aborted run ends here; whatever passed was already reported
  }
  process.exit(0);
}

function parentMain() {
  const [worktree, taskDir] = process.argv.slice(2);
  const scoringDir = taskDir && path.join(taskDir, 'scoring');
  if (!worktree || !taskDir || !fs.statSync(worktree, { throwIfNoEntry: false })?.isDirectory() ||
      !fs.statSync(scoringDir, { throwIfNoEntry: false })?.isDirectory()) {
    console.error('usage: score.js <worktree> <task-dir>  (both folders must exist, task-dir needs scoring/)');
    process.exit(2);
  }

  const names = fs.readdirSync(scoringDir).filter((f) => f.endsWith('.test.js')).sort();
  let total = 0;
  for (const n of names) {
    const src = fs.readFileSync(path.join(scoringDir, n), 'utf8');
    total += (src.match(/^test\(/gm) || []).length;
    fs.copyFileSync(path.join(scoringDir, n), path.join(path.resolve(worktree), n));
  }

  let passed = 0;
  let done = false;
  const child = spawn(process.execPath, [__filename, '--child', path.resolve(worktree), ...names], {
    cwd: worktree,
    detached: true,
    stdio: ['ignore', 'pipe', 'ignore'],
  });
  const killGroup = () => {
    try { process.kill(-child.pid, 'SIGKILL'); } catch { /* group already gone */ }
  };
  const finish = () => {
    if (done) return;
    done = true;
    killGroup();
    console.log(JSON.stringify({ passed: Math.min(passed, total), total }));
    process.exit(0);
  };

  child.stdout.on('data', (b) => { passed += (b.toString().match(/P/g) || []).length; });
  // The run ended: kill stragglers (they may hold the pipe open), then wait for the
  // pipe to drain so every reported pass is counted before the line prints.
  child.on('exit', () => { killGroup(); setTimeout(finish, KILL_GRACE_MS).unref(); });
  child.stdout.on('close', finish);
  child.on('error', finish);
  // Backstop: the child's own AbortSignal normally ends the run at LIMIT_MS.
  setTimeout(() => { killGroup(); setTimeout(finish, KILL_GRACE_MS).unref(); }, LIMIT_MS + KILL_GRACE_MS);
}
