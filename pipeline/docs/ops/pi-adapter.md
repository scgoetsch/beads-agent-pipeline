# Pi adapter: opt-in session hooks

`install.sh --with-pi <repo>` copies `.pi/extensions/beads-pipeline.ts`. Pi loads this
**project-local extension only after project trust is granted**. Run Pi from that repository,
then approve its project resources (or use `pi --approve` for one trusted invocation). Pi's
`--no-approve` and `--no-extensions` disable auto-loading; `AGENTS.md` still loads but is **not**
proof that command guards are running. An untrusted project's own extension cannot warn that it
was skipped. The template's AGENTS.md warns about this explicitly. Do not add global, unreviewed
code to `~/.pi/agent/extensions/` to work around trust.

The adapter does not fork the policy in JavaScript. It calls the installed `.claude/*.sh` scripts:

| Pi event | Action |
| --- | --- |
| `session_start` | Set `BEADS_ACTOR=<git user.name>/pi/<last 8 of the session id>` for Pi's shell tool, `!` commands and the hook scripts, then run `bd-prime-hook.sh` (which runs `cairn sync` first); cache its budgeted stdout. |
| `before_agent_start` | Put cached context in a system-prompt section, once per agent run. **Do not rerun the prime hook here.** The section is not summarized away by compaction. Then run `bd-cue-hook.sh` on the prompt: if it names an issue, add pointers to related issues and memories as a message. |
| `session_before_compact` | Refresh the cache with `bd-prime-hook.sh`, as Claude Code's PreCompact does; the next run uses the fresh section. |
| `tool_call` (`bash`) and `user_bash` (`!`) | Send `{"tool_name":"Bash","tool_input":{"command":"..."},"session_id":"pi-<id>","hook_event_name":"PreToolUse"}` on stdin to `bd-prerun-hook.sh`. Exit 2 blocks (for `!`, return an error result); exit 0 allows. Missing, failing or timed-out hook **allows with a visible warning**, never silently. The hook records this session's `cairn update <id> --claim` and scopes the scripts gate to it. |
| `tool_result` (`bash`, `edit`, `write`) | Run `bd-cue-hook.sh`: a memory that names this command or file (`when-running::`, `when-editing::`), and related work after a claim, are added to the result, once per session. This is when Claude Code's model sees them too: **after** the call, before the next step. A call made by another tool keeps its result, and the memory goes to the model as a separate message. Not run for `!` commands. |
| `agent_settled` | Fires after **every** agent run, not at session end. Run `bd-stop-hook.sh` as a turn end (`{"hook_event_name":"Stop","session_id":...}`): it prints only this session's claimed in-progress issues, only when that set changed; show it as an info notice (stderr in print mode). Never use `agent_before_settle` / `continue:true`: an open issue would loop. |
| `session_shutdown` | On `quit` or `new` only (`reload`/`resume`/`fork` continue the session): run the stop hook as `SessionEnd`, the close reminder for this session's still-open claims, as a warning. |

**The actor.** cairn refuses a claim that names nobody, and a name shared by every session would make
the claim protect nothing. The adapter replaces an inherited `BEADS_ACTOR`, which names the session that
started Pi; `BD_PRIME_SESSION_ACTOR=0` opts out. Pi's ids begin with a clock that sessions started within
about a minute share, hence the last 8 characters, not the first. A resumed session keeps its name.

**Why session-scoped.** The store is shared by every session in the checkout and its worktrees,
and work claimed before sessions had their own actor does not say whose it is. Globally,
the reminder repeated every other session's work after every turn, and the scripts gate was
licensed by anyone's stale claim. The id is Pi's own (`ctx.sessionManager.getSessionId()`), so a
resumed session keeps its record; work picked up from another session is re-claimed (`--claim`
is idempotent). The record lives in `.git/bd-session-claims/` (never committed; pruned after 30
days; `BD_SESSION_CLAIMS_DIR` overrides it).

From a pipeline source checkout (`pipeline/`) **or an installed opt-in project**, after
configuring model authentication:

```bash
tools/pi-extension_test.sh  # hermetic; requires the adapter in this checkout
tools/pi-extension_e2e.sh   # real Pi 1.x, hooks and cairn store; scripted model, no account needed
tools/pi-extension_smoke.sh # live: model request in a throwaway trusted project
```

The `_test.sh` feeds simulated Pi events through the actual TypeScript handler and checks both
block and fail-open paths, priming, compaction refresh and settled notice; it also runs in the
fresh install in `selftest.sh`. The separate live smoke copies **this checkout's** adapter and
pretool guard into a throwaway repo (so a stale installed copy cannot pass by testing source),
replaces its prime and stop hooks with no-op fixtures, puts a harmless `pkill` stub on PATH and
invokes the **real Pi CLI** with `--approve`. It checks the JSON event stream for a blocked model Bash call
and refuses to pass if the stub runs. It sends one short prompt to your configured provider and
needs model authentication and `timeout`; if the model never calls Bash, it reports
**INCONCLUSIVE**, not a pass. The smoke does **not** trust your actual working project or touch
its store; inspect its extension before ever trusting it in your real repo.

**Limits:** Pi only intercepts calls through the events above. `pi.exec()` from *other extensions*
bypasses `tool_call`; custom tools, tools other than `bash`, and constructed shell/alias commands
are not comprehensively checked. This is an accident guard, **not a sandbox**. Git pre-commit
hooks remain the harness-independent enforcement layer for committed artifacts; they work only
if `core.hooksPath` is wired on that clone. A copied `.pi/extensions/` file, a trusted project,
or an installed `pi` binary alone does not prove the tool-call handler fired.

Use `install.sh --with-pi --upgrade <repo>` to replace an unedited older adapter. By default,
or if you edited it, the adapter is **kept** and the new version lands as `.new`. Unrelated
`.pi/extensions/` files and Pi settings are not modified. There is no global install and no
change to project-trust settings. Re-run the adapter suite and a real smoke after an upgrade.
