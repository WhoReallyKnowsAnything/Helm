'use strict';
// out-log-events.js: the node-side reader of a session's out log (D-04). The only
// place on the script side that reads Claude Code's raw stream lines; spend,
// cap and card logic take its events, never lines.
//
// parseLine(line, {text})       -> with text: true, {kind: 'text', role, text} for the
//                                  conversation text of a user, assistant or result line,
//                                  else null. Without it:
//                                  {kind, obj} for init, message_start, message_delta,
//                                  result or helm_cost (a Helm-written cost line, D-15:
//                                  a model id and token usage, no dollar figure), else
//                                  null. Never throws.
// readEvents(path, offset, ino, {text}) -> {events, offset, ino, reset}, or {error, events: []}
//                                  when the file cannot be opened (missing is not empty).

const fs = require('fs');

const CHUNK = 1 << 20;
const NEWLINE = 0x0a;

// Cheap substring test first: a 50 MB log is mostly lines no spend rule reads.
function kindOf(line) {
  if (line.includes('"type":"result"')) return 'result';
  if (line.includes('"message_delta"')) return 'message_delta';
  if (line.includes('"message_start"')) return 'message_start';
  if (line.includes('"subtype":"init"')) return 'init';
  if (line.includes('"type":"helm_cost"')) return 'helm_cost';
  return null;
}

// The substring can also sit inside a prompt or tool output, so the parsed type decides.
function isKind(kind, obj) {
  if (!obj || typeof obj !== 'object') return false;
  if (kind === 'result') return obj.type === 'result';
  if (kind === 'init') return obj.type === 'system' && obj.subtype === 'init';
  if (kind === 'helm_cost') {
    return obj.type === 'helm_cost' && obj.source === 'failure-grouping' && typeof obj.model === 'string' && obj.model !== '' &&
      !!obj.usage && typeof obj.usage === 'object' && !Array.isArray(obj.usage);
  }
  return obj.type === 'stream_event' && !!obj.event && obj.event.type === kind;
}

// Only what was said (D-15): tool_result, tool_use and thinking blocks are never `text` blocks.
function parseText(line) {
  if (!/"type":"(user|assistant|result)"/.test(line)) return null;
  let obj;
  try { obj = JSON.parse(line); } catch { return null; }
  // a sub-agent's lines and injected messages (skill bodies, hook output) are not the session's conversation
  if (!obj || obj.parent_tool_use_id || obj.isSynthetic === true) return null;
  const role = obj.type;
  let said = null;
  if (role === 'result') said = obj.result;
  else if (role === 'user' || role === 'assistant') {
    const content = obj.message && obj.message.content;
    said = Array.isArray(content)
      ? content.filter((b) => b && b.type === 'text' && typeof b.text === 'string').map((b) => b.text).join('\n')
      : content;
  }
  if (typeof said !== 'string' || !said) return null;
  // a background task's notice arrives unflagged; same test as ConversationParser.swift
  if (role === 'user' && said.startsWith('<task-notification>') && said.endsWith('</task-notification>')) return null;
  return { kind: 'text', role, text: said };
}

function parseLine(line, { text = false } = {}) {
  if (text) return parseText(line);
  const kind = kindOf(line);
  if (!kind) return null;
  let obj;
  try { obj = JSON.parse(line); } catch { return null; }
  return isKind(kind, obj) ? { kind, obj } : null;
}

// Complete lines after `offset`, parsed. A trailing partial line stays unread: the
// returned offset is where it starts, so the next call completes it. `reset` is set
// when the file is shorter than `offset` or is a different file (inode changed, when
// `ino` is given); the read then starts at 0.
function readEvents(path, offset = 0, ino = 0, options = {}) {
  let fd;
  try {
    fd = fs.openSync(path, 'r');
  } catch (e) {
    return { error: e.code || 'EIO', events: [], offset };
  }
  try {
    const st = fs.fstatSync(fd);
    const reset = offset > 0 && (offset > st.size || (ino !== 0 && st.ino !== ino));
    let consumed = reset ? 0 : offset;
    let readPos = consumed;
    let carry = Buffer.alloc(0);
    const chunk = Buffer.allocUnsafe(CHUNK);
    const events = [];
    while (readPos < st.size) {
      const n = fs.readSync(fd, chunk, 0, Math.min(CHUNK, st.size - readPos), readPos);
      if (n === 0) break;
      readPos += n;
      const data = carry.length ? Buffer.concat([carry, chunk.subarray(0, n)]) : chunk.subarray(0, n);
      let start = 0;
      let nl;
      while ((nl = data.indexOf(NEWLINE, start)) !== -1) {
        const ev = parseLine(data.toString('utf8', start, nl), options);
        if (ev) events.push(ev);
        consumed += nl - start + 1;
        start = nl + 1;
      }
      carry = Buffer.from(data.subarray(start)); // copy: chunk is reused next loop
    }
    return { events, offset: consumed, ino: st.ino, reset };
  } finally {
    fs.closeSync(fd);
  }
}

module.exports = { parseLine, readEvents };
