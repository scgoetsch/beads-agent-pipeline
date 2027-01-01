// Pi adapter for beads-agent-pipeline. Claude Code keeps its own .claude/settings.json hooks;
// this extension reuses their scripts rather than reimplementing their policies in TypeScript.
// This file is project-local and loads ONLY after Pi grants project trust.
import { spawn, spawnSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import { existsSync, realpathSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { resolve, sep } from "node:path";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

// Physical paths throughout: Node resolves a module's real path, so under a symlinked directory
// (macOS /var -> /private/var, any linked checkout) this root is the real one while a cwd Pi
// hands over may be the logical spelling; compare like with like, or the extension declares
// itself loaded outside its own project and runs nothing (Actions macos job, 2026-10-06).
const root = realpathSync(resolve(fileURLToPath(new URL("../..", import.meta.url))));
const PREFIX = "⚠ beads-agent-pipeline (Pi):";
const LIMIT = 256_000; // Bound captured text even if a script regresses to an unbudgeted dump.
const TIMEOUT_MS = 30_000;
type ScriptResult = { code: number | null; stdout: string; stderr: string; fault?: string };
type NoticeContext = {
  cwd: string; hasUI: boolean; ui: { notify(message: string, level: "info" | "warning"): void };
  sessionManager?: { getSessionId?(): string };
};
// The store is shared by every session in the checkout, which may claim as one actor, so the hooks
// scope "in progress" to what THIS session claimed, keyed by the session id.
// Pi's own id when available, so a resumed session keeps its record; else one per runtime.
const RUNTIME_KEY = `pi-${randomUUID()}`;
function sessionKey(ctx: NoticeContext): string {
  try {
    const id = ctx.sessionManager?.getSessionId?.();
    if (typeof id === "string" && id) return `pi-${id}`;
  } catch { /* fall through */ }
  return RUNTIME_KEY;
}

// The name cairn stamps on this session's writes, in the form bd-prime-hook.sh gives Claude Code:
// <git user.name>/pi/<8 chars>. cairn refuses a claim without one. Pi's shell tool, `!` commands and
// the hook scripts all start from process.env, so one assignment gives them the same name. It
// replaces an inherited value, which names the session that started Pi. BD_PRIME_SESSION_ACTOR=0
// opts out. The LAST 8 characters: Pi's ids are UUIDv7, whose first 8 are a clock that two sessions
// started within about a minute share.
function setActor(ctx: NoticeContext): void {
  if (process.env.BD_PRIME_SESSION_ACTOR === "0") return;
  const git = spawnSync("git", ["-C", root, "config", "user.name"], { encoding: "utf8", timeout: 5_000 });
  const who = (git.stdout || "").trim() || process.env.USER || process.env.USERNAME || "unknown";
  const id = sessionKey(ctx).replace(/[^A-Za-z0-9]/g, "").slice(-8);
  process.env.BEADS_ACTOR = `${who}/pi/${id}`;
}

function inProject(cwd: string): boolean {
  let dir = resolve(cwd);
  try { dir = realpathSync(dir); } catch { /* a cwd that does not exist is not inside */ }
  return dir === root || dir.startsWith(root + sep);
}

function missingWarning(script: string): string {
  const path = resolve(root, ".claude", script);
  return `${PREFIX} ${script} NOT FOUND at ${path} — the pipeline's session rules and command guards are OFF. Restore the tracked script (git checkout) or re-run the beads-agent-pipeline installer, then check .claude/settings.json.`;
}

function notice(ctx: NoticeContext, message: string, level: "info" | "warning" = "warning"): void {
  // Never throw from a tool_call handler: Pi treats thrown errors as a BLOCK. The Claude
  // guard intentionally fails open on infrastructure errors, but says so loudly.
  try {
    if (ctx.hasUI) { ctx.ui.notify(message, level); return; }
  } catch { /* fall through to stderr */ }
  console.error(message);
}

async function runScript(relative: string, stdin?: string): Promise<ScriptResult> {
  const script = resolve(root, relative);
  if (!existsSync(script)) return { code: null, stdout: "", stderr: "", fault: `${relative} NOT FOUND at ${script}` };
  return new Promise((done) => {
    let stdout = "", stderr = "", fault: string | undefined, finished = false;
    let child: ReturnType<typeof spawn>;
    try { child = spawn("bash", [script], { cwd: root, stdio: ["pipe", "pipe", "pipe"] }); }
    catch (error) { done({ code: null, stdout, stderr, fault: String(error) }); return; }
    let timer: ReturnType<typeof setTimeout>;
    const finish = (code: number | null) => {
      if (finished) return;
      finished = true;
      clearTimeout(timer);
      done({ code, stdout: stdout.slice(0, LIMIT), stderr: stderr.slice(0, LIMIT), fault });
    };
    const stop = (reason: string) => {
      if (finished) return;
      fault = reason;
      child.kill("SIGKILL");
      // A child can leave grandchild-held stdout/stderr pipes open. Do not wait for 'close'
      // forever: resolve the adapter's check now, visibly failing open if this was the gate.
      child.stdout.destroy(); child.stderr.destroy(); child.stdin.destroy();
      finish(null);
    };
    timer = setTimeout(() => stop(`timed out after ${TIMEOUT_MS} ms`), TIMEOUT_MS);
    child.stdout.on("data", (part: Buffer) => {
      if (finished) return;
      stdout += part.toString();
      if (stdout.length > LIMIT) stop(`stdout exceeded ${LIMIT} characters`);
    });
    child.stderr.on("data", (part: Buffer) => {
      if (finished) return;
      stderr += part.toString();
      if (stderr.length > LIMIT) stop(`stderr exceeded ${LIMIT} characters`);
    });
    child.on("error", (error) => stop(String(error)));
    child.on("close", (code) => finish(code));
    // If the child exits before consuming stdin, EPIPE must not crash Pi.
    child.stdin.on("error", () => {});
    if (stdin === undefined) child.stdin.end();
    else child.stdin.end(stdin);
  });
}

export default function beadsPipeline(pi: ExtensionAPI) {
  let prime = `${PREFIX} session not primed — check that the Pi extension loaded and session_start ran.`;

  // The prime hook runs `cairn sync` itself; there is no store server to check first.
  async function refresh(ctx: NoticeContext): Promise<void> {
    if (!inProject(ctx.cwd)) {
      prime = `${PREFIX} extension from ${root} loaded outside its project (${ctx.cwd}); no store checks ran.`;
      notice(ctx, prime);
      return;
    }
    const result = await runScript(".claude/bd-prime-hook.sh");
    if (result.fault || result.code !== 0 || !result.stdout.trim()) {
      const why = result.fault || `exit ${result.code}; ${result.stderr.trim() || "empty output"}`;
      prime = result.fault?.includes("NOT FOUND")
        ? `${missingWarning("bd-prime-hook.sh")} Session is NOT PRIMED.`
        : `${PREFIX} bd-prime-hook.sh unavailable (${why}) — session is NOT PRIMED. Restore the tracked script (git checkout) or re-run the beads-agent-pipeline installer, then check .pi/extensions/ and .claude/.`;
      notice(ctx, prime);
    } else {
      prime = result.stdout;
      if (result.stderr.trim()) notice(ctx, `${PREFIX} bd-prime-hook.sh: ${result.stderr.trim()}`);
    }
  }

  async function gate(command: string, ctx: NoticeContext): Promise<string | undefined> {
    try {
      if (!inProject(ctx.cwd)) {
        notice(ctx, `${PREFIX} guard disabled outside ${root}; command ALLOWED without checking.`);
        return;
      }
      const json = JSON.stringify({ tool_name: "Bash", tool_input: { command }, session_id: sessionKey(ctx), hook_event_name: "PreToolUse" });
      const result = await runScript(".claude/bd-prerun-hook.sh", json);
      if (result.code === 2 && !result.fault) return result.stderr.trim() || "Blocked by bd-prerun-hook.sh (exit 2).";
      if (result.fault || result.code !== 0) {
        const message = result.fault?.includes("NOT FOUND")
          ? missingWarning("bd-prerun-hook.sh")
          : `${PREFIX} bd-prerun-hook.sh FAILED (${result.fault || `exit ${result.code}`}); guards are OFF. ${result.stderr.trim()} Restore the tracked script (git checkout) or re-run the beads-agent-pipeline installer, then check .claude/settings.json.`;
        notice(ctx, `${message} Command ALLOWED.`);
        return;
      }
      if (result.stderr.trim()) notice(ctx, `${PREFIX} ${result.stderr.trim()}`);
    } catch (error) {
      // A rejected child-process promise must not let Pi's own fail-safe handler policy
      // turn a guard infrastructure failure into a Bash block.
      notice(ctx, `${PREFIX} bd-prerun-hook.sh adapter FAILED (${String(error)}); guards are OFF. Command ALLOWED.`);
    }
  }

  // Related work and memories for this moment, from the script Claude Code uses. It only ever adds
  // context, and keeps its own once-per-session record. One at a time: parallel tool calls would
  // otherwise read that record before either had written it, and show the same memory twice.
  let cueQueue: Promise<unknown> = Promise.resolve();
  let cueFaultShown = false;
  function cue(payload: Record<string, unknown>, ctx: NoticeContext): Promise<string> {
    const run = async (): Promise<string> => {
      try {
        if (!inProject(ctx.cwd)) return "";
        const result = await runScript(".claude/bd-cue-hook.sh", JSON.stringify({ ...payload, session_id: sessionKey(ctx) }));
        if (result.fault || result.code !== 0) {
          if (!cueFaultShown) notice(ctx, `${PREFIX} bd-cue-hook.sh: ${result.fault || `exit ${result.code}`}; memories are not shown when they apply.`);
          cueFaultShown = true;
          return "";
        }
        const out = result.stdout.trim();
        if (!out || payload.hook_event_name === "UserPromptSubmit") return out;
        const text = JSON.parse(out)?.hookSpecificOutput?.additionalContext;
        return typeof text === "string" ? text : "";
      } catch { return ""; }
    };
    const next = cueQueue.then(run);
    cueQueue = next;
    return next;
  }

  pi.on("session_start", async (_event, ctx) => {
    if (inProject(ctx.cwd)) setActor(ctx);
    await refresh(ctx);
  });
  pi.on("session_before_compact", async (_event, ctx) => { await refresh(ctx); });
  pi.on("before_agent_start", async (event, ctx) => {
    // Pi rebuilds system-prompt sections for each run, including after compaction. The store is
    // NOT called here: use the cache from session_start (or the last session_before_compact).
    event.systemPromptOptions.sections.beads_pipeline = prime;
    const prompt = (event as { prompt?: unknown }).prompt;
    if (typeof prompt !== "string" || !prompt) return;
    const text = await cue({ hook_event_name: "UserPromptSubmit", prompt }, ctx);
    if (text) return { message: { customType: "beads-pipeline-cue", content: text, display: true } };
  });
  pi.on("tool_call", async (event, ctx) => {
    if (event.toolName !== "bash") return;
    const command = (event.input as { command?: unknown }).command;
    if (typeof command !== "string") return;
    const reason = await gate(command, ctx);
    if (reason) return { block: true, reason };
  });
  // Cues go out with the result, which is when Claude Code's model sees them too; a tool_call
  // handler can only block. A blocked command has no result, so it does not use up its memory.
  pi.on("tool_result", async (event, ctx) => {
    const input = (event.input ?? {}) as { command?: unknown; path?: unknown };
    const found: string[] = [];
    if (event.toolName === "bash" && typeof input.command === "string") {
      const call = { tool_name: "Bash", tool_input: { command: input.command } };
      found.push(await cue({ ...call, hook_event_name: "PreToolUse" }, ctx));
      if (/--claim\b|in_progress\b/.test(input.command)) {
        const response = event.content.map((part) => part.type === "text" ? part.text : "").join("\n").slice(0, 20_000);
        found.push(await cue({ ...call, hook_event_name: "PostToolUse", tool_response: response }, ctx));
      }
    } else if ((event.toolName === "edit" || event.toolName === "write") && typeof input.path === "string") {
      found.push(await cue({ tool_name: event.toolName === "edit" ? "Edit" : "Write",
        tool_input: { file_path: resolve(ctx.cwd, input.path) }, hook_event_name: "PreToolUse" }, ctx));
    }
    const text = found.filter(Boolean).join("\n");
    if (!text) return;
    if ((event as { parentToolCallId?: string }).parentToolCallId) {
      // Another tool made this call and reads the result: leave that alone, tell the model apart.
      pi.sendMessage({ customType: "beads-pipeline-cue", content: text, display: true }, { deliverAs: "steer" });
      return;
    }
    const structuredContent = (event as { structuredContent?: unknown }).structuredContent;
    return { content: [...event.content, { type: "text" as const, text }],
      ...(structuredContent === undefined ? {} : { structuredContent }) };
  });
  pi.on("user_bash", async (event, ctx) => {
    const reason = await gate(event.command, ctx);
    if (reason) return { result: { output: reason, exitCode: 2, cancelled: false, truncated: false } };
  });
  // agent_settled ends EVERY agent run (each turn), not the session. The stop hook,
  // told it is a turn end ("Stop") and whose session this is, reports only this session's claimed
  // issues and only when that set changes; the close reminder is for session_shutdown below.
  async function reminder(ctx: NoticeContext, hookEvent: "Stop" | "SessionEnd"): Promise<void> {
    if (!inProject(ctx.cwd)) return;
    const payload = JSON.stringify({ hook_event_name: hookEvent, session_id: sessionKey(ctx) });
    const result = await runScript(".claude/bd-stop-hook.sh", payload);
    if (result.fault || result.code !== 0) {
      notice(ctx, result.fault?.includes("NOT FOUND")
        ? missingWarning("bd-stop-hook.sh")
        : `${PREFIX} bd-stop-hook.sh FAILED (${result.fault || `exit ${result.code}`}); no in-progress check ran. ${result.stderr.trim()}`);
    } else if (result.stdout.trim()) {
      // advisory only; NEVER continue a settled run
      notice(ctx, result.stdout.trim(), hookEvent === "SessionEnd" ? "warning" : "info");
    } else if (result.stderr.trim()) notice(ctx, `${PREFIX} ${result.stderr.trim()}`);
  }
  pi.on("agent_settled", async (_event, ctx) => { await reminder(ctx, "Stop"); });
  pi.on("session_shutdown", async (event, ctx) => {
    // quit and new end this session; reload, resume and fork carry it on under the same id.
    const reason = (event as { reason?: string }).reason;
    if (reason === "quit" || reason === "new") await reminder(ctx, "SessionEnd");
  });
}
