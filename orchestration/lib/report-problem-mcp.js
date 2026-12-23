#!/usr/bin/env node
// orchestration/lib/report-problem-mcp.js
// Hand-written stdio MCP server with one tool, report_problem (Phase 3, D-05, D-07, D-08).
// One JSON-RPC message per line on stdin, one reply per line on stdout, no SDK.
// Nothing but replies is ever written to stdout. Ends when stdin ends.
'use strict';

const fs = require('fs');
const path = require('path');
const readline = require('readline');
const { execFileSync } = require('child_process');

const KINDS = ['missing file', 'bad credential', 'silent tool failure'];
const MAX_DETAIL = 500; // Unicode scalars
const MAX_TRIED = 200; // Unicode scalars
const MAX_PATH = 1024; // Unicode scalars

const TOOL = {
  name: 'report_problem',
  description:
    'Report a problem you cannot fix yourself, in one call. Kinds: ' +
    '"missing file" (a file the task needs is not there); ' +
    '"bad credential" (a key, token or login is absent or refused); ' +
    '"silent tool failure" (a tool said it worked, or said nothing, but did not do the job). ' +
    'The call only records the problem and nobody answers it, so carry on with what your task allows.',
  inputSchema: {
    type: 'object',
    properties: {
      kind: { type: 'string', enum: KINDS },
      detail: { type: 'string', maxLength: MAX_DETAIL },
      path: { type: 'string' },
      tried: { type: 'string', description: 'What you already tried, in one short sentence.' },
    },
    required: ['kind', 'detail'],
  },
};

function send(obj) {
  process.stdout.write(JSON.stringify(obj) + '\n');
}

function toolResult(id, text, isError) {
  const result = { content: [{ type: 'text', text }] };
  if (isError) result.isError = true;
  send({ jsonrpc: '2.0', id, result });
}

// Append one line to <project root>/.claude/failure-log.jsonl (D-09; Phase 7's writers adopt this
// shape). The root is the parent of --git-common-dir, so a linked worktree finds the main
// checkout. Any failure is swallowed: the report was received. Never creates .claude.
function record(args) {
  try {
    const cwd = process.cwd();
    const commonDir = execFileSync('git', ['rev-parse', '--path-format=absolute', '--git-common-dir'],
      { cwd, encoding: 'utf8', timeout: 5000, stdio: ['ignore', 'pipe', 'ignore'] }).trim();
    const entry = {
      kind: args.kind,
      detail: Array.from(args.detail).slice(0, MAX_DETAIL).join(''),
      path: typeof args.path === 'string' && args.path !== ''
        ? Array.from(args.path).slice(0, MAX_PATH).join('') : null,
      worker: path.basename(cwd),
      time: new Date().toISOString(),
      source: 'report',
    };
    // Optional seventh key (Phase 7, D-13): only a non-blank string, flattened, cut to 200 scalars.
    const tried = typeof args.tried === 'string'
      ? Array.from(args.tried.replace(/\s+/g, ' ').trim()).slice(0, MAX_TRIED).join('') : '';
    if (tried !== '') entry.tried = tried;
    const line = JSON.stringify(entry);
    fs.appendFileSync(path.join(path.dirname(commonDir), '.claude', 'failure-log.jsonl'), line + '\n');
  } catch { /* the answer is still received */ }
}

function handleCall(id, params) {
  if (!params || params.name !== TOOL.name) {
    return send({ jsonrpc: '2.0', id, error: { code: -32602, message: 'Unknown tool' } });
  }
  const args = params.arguments;
  const ok = args && typeof args === 'object' && KINDS.includes(args.kind) &&
    typeof args.detail === 'string' && args.detail.trim() !== '';
  if (!ok) {
    return toolResult(id, 'Not recorded: kind must be one of the three kinds and detail must not be blank.', true);
  }
  record(args);
  toolResult(id, 'received', false);
}

function handle(line) {
  let msg;
  try { msg = JSON.parse(line); } catch { return; }
  if (!msg || typeof msg !== 'object') return;
  const { id, method } = msg;
  if (id === undefined || id === null) return; // notifications get no reply
  if (method === 'initialize') {
    const version = (msg.params && msg.params.protocolVersion) || '2024-11-05';
    send({ jsonrpc: '2.0', id, result: {
      protocolVersion: version,
      capabilities: { tools: {} },
      serverInfo: { name: 'helm-report', version: '1' },
    } });
  } else if (method === 'ping') {
    send({ jsonrpc: '2.0', id, result: {} });
  } else if (method === 'tools/list') {
    send({ jsonrpc: '2.0', id, result: { tools: [TOOL] } });
  } else if (method === 'tools/call') {
    handleCall(id, msg.params);
  } else {
    send({ jsonrpc: '2.0', id, error: { code: -32601, message: 'Method not found' } });
  }
}

readline.createInterface({ input: process.stdin }).on('line', handle);
