#!/usr/bin/env bash
# Opt-in: the real Pi CLI, the real hooks and a real cairn store in a throwaway project. The model is
# a scripted local server, so this needs no account and costs nothing, and the requests it records
# show what the model was given, not merely that a script ran. Needs pi (1.x), cairn, node, python3.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
ROOT=$PWD
for c in pi cairn node python3 git timeout; do command -v "$c" >/dev/null 2>&1 || { echo "SKIP pi-extension_e2e.sh: $c missing"; exit 0; }; done
case $(pi --version 2>/dev/null | tail -n 1) in 0.*|'') echo 'SKIP pi-extension_e2e.sh: needs Pi 1.x'; exit 0 ;; esac
T=$(mktemp -d); SERVER=''
trap '[ -n "$SERVER" ] && kill "$SERVER" 2>/dev/null; rm -rf "$T"' EXIT
P="$T/project"; mkdir -p "$P/.pi/extensions" "$P/.claude" "$T/agent"
cp -f "$ROOT/.pi/extensions/beads-pipeline.ts" "$P/.pi/extensions/"
cp -f "$ROOT"/.claude/bd-{prime,prerun,stop,cue}-hook.sh "$P/.claude/"
cd "$P" || exit 1
git init -q; git config user.name 'Test User'; git config user.email t@example.invalid
echo 'x = 1' > orders.py; echo 'Fixture.' > AGENTS.md
unset CAIRN_DIR CLAUDE_ENV_FILE BD_SESSION_CLAIMS_DIR
export BEADS_ACTOR=seed/test/0
cairn init --prefix tt >/dev/null || exit 1
A=$(cairn create --silent --type task --title 'Resend orders after a timeout')
B=$(cairn create --silent --type task --title 'Orders resend timeout follow-up')
cairn remember --key resend-charged-twice 'ORDERS-MEMORY: a resend charged twice. when-editing::`orders.py`' >/dev/null
cairn remember --key deploy-needs-flag 'DEPLOY-MEMORY: pass the flag. when-running::`echo deploy*`' >/dev/null
cat > "$T/server.mjs" <<'JS'
import { createServer } from 'node:http';
import { appendFileSync, writeFileSync } from 'node:fs';
const [log, port, issue] = process.argv.slice(2);
const bash = (command) => ['bash', { command }];
const steps = [
  [bash(`cairn update ${issue} --claim; echo "actor=$BEADS_ACTOR"`)],
  [bash('echo deploy one'), bash('echo deploy two')],
  [['edit', { path: 'orders.py', edits: [{ oldText: 'x = 1', newText: 'x = 2' }] }]],
  [['write', { path: 'orders.py', content: 'x = 3\n' }]],
];
createServer((req, res) => {
  let body = '';
  req.on('data', (d) => { body += d; }).on('end', () => {
    const { messages = [] } = JSON.parse(body || '{}');
    appendFileSync(log, JSON.stringify(messages) + '\n');
    const turn = messages.filter((m) => m.role === 'assistant').length;
    const calls = steps[turn];
    const delta = calls ? { role: 'assistant', tool_calls: calls.map(([name, args], index) => (
      { index, id: `c${turn}_${index}`, type: 'function', function: { name, arguments: JSON.stringify(args) } })) }
      : { role: 'assistant', content: 'done' };
    const chunk = (d, finish_reason) => `data: ${JSON.stringify({ id: 'x', object: 'chat.completion.chunk', created: 1,
      model: 'scripted', choices: [{ index: 0, delta: d, finish_reason }] })}\n\n`;
    res.writeHead(200, { 'content-type': 'text/event-stream' });
    res.end(chunk(delta, null) + chunk({}, calls ? 'tool_calls' : 'stop') + 'data: [DONE]\n\n');
  });
}).listen(0, '127.0.0.1', function () { writeFileSync(port, String(this.address().port)); });
JS
node "$T/server.mjs" "$T/requests.jsonl" "$T/port" "$A" & SERVER=$!
for _ in $(seq 50); do [ -s "$T/port" ] && break; sleep 0.1; done
cat > "$T/agent/models.json" <<JSON
{"providers":{"scripted":{"baseUrl":"http://127.0.0.1:$(cat "$T/port")/v1","api":"openai-completions","apiKey":"none",
 "models":[{"id":"scripted","contextWindow":200000,"maxTokens":4000}]}}}
JSON
unset BEADS_ACTOR   # as in a shell no harness prepared: cairn then refuses a claim
PI_CODING_AGENT_DIR="$T/agent" timeout 100 pi --approve --offline --mode json --provider scripted --model scripted \
  "Please start on $A" > "$T/events" 2> "$T/err" < /dev/null
rc=$?
[ "$rc" = 0 ] && [ -s "$T/requests.jsonl" ] || { echo "FAIL: pi exited $rc" >&2; tail -n 15 "$T/err" >&2; tail -n 2 "$T/events" | cut -c1-600 >&2; exit 1; }
python3 - "$T/requests.jsonl" "$(cairn show --json "$A")" "$A" "$B" <<'PY' || { tail -n 15 "$T/err" >&2; exit 1; }
import json, re, sys
requests = [json.loads(l) for l in open(sys.argv[1], encoding="utf-8")]
issue, a, b = json.loads(sys.argv[2])[0], sys.argv[3], sys.argv[4]
first, last = requests[0], requests[-1]
text = json.dumps(last)
tools = [json.dumps(m) for m in last if m["role"] == "tool"]
bad = []
def check(what, ok):
    print(("ok   " if ok else "FAIL ") + what)
    ok or bad.append(what)
m = re.search(r"actor=(Test User/pi/[0-9a-f]{8})", text)
check("the model's shell has the session actor", bool(m))
check("a plain --claim worked and is stored under it", bool(m) and issue["status"] == "in_progress" and issue["assignee"] == m.group(1))
check("the prompt's issue brought its related work before the first answer", f"Related to {a}" in json.dumps(first) and b in json.dumps(first))
check("five tool calls ran", len(tools) == 5)
check("a command's memory reached the model, once across two parallel calls", sum("DEPLOY-MEMORY" in t for t in tools) == 1)
check("an edited file's memory reached the model, with that edit's result", "ORDERS-MEMORY" in tools[3] if len(tools) == 5 else False)
check("and not again on the next write", sum("Memory for this moment, resend" in t for t in tools) == 1 and "ORDERS-MEMORY" not in tools[-1])
check("cues caused no extra model turn", len(requests) == 5)
sys.exit(bool(bad))
PY
echo 'RESULT: real Pi session claims under its own name and is shown its memories'
