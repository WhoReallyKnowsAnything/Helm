import React from "react";
import { C, Cursor, MONO, Pill, Reveal, clamp01, lerp, ramp, sp } from "./ui";

/** Every scene gets `f` (frames since its screen group started) and `cue(name)` (the frame the named narration sentence starts at). */
export type SceneProps = { f: number; cue: (name: string) => number };

const text = (size = 14, color: string = C.g100): React.CSSProperties => ({ fontFamily: MONO, fontSize: size, lineHeight: "22px", color });

// ---------------------------------------------------------------- sidebar

const ROWS = [
  { title: "acme-weather-app", id: "orch-1", selected: true },
  { title: "acme-store-api", id: "orch-2", dot: true },
  { title: "acme-docs-site", id: "orch-3" },
];

export const Sidebar: React.FC<{ f: number; start: number }> = ({ f, start }) => (
  <div style={{ width: 240, height: "100%", background: C.g900, borderRight: `1px solid ${C.g800}`, position: "relative", flexShrink: 0 }}>
    <div style={{ display: "flex", gap: 8, padding: "10px 12px", borderBottom: `1px solid ${C.g800}` }}>
      <Pill>+New</Pill><Pill>Select</Pill><Pill>Root</Pill>
    </div>
    {ROWS.map((r, i) => {
      const t = sp(f, start + i * 14, 18, 130);
      return (
        <div key={r.id} style={{ position: "relative", margin: "8px 10px 0", padding: "8px 14px", borderRadius: 6, background: r.selected ? C.g825 : "transparent",
          opacity: clamp01(t * 1.5), transform: `translateX(${(1 - t) * -36}px)` }}>
          {r.selected && <div style={{ position: "absolute", left: 0, top: 6, bottom: 6, width: 3, borderRadius: 2, background: C.lime }} />}
          <div style={{ ...text(14), fontWeight: 700 }}>{r.title}</div>
          <div style={{ ...text(12, C.g500) }}>{r.id}</div>
          {r.dot && <div style={{ position: "absolute", right: 14, top: 22, width: 9, height: 9, borderRadius: 9, background: C.cyan }} />}
        </div>
      );
    })}
    <div style={{ position: "absolute", left: 0, right: 0, bottom: 0, padding: "12px 12px 14px", borderTop: `1px solid ${C.g800}`, ...text(12, C.g300), lineHeight: "20px" }}>
      <div>5h&nbsp;&nbsp;22% used&nbsp;&nbsp;resets 10:52 pm</div>
      <div>7d&nbsp;&nbsp;41% used&nbsp;&nbsp;resets Thu</div>
    </div>
  </div>
);

// ---------------------------------------------------------------- worker tree

/** What the log of a node adds up to; the node draws it as Sources/Helm/NodeInfo.swift does. */
type Meter = { context: number; tokens: number; cached: number; cost: number; minutes: number };
type NodeDef = { id: string; x: number; y: number; title: string; task?: string; model: string; meter: Meter; grown?: Meter };
const W = 250, H = 150;
const NODES: NodeDef[] = [
  { id: "orch", x: 395, y: 24, title: "acme-weather-app", model: "Opus 5.6 · High",
    meter: { context: 34, tokens: 612.4, cached: 88, cost: 2.1, minutes: 48 }, grown: { context: 37, tokens: 655.8, cached: 89, cost: 2.32, minutes: 54 } },
  { id: "forecast-chart", x: 70, y: 230, title: "forecast-chart", task: "Draw the hourly chart", model: "Opus 5.6 · Medium",
    meter: { context: 18, tokens: 240.3, cached: 81, cost: 1.42, minutes: 14 }, grown: { context: 27, tokens: 388.6, cached: 85, cost: 2.06, minutes: 20 } },
  { id: "offline-cache", x: 395, y: 230, title: "offline-cache", task: "Cache the last forecast", model: "Opus 5.6 · Medium",
    meter: { context: 31, tokens: 701.5, cached: 84, cost: 3.88, minutes: 26 }, grown: { context: 38, tokens: 884.2, cached: 86, cost: 4.71, minutes: 32 } },
  { id: "alerts-api", x: 720, y: 230, title: "alerts-api", task: "Add the alerts client", model: "Opus 5.6 · Medium",
    meter: { context: 22, tokens: 305.7, cached: 83, cost: 1.67, minutes: 19 } },
  { id: "ui-polish", x: 720, y: 500, title: "ui-polish", task: "Tidy the settings screen", model: "Opus 5.6 · Medium",
    meter: { context: 9, tokens: 88.1, cached: 72, cost: 0.54, minutes: 11 } },
];
const nodeInfo = ({ meter: a, grown: b = a, model }: NodeDef, t: number): string[] => [
  `${Math.round(lerp(a.context, b.context, t))}% · ${lerp(a.tokens, b.tokens, t).toFixed(1)}k tok · ${Math.round(lerp(a.cached, b.cached, t))}% cached`,
  `$${lerp(a.cost, b.cost, t).toFixed(2)} · ${Math.floor(lerp(a.minutes, b.minutes, t))}m`,
  model,
];
type Status = "running" | "waiting" | "done" | "stalled" | "none";
const STATUS_TEXT: Record<Status, string> = { running: "running", waiting: "waiting on you", done: "finished", stalled: "stalled", none: "" };
const STATUS_COLOR: Record<Status, string> = { running: C.blue, waiting: C.cyan, done: C.g500, stalled: C.stalled, none: C.g500 };

const TreeNode: React.FC<{ n: NodeDef; status: Status; appear: number; f: number; info: string[]; metersGlow: number; glow: number }> = ({ n, status, appear, f, info, metersGlow, glow }) => {
  const t = sp(f, appear, 16, 150);
  const fill = status === "running" ? C.blueFill : status === "waiting" ? C.cyanFill : C.g850;
  const border = status === "running" ? C.blue : status === "waiting" ? C.cyan : C.g750;
  return (
    <div style={{ position: "absolute", left: n.x, top: n.y, width: W, height: H, borderRadius: 4, background: fill, border: `1px solid ${border}`,
      opacity: clamp01(t * 1.6), transform: `scale(${lerp(0.86, 1, t)})`, boxShadow: glow > 0 ? `0 0 ${24 * glow}px ${C.cyan}55` : "none",
      padding: "0 11px", display: "flex", flexDirection: "column", justifyContent: "center", whiteSpace: "nowrap" }}>
      <div style={{ ...text(15), fontWeight: 700, textAlign: "center" }}>{n.title}</div>
      {n.task && <div style={text(13, C.g500)}>{n.task}</div>}
      {status !== "none" && <div style={text(13, STATUS_COLOR[status])}>{STATUS_TEXT[status]}</div>}
      {info.map((l, i) => (
        <div key={i} style={{ ...text(13, C.g500), position: "relative" }}>
          {l}
          {i < 2 && <span style={{ position: "absolute", left: 0, color: C.g100, opacity: metersGlow }}>{l}</span>}
        </div>
      ))}
    </div>
  );
};

/** A callout of the video, not a part of the app: the git branch of a worker's worktree. */
const BranchTag: React.FC<{ n: NodeDef; f: number; at: number }> = ({ n, f, at }) => (
  <Reveal f={f} delay={at} dy={-10} style={{ position: "absolute", left: n.x, top: n.y + H + 8, width: W, textAlign: "center", zIndex: 4 }}>
    <Pill fill={C.g900} color={C.lime} border={C.lime} style={{ fontSize: 12, padding: "3px 10px" }}>⎇ session/{n.id}</Pill>
  </Reveal>
);

const EDGES: [string, string][] = [["orch", "forecast-chart"], ["orch", "offline-cache"], ["orch", "alerts-api"], ["alerts-api", "ui-polish"]];

/** A hold card under its node: title, text and buttons. A decided card loses its buttons and shows "decision sent", then goes. */
const HoldCard: React.FC<{ n: NodeDef; title: string; body: string; buttons: string[]; f: number; at: number; pressed?: number; decidedAt?: number }> = ({
  n, title, body, buttons, f, at, pressed = 0, decidedAt = 99999,
}) => {
  const t = sp(f, at, 17, 140);
  const decided = f >= decidedAt;
  return (
    <div style={{ position: "absolute", left: n.x, top: n.y + H + 2, width: W, borderRadius: 4, border: `1px solid ${C.cyan}`, background: C.g900,
      padding: 10, opacity: clamp01(t * 1.6) * (1 - ramp(f, decidedAt + 22, decidedAt + 32)),
      transform: `translateY(${(1 - t) * -26}px) scale(${lerp(0.94, 1, t)})`, zIndex: 5 }}>
      <div style={{ ...text(15), lineHeight: "20px", fontWeight: 700 }}>{title}</div>
      <div style={{ ...text(13), lineHeight: "18px", marginTop: 4 }}>{body}</div>
      <div style={{ display: "flex", gap: 8, marginTop: 10, height: 28, alignItems: "center" }}>
        {decided ? <span style={text(13, C.g300)}>decision sent</span> : buttons.map((b, i) => (
          <Pill key={b} fill={i === 0 && pressed > 0 ? C.lime : C.g825} color={i === 0 && pressed > 0 ? "#0E0E0F" : C.g100}
            style={{ transform: i === 0 ? `scale(${1 - pressed * 0.08})` : "none", padding: "4px 12px" }}>{b}</Pill>
        ))}
      </div>
    </div>
  );
};

/** Without "holds", nodes appear and change status. With it, a push card is approved, then costs rise until the cost cap card holds the worker. */
export const TreeScreen: React.FC<SceneProps & { holds?: boolean }> = ({ f, cue, holds }) => {
  const t0 = holds ? 0 : cue("tree");
  const appear = (i: number) => (holds ? -100 : cue("sidebar") + 36 + i * 8);
  const cardAt = cue("card") + 6;
  const clickAt = cue("click") + 34; // the cursor lands, then presses
  const decidedAt = clickAt + 8;
  const press = ramp(f, clickAt, clickAt + 7) * (1 - ramp(f, clickAt + 9, clickAt + 16));
  const capAt = cue("cap") + 26;
  const spent = holds ? ramp(f, cue("meter"), capAt - 4) : 0;
  const metersGlow = holds ? ramp(f, cue("meter"), cue("meter") + 10) * (1 - ramp(f, capAt - 4, capAt + 8)) : 0;
  const offlineWaits = holds ? f < decidedAt + 22 || f >= capAt : f > t0 + 80;
  const nodeStatus: Record<string, Status> = {
    orch: "none", "forecast-chart": "running", "offline-cache": offlineWaits ? "waiting" : "running",
    "alerts-api": holds || f > t0 + 118 ? "done" : "running", "ui-polish": "stalled",
  };
  const offline = NODES.find((n) => n.id === "offline-cache")!;
  const cp = sp(f, cue("click") + 4, 22, 70);
  const cx = lerp(760, 436, cp), cy = lerp(600, 501, cp);
  const cursorOpacity = ramp(f, cue("click"), cue("click") + 6) * (1 - ramp(f, clickAt + 26, clickAt + 36));
  const dep = holds ? 1 : ramp(f, t0 + 60, t0 + 80);
  return (
    <div style={{ position: "absolute", inset: 0, backgroundImage: `radial-gradient(${C.g800} 1px, transparent 1.2px)`, backgroundSize: "22px 22px" }}>
      <svg width="1040" height="690" style={{ position: "absolute", inset: 0 }}>
        {EDGES.map(([a, b], i) => {
          const A = NODES.find((n) => n.id === a)!, B = NODES.find((n) => n.id === b)!;
          const x1 = A.x + W / 2, y1 = A.y + H, x2 = B.x + W / 2, y2 = B.y;
          const len = Math.hypot(x2 - x1, y2 - y1);
          const p = ramp(f, appear(i + 1) + 2, appear(i + 1) + 20);
          return <line key={i} x1={x1} y1={y1} x2={x2} y2={y2} stroke={C.g700} strokeWidth="1.4" strokeDasharray={len} strokeDashoffset={len * (1 - p)} />;
        })}
        <path d={`M ${70 + W / 2} ${230 + H} Q ${(70 + 395 + W) / 2} ${230 + H + 38} ${395 + W / 2} ${230 + H}`} fill="none" stroke={C.blue} strokeWidth="1.4"
          strokeDasharray="5 5" opacity={dep} />
      </svg>
      {NODES.map((n, i) => (
        <TreeNode key={n.id} n={n} status={nodeStatus[n.id]} appear={appear(i)} f={f} info={nodeInfo(n, spent)} metersGlow={metersGlow}
          glow={holds && n === offline && offlineWaits ? 0.5 + 0.5 * Math.sin(f / 5) : 0} />
      ))}
      {!holds && NODES.filter((n) => n.id !== "orch").map((n) => <BranchTag key={n.id} n={n} f={f} at={cue("worktrees")} />)}
      {holds && (
        <>
          {f < decidedAt + 32 && <HoldCard n={offline} title="Push: session/offline-cache to origin" body="Bash: git push origin session/offline-cache"
            buttons={["Approve", "Deny"]} f={f} at={cardAt} pressed={press} decidedAt={decidedAt} />}
          <HoldCard n={offline} title="Cost cap: offline-cache is held" buttons={["Raise cap $8", "Stop"]} f={f} at={capAt}
            body="Cost cap: worker offline-cache spent $4.71, one more call could cost $0.38, and passes its cap $5.00." />
          <Cursor x={cx} y={cy} press={press} opacity={cursorOpacity} />
        </>
      )}
    </div>
  );
};

// ---------------------------------------------------------------- chat

const Typed: React.FC<{ s: string; f: number; start: number; cps: number; caret?: boolean }> = ({ s, f, start, cps, caret = true }) => {
  const n = Math.max(0, Math.min(s.length, Math.floor((f - start) * cps)));
  const typing = f >= start && n < s.length;
  return <>{s.slice(0, n)}{caret && typing && <span style={{ color: C.lime }}>▌</span>}</>;
};

const CODE = ["Chart(store.points) { point in", "    LineMark(x: .value(\"Hour\", point.hour),", "             y: .value(\"Temp\", point.temperature))", "}"];

/** With `editorAt`, the chat is complete from the start, and the cursor clicks its file link, which opens the editor. */
export const ChatScreen: React.FC<SceneProps & { editorAt?: number }> = ({ f: frame, cue, editorAt }) => {
  const f = editorAt === undefined ? frame : 9999;
  const u1 = "Add a 24 hour temperature chart to the forecast screen. Keep it working offline.";
  const a1 = "I will split this into two parts.\n• Data: fetch the hourly points and cache the last result.\n• Chart: draw the line chart from the cached points.";
  const u2 = "Good. Show the temperature when I tap a point.";
  const a2 = "Done. Tapping a point now shows its temperature above the line.";
  const t1 = 10, t2 = 44, t3 = editorAt === undefined ? cue("code") + 2 : 400, t4 = t3 + 20;
  const row = (label: string, color: string, body: React.ReactNode, user: boolean, shown: boolean) => (
    <div style={{ display: "flex", gap: 22, padding: "11px 16px", borderRadius: 4, background: user ? C.g825 : C.g900, border: user ? `1px solid ${C.g750}` : "1px solid transparent",
      marginBottom: 12, opacity: shown ? 1 : 0, ...text(15) , lineHeight: "24px" }}>
      <div style={{ width: 60, color, fontWeight: 700, flexShrink: 0 }}>{label}</div>
      <div style={{ whiteSpace: "pre-wrap", flex: 1 }}>{body}</div>
    </div>
  );
  return (
    <div style={{ position: "absolute", inset: 0, padding: "44px 56px" }}>
      {row("you", C.lime, <Typed s={u1} f={f} start={t1} cps={2.6} caret={f < t2} />, true, f >= t1)}
      {row("claude", C.g300, <Typed s={a1} f={f} start={t2} cps={3.3} caret={f < t3} />, false, f >= t2)}
      {row("you", C.lime, <Typed s={u2} f={f} start={t3} cps={2.6} caret={f < t4} />, true, f >= t3)}
      {row("claude", C.g300, (
        <div>
          <Typed s={a2} f={f} start={t4} cps={3.4} caret={f < t4 + 22} />
          <div style={{ marginTop: 10, padding: "10px 12px", background: C.g850, borderRadius: 4, ...text(14, C.g300), lineHeight: "21px" }}>
            {CODE.map((l, i) => (
              <Reveal key={i} f={f} delay={t4 + 12 + i * 3} dy={6} style={{ whiteSpace: "pre" }}>{l}</Reveal>
            ))}
          </div>
          <Reveal f={f} delay={t4 + 26} dy={6} style={{ marginTop: 10 }}>The points come from <span style={{ color: C.blue, textDecoration: "underline" }}>Sources/Forecast.swift:13</span></Reveal>
        </div>
      ), false, f >= t4)}
      {editorAt !== undefined && <OpenFile f={frame} at={editorAt} />}
    </div>
  );
};

// ---------------------------------------------------------------- workflow shell

export type TabName = "board" | "run";
const TABS: { id: TabName; label: string; left: number; w: number }[] = [
  { id: "board", label: "Board", left: 14, w: 68 }, { id: "run", label: "Run Record", left: 1040 - 14 - 120, w: 120 },
];

const Line: React.FC<{ f: number; at: number; children: React.ReactNode; bold?: boolean; color?: string; style?: React.CSSProperties }> = ({ f, at, children, bold, color, style }) => (
  <Reveal f={f} delay={at} dy={8} style={{ ...text(15, color ?? C.g100), fontWeight: bold ? 700 : 400, ...style }}>{children}</Reveal>
);

const Primary: React.FC<{ children: React.ReactNode; dim?: boolean; press?: number }> = ({ children, dim, press = 0 }) => (
  <Pill fill={C.lime} color="#0E0E0F" border={C.lime} dim={dim} style={{ transform: `scale(${1 - press * 0.08})` }}>{children}</Pill>
);

const Field: React.FC<{ children: React.ReactNode }> = ({ children }) => (
  <span style={{ flex: 1, padding: "4px 10px", borderRadius: 5, border: `1px solid ${C.g750}`, background: C.g900, ...text(13, C.g500), lineHeight: "20px" }}>{children}</span>
);

const Row: React.FC<{ f: number; at: number; children: React.ReactNode; style?: React.CSSProperties }> = ({ f, at, children, style }) => (
  <Reveal f={f} delay={at} style={{ display: "flex", gap: 8, alignItems: "center", marginTop: 10, ...style }}>{children}</Reveal>
);

const PAD: React.CSSProperties = { position: "absolute", inset: 0, padding: "16px 18px" };
const SENT = "Sent the line for cad-next.";

/** Sources/Helm/WorkflowBoardView.swift: release, sprint and step, the Next button, then the skills. */
const Board: React.FC<SceneProps> = ({ f, cue }) => {
  const lit = ramp(f, cue("board"), cue("board") + 10) * (1 - ramp(f, cue("next") - 8, cue("next")));
  const clickAt = cue("next") + 30;
  const press = ramp(f, clickAt, clickAt + 7) * (1 - ramp(f, clickAt + 9, clickAt + 16));
  const sent = f >= clickAt + 8;
  const cp = sp(f, cue("next") + 2, 22, 70);
  return (
    <div style={PAD}>
      <Line f={f} at={0} bold>Agile project</Line>
      <div style={{ margin: "4px 0 0 -10px", padding: "4px 10px", width: 260, borderRadius: 5, background: `rgba(197,228,120,${0.14 * lit})` }}>
        {["release/v2", "sprint 3", "build"].map((l, i) => <Line key={l} f={f} at={6 + i * 5} style={{ lineHeight: "26px" }}>{l}</Line>)}
      </div>
      <Row f={f} at={20} style={{ marginTop: 14 }}>
        <Primary dim={sent} press={press}>Next: build</Primary>
        {sent && <span style={text(13, C.g300)}>{SENT}</span>}
        <span style={{ flex: 1 }} /><Pill>Suggested ▾</Pill>
      </Row>
      <Row f={f} at={26} style={{ marginTop: 20 }}><Pill>cad-agile</Pill><Field>Brief: Seldon design folder (optional)</Field></Row>
      <Row f={f} at={31}><Pill>cad-task ▾</Pill><Field>Text</Field><Pill dim>Run</Pill></Row>
      <Row f={f} at={36}><Pill>Seldon</Pill><Field>Idea or notes (empty continues the design)</Field></Row>
      <Line f={f} at={41} style={{ marginTop: 16 }}><span style={{ color: C.g500 }}>›</span> Config: all as recommended</Line>
      <Line f={f} at={45} style={{ marginTop: 6 }}><span style={{ color: C.g500 }}>›</span> Details</Line>
      {sent && <Line f={f} at={clickAt + 8} color={C.g300} style={{ marginTop: 10 }}>{SENT}</Line>}
      <Cursor x={lerp(620, 78, cp)} y={lerp(480, 164, cp)} press={press} opacity={ramp(f, cue("next"), cue("next") + 5) * (1 - ramp(f, clickAt + 24, clickAt + 34))} />
    </div>
  );
};

/** Sources/Helm/RunRecordView.swift: the counts and review outcomes of Cadence's run record. */
const RunRecord: React.FC<{ f: number }> = ({ f }) => (
  <div style={PAD}>
    <Line f={f} at={0} bold>Run record</Line>
    <Reveal f={f} delay={4} style={{ margin: "14px 0 18px" }}><Primary>Refresh</Primary></Reveal>
    {["file: .planning/records/trace.jsonl  |  capped: false  |  rotated: false  |  malformed: 0", "events: lifecycle 46  outcome 12",
      "reviews: 5 adjudications (raised 14, survivors 4, downgraded 3, refuted 7)  |  4 gates passed  |  3 risk checks"].map((l, i) => (
      <Line key={l} f={f} at={9 + i * 8} color={C.g300} style={{ marginBottom: 12, whiteSpace: "pre" }}>{l}</Line>
    ))}
  </div>
);

// ---------------------------------------------------------------- code editor

const KEYWORDS = new Set(["import", "struct", "let", "var", "private", "mutating", "func"]);
const CODE_LINES = ["import Foundation", "", "/// One hour of the forecast.", "struct HourlyPoint: Identifiable {", "    let id: Int", "    let hour: Date", "    let temperature: Double",
  "}", "", "struct ForecastStore {", "    private(set) var points: [HourlyPoint] = []", "", "    /// Keeps the next 24 hours, so the chart stays small.",
  "    mutating func update(_ new: [HourlyPoint]) {", "        points = Array(new.prefix(24))", "    }", "}"];

const CodeLine: React.FC<{ s: string }> = ({ s }) => {
  if (s.trim().startsWith("///")) return <span style={{ color: C.g500 }}>{s}</span>;
  return <>{s.split(/(\s+|[(){}\[\]:,.])/).map((w, i) => <span key={i} style={{ color: KEYWORDS.has(w) ? C.purple : /^\d+$/.test(w) ? C.yellow : C.g100 }}>{w}</span>)}</>;
};

const Editor: React.FC<{ f: number; at: number }> = ({ f, at }) => {
  const t = sp(f, at, 20, 110);
  const hl = ramp(f, at + 18, at + 30);
  return (
    <div style={{ position: "absolute", inset: 0, background: C.bg, transform: `translateY(${(1 - t) * 60}px)`, opacity: clamp01(t * 1.8), borderTop: `1px solid ${C.g800}` }}>
      <div style={{ display: "flex", alignItems: "center", gap: 10, padding: "10px 18px", borderBottom: `1px solid ${C.g800}` }}>
        <span style={{ ...text(14), flex: 1 }}>Sources/Forecast.swift</span>
        <span style={text(13, C.g500)}>go to line</span><Pill>Show diff</Pill><Pill dim>Save</Pill><Pill>Open in VS Code</Pill>
      </div>
      <div style={{ padding: "12px 0", position: "relative" }}>
        {CODE_LINES.map((l, i) => (
          <div key={i} style={{ display: "flex", height: 25, alignItems: "center", background: i === 12 ? `rgba(197,228,120,${0.16 * hl})` : "transparent",
            opacity: clamp01(sp(f, at + 6 + i * 1.4, 22, 150) * 1.6), whiteSpace: "pre", ...text(15) }}>
            <span style={{ width: 52, textAlign: "right", paddingRight: 16, color: C.g700 }}>{i + 1}</span><CodeLine s={l} />
          </div>
        ))}
      </div>
    </div>
  );
};

/** Where the file link of the chat sits. */
const LINK = { x: 440, y: 442 };

/** The cursor clicks the file link of the chat, then the editor covers the screen. */
const OpenFile: React.FC<{ f: number; at: number }> = ({ f, at }) => {
  const clickAt = at + 26;
  const cp = sp(f, at + 2, 22, 70);
  return (
    <>
      {f >= clickAt + 6 && <Editor f={f} at={clickAt + 6} />}
      <Cursor x={lerp(820, LINK.x, cp)} y={lerp(640, LINK.y, cp)} press={ramp(f, clickAt, clickAt + 6) * (1 - ramp(f, clickAt + 8, clickAt + 15))}
        opacity={ramp(f, at, at + 5) * (1 - ramp(f, clickAt + 14, clickAt + 22))} />
    </>
  );
};
export const ShellScreen: React.FC<SceneProps> = ({ f, cue }) => {
  const runAt = cue("run");
  const p = f >= runAt ? sp(f, runAt, 20, 130) : 0;
  const [board, run] = TABS;
  const active: TabName = f >= runAt ? "run" : "board";
  return (
    <div style={{ position: "absolute", inset: 0 }}>
      <div style={{ display: "flex", alignItems: "center", gap: 8, height: 40, padding: "0 14px", borderBottom: `1px solid ${C.g800}`, ...text(13) }}>
        <span style={{ color: C.lime }}>❯</span><Pill style={{ padding: "3px 10px" }}>Back</Pill><Pill style={{ padding: "3px 10px" }}>Close</Pill>
        <span style={{ flex: 1 }} /><Pill style={{ padding: "3px 10px" }}>Cap $20.00</Pill><span style={{ color: C.blue }}>2 running</span>
      </div>
      <div style={{ position: "relative", height: 38, borderBottom: `1px solid ${C.g800}` }}>
        {TABS.map((t) => (
          <div key={t.id} style={{ position: "absolute", left: t.left, width: t.w, top: 0, height: 36, display: "flex", alignItems: "center", justifyContent: "center",
            ...text(14, t.id === active ? C.g100 : C.g300), fontWeight: t.id === active ? 700 : 400 }}>{t.label}</div>
        ))}
        <div style={{ position: "absolute", left: lerp(board.left, run.left, p), width: lerp(board.w, run.w, p), bottom: 0, height: 2, background: C.lime, borderRadius: 1 }} />
      </div>
      <div style={{ position: "absolute", left: 0, right: 0, top: 78, bottom: 0, overflow: "hidden" }}>
        {p < 1 && <div style={{ position: "absolute", inset: 0, opacity: 1 - clamp01(p * 1.4) }}><Board f={f} cue={cue} /></div>}
        {p > 0 && <div style={{ position: "absolute", inset: 0, opacity: clamp01(p * 1.4), transform: `translateY(${(1 - p) * 10}px)` }}><RunRecord f={f - runAt} /></div>}
      </div>
    </div>
  );
};
