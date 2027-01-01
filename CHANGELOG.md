# Changelog

## v0.2.3 — unreleased

- **The Pi adapter names its session and shows memories when they apply.** Pi's shell had no `BEADS_ACTOR`, so a plain `cairn update <id> --claim` was refused there; each Pi session now has its own. The adapter also runs `bd-cue-hook.sh`, as Claude Code's settings do: related work when a prompt names an issue or a command claims one, and `when-running::` / `when-editing::` memories with the result of the command or edit. New opt-in `tools/pi-extension_e2e.sh` checks both in a real Pi 1.x with a scripted model.
- **`install.sh --upgrade`** replaces unedited older copies and removes the leftover `.new` beside each one it replaces, if that too matches a version shipped at the same path. A plain install still offers `.new`; `DIFFERS` now distinguishes older copies from local edits, which are kept either way. `shipped.sha256` covers the branch's history, so upgrades work from a release archive too. A copy that git turned into CR LF as a whole still counts as unedited.
- **The installer names two more things that would go unnoticed**: ignore rules that keep the store's files out of git (cairn before 0.7.0 wrote such a `.cairn/.gitignore`), and old hooks that call bd themselves.
- **`agent_docs_test.sh`** no longer takes an issue id (`proj-7m8.18`) or a version for a path, nor a code name (`process.exit`), an elided value or the `.js` name of a `.ts` source, and `NESTED_SKIP` in `tools/agent_docs_test.conf` names nested clones whose docs are not yours. **`sweep_test.sh`** reports how much of the installed tree `rg` sees at the root and no longer fails on it.
- **cairn 0.10.0**, which follows bd 1.4: taking over another session's live claim now needs `--force`. The pre-run hook's message and the AGENTS.md template say so. The minimum stays 0.7.0; before 0.10.0 `update` has no `--force`, so leave it out there.
- **CI and the container** are pinned to the same cairn commit again (now `cb9f133`, 0.16.0); the container had stayed on v0.7.0. With 0.13.0, `cairn sync` could not bring an existing store up to date on native Windows (it renamed the open database), and `tools/two-clones_test.sh` failed there; 0.13.1 writes the new content into the same file. 0.14.0 reads a checkout with CRLF files, no longer hangs on a history file cut short while it is read, and starts faster (`cairn cue`, which the cue hook runs before each command, about 40 ms instead of 59).
- **`.claude/bd-cue-hook.sh` works on Windows.** It had printed nothing there since v0.2.2: a native Windows Python starts only `.exe` files, so every `cairn` call failed, silently by design. It now goes through Git Bash by full path, and prints UTF-8 with bare LF. Its test strips the CR a native Python or jq adds.
- **`audit_wikilinks.py` (memory-curate) works on Windows**, for the same reason, and passes memory bodies so that Git Bash does not rewrite path-like text in them. After each write it reads the memory back and stops if the text differs. Its suite now runs on Windows instead of skipping.
- **`audit_wikilinks.py` keeps `supersedes::` links to deleted memories.** They are the record of what replaced what, which cairn lists as lineage since 0.8.3; `--apply` used to erase them. It also uses cairn's own link pattern now, and leaves inline code alone when the same link appears outside it.
- **`.claude/bd-cue-hook.sh` also runs before Bash commands and file edits.** A memory whose body says it applies (`when-running::` or `when-editing::`, cairn 0.11.0) is put in front of the agent at that moment, in full up to 900 characters, once per session. It never blocks or approves. In a small live trial with the same memory in every store, an agent told to look memories up used the lesson in 0 of 10 runs with Haiku 5.5 and 4 of 4 with Sonnet 5.6; handed it by the hook, in 6 of 6 and 4 of 4. Silent with an older cairn.
- **`tools/refresh-beads-exports.sh --cached` accepts files a git merge, rebase or cherry-pick accounts for** (cairn 0.13.0): what `cairn merge` joined, or the other clone's files as git took them while it stopped on a code conflict. Such files are ahead of the store until the commit, so they cannot be compared with it; the check asks `cairn merge --staged`. Anything else in a merge is compared as before, except that the two sides' history lines may be in another order. Older cairns answer no. The docs no longer say there is no merge of two clones' writes.
- **New git hook `post-rewrite`:** `cairn sync` after a rebase. cairn 0.13.0 no longer syncs while a rebase is under way, because an abort left the other clone's writes in the store.
- **Install these hooks before cairn 0.13.0.** With it, the hooks of v0.2.2 block a merge that stopped on a code conflict and brought store files. These hooks work with older cairns.
- **New suite `tools/two-clones_test.sh`:** two clones, the shipped git hooks, a real cairn, real pulls and aborts. It skips with a cairn older than 0.13.0.

## v0.2.2 — 2026-11-09

- **New hook, `.claude/bd-cue-hook.sh`:**
  - **When it runs:** on UserPromptSubmit, when the prompt names an issue (a full id, or a bare suffix such as `zd8s` that is an issue in the store), and on PostToolUse, after a `cairn update <id> --claim` / `--status in_progress` or a `cairn ready --claim`.
  - **What it prints:** pointers to the earlier issues and the memories `cairn search` ranks highest for that issue's title and description. At most 3 of each, one line each, once per issue per session.
  - **What it leaves out:** hot-tier memories, because their bodies are already in context.
  - **Why pointers rather than memory bodies:** measured on the home workspace store, no score threshold separated relevant hits from irrelevant ones (top-3 precision 30%), so a wrong hit has to stay cheap.
  - **The measurement:** the memories loaded at session start held one the issue needed for 19% of issues; `cairn search` on the issue's text put one in its top 10 for 75%, and in its top 3 for 63% (cairn workspace-d3ct).
  - **Off switch and failure behaviour:** `BD_CUE=0` turns it off. It prints nothing with a cairn older than 0.8.0. Claude Code only; the Pi adapter does not run it.
- **AGENTS.md template:** lists `cairn search` and `cairn check --stale` (cairn 0.8.0).
- **CI:** cairn is pinned to v0.8.0's commit (`61f20a4`).
- **`tools/hook_portability_test.sh`:** checks that every pipeline hook command resolves the root, whatever their number; it had counted exactly four.

## v0.2.1 — 2026-11-08

- **macOS:** the export history check (`tools/refresh-beads-exports.sh`) refused every valid append there, so every commit was blocked. It now compares with `head -c | cmp` instead of `cmp -s -n`.
- **Tests:**
  - four cases that assumed GNU tools or POSIX path spellings now pass on macOS and under Git Bash;
  - the self-test passes 218/0 on Ubuntu, macOS and Windows in CI. macOS had been failing since 2026-10-20.

## v0.2.0 — 2026-11-08

**The store is [cairn](https://github.com/scgoetsch/cairn) (0.7.0 or later), and only cairn. This
release does not read bd.** Do not re-run the installer on a checkout whose store is still bd's
before the store has moved: the installer refuses one that has a live bd store and no writable
cairn store, and the move is the numbered sequence in the README ("Moving a repo off bd"). A
green install is not a migrated store. `v0.1.0` stays where it is as the bd release. The version
is a minor bump because the interface is not stable yet: the hook names and the migration path
are expected to change again (renames; a migration verb in cairn).

### What breaks, for a bd user who pulls this and re-runs `install.sh`

- The install requires `cairn` on PATH; `bd`, `dolt` and `bd-memgraph` are no longer used.
- A store that is still bd's is refused, and nothing is installed, until it has moved.
- The session hooks, git hooks and tools read cairn only. A `.claude/store-cli` is ignored, and a
  bd-era hook you edited is kept with ours beside it as `.new`; until you adopt it, it can still
  run bd (the installer names each such file).
- `bd dolt push` is gone from session completion. Two machines share the store through git (the
  four files in `.cairn/`) and `cairn sync`; two clones that both wrote are refused, with no
  merge.
- The ~/.bashrc dolt-guard block is removed (only the one for the target repo); `--no-shell`
  does nothing and is accepted with a note.
- CI installs cairn instead of bd; the no-bd job and the bd version input are gone.
- There is no switch back inside the pipeline: rolling back is checking out `v0.1.0` and bd's
  store, which the move leaves on disk.

### Changed

- **Session hooks, cairn only** (`bd-prime-hook.sh`, `bd-prerun-hook.sh`, `bd-stop-hook.sh`,
  names kept this release). Gone: the `.claude/store-cli` switch, every bd branch, the
  frozen-store gate and its `# frozen-store-ok` escape, the bd-to-cairn verb map, and the session
  start's check of the store-cli tools. Kept: the bare `pkill`/`killall` gate, the keyless and
  handoff-shaped `cairn remember` gate, the untracked-scripts gate, per-session claim recording,
  the stop reminder, the prime budget, hot tier, key index and the `BEADS_ACTOR` export. The prime
  hook runs `cairn sync` first, and says at the top of the payload (fallbacks included) when
  cairn is not on PATH or the repo has no `.cairn/` yet. No typed-`bd` guard: bd run in the repo
  is the user's own tool, and makes a store cairn never reads.
- **Git hooks.** `pre-commit`: `cairn check` when `.cairn/` exists (marker `store check`), the
  agent-cache path guard, the agent-docs guard, the export freshness guard; no bd block.
  `post-merge` and `post-checkout`: `cairn sync` where `.cairn/` exists, never failing git.
- **The installer** requires cairn ≥ 0.7.0 (`cairn --version`) and refuses to run without
  python3; refuses a live bd store with no writable cairn store (in install, `--check` and
  `--dry-run`), also from a linked worktree whose main checkout has one; writes a worktree's
  `.cairn/redirect` to the main checkout's store before anything can run `cairn sync` there; and,
  in a repo that had bd:
  removes bd's `BEGIN/END BEADS INTEGRATION` blocks **in place** from every hook in
  `.beads-hooks/` (a hook left with only comments is replaced by ours or removed; markers out of
  pairs leave the file untouched and are named, as for the `~/.bashrc` block); removes hook
  entries that run bd from `.claude/settings.json`, `.claude/settings.local.json`,
  `.codex/hooks.json` and `.cursor/hooks.json`; removes the dolt-guard block from `~/.bashrc` only
  when it sources this repo's guard; names a harness file that does not parse but names a bd
  command as a problem, without editing it; names bd-era files it no longer ships (only once no
  bd-era hook is live: removing `.claude/store-cli` first would turn bd back on) and the old tracker's
  exports left in `.beads/` (cairn refuses exports split between `.beads/` and `.cairn/`); writes
  `.cairn/redirect` in sibling worktrees that have neither a redirect nor a store. Every file it
  edits is backed up under `<git common dir>/beads-agent-pipeline-backup/<timestamp>/`
  (`~/.bashrc` beside itself). The settings merge replaces the pipeline's own 0.1 hook groups
  instead of adding the new ones beside them. Next steps print `cairn init -p <PREFIX>`, the
  export refresh and the first commit of `.cairn/`.
- **Tools upstreamed from the workspace this came from, cairn only:**
  `tools/refresh-beads-exports.sh` (the four tracked files in `.cairn/`: current, stale, could not
  run; refuses a store that is behind or diverged from them, or a history that is not an append;
  writes a missing file even when empty, so a fresh store's first commit carries all four) and
  `tools/new-worktree.sh` (a second working tree that shares the store through `.cairn/redirect`),
  each with its suite.
- **Skills and the curation gate.** `memory-curate` is cairn-native; `audit_wikilinks.py` reads
  the issue prefix from `.cairn/config.json`; `triage` uses cairn's verbs; the curation gate
  counts `.cairn/memories.jsonl`.
- **Agent docs.** The `AGENTS.md` template is cairn-native (the store and its tracked exports,
  session identity, the issue tracker), with no managed block. `check-agent-docs-linked.sh` keeps
  the symlink and pointer-file checks and names an old `BEGIN BEADS INTEGRATION` block instead of
  measuring it; `agent_docs_test.sh` allows `.cairn/`.
- **Pi adapter** no longer calls the dolt guard at session start.
- **docs/ops/**: the store halves are rewritten for cairn (concurrency on a SQLite store, the
  graph cairn keeps, what fires where); the defect catalogue keeps its history.
- **The self-test** proves a cairn-only install (no hook runs `bd hooks run`, carries a BEGIN
  BEADS block or reads `.claude/store-cli`), the refusal, the in-place removal on a bd-era
  fixture, and hides cairn from PATH for the required-command branch. CI and the container image
  install cairn from github.com/scgoetsch/cairn at a pinned commit, the one cairn's tag v0.7.0 names.

### Removed

`tools/dolt-guard.sh`, `tools/store-cli-git-hooks.sh`, `tools/store-cli-harness-hooks.sh` (each
with its test), `tools/pre-commit-store-cli_test.sh`, the `~/.bashrc` block, the bd-memgraph
pre-commit stanza and optional dependency, the memgraph-ledger check, and the bd sections of the
README and the root runbook.

### Also since v0.1.0, and still true

The work between 0.1.0 and the move, condensed; the full record of each is in git history.

- Sessions get an identity in the store's audit trail: `BEADS_ACTOR=<git user.name>/claude/<8>`
  through `CLAUDE_ENV_FILE`, and `--claim` is compare-and-swap on it. A claim the session record
  missed (an id in a variable, `ready --claim`) still counts when the assignee is the session's
  own session-scoped actor; in-progress listings pass `--limit 0`.
- The stop reminder and the scripts gate are session-scoped (Claude Code's Stop and Pi's
  `agent_settled` fire every turn); the reminder speaks only when the set changes.
- The SessionStart hook fits the host: `BD_PRIME_BUDGET` (default 10,000 bytes), omitted hot
  bodies named, an index too large for the budget replaced by one INDEX OMITTED line, every
  fallback named on its first line.
- Site checks: a check that exits nonzero without output, one killed at the bound, and one without
  its executable bit are each named, never read as health. The memory curation gate ships as the
  first site check.
- PreToolUse tokenizes literal commands, unwraps common wrappers, drops data heredocs, and judges
  text it cannot tokenize line by line instead of failing open.
- `--with-peer` is `--with-concurrent` (the old spelling is accepted with a note). `--with-pi`
  installs an opt-in, trusted project-local Pi adapter that reuses the hook scripts.
- The self-test runs in GitHub Actions on ubuntu, macos and windows, and on a clean Ubuntu in
  Docker; the causes the matrix found (BSD `wc` padding, two spellings of one directory, GNU-only
  `date` flags, the CR LF a native Windows Python and jq append, a Git Bash `ln -s` that copies,
  binaries that lose their DLLs) are fixed. `CLAUDE.md` works on a filesystem without symlinks as
  git's own pointer file, staged as a link.
- Git-layer guards inspect the index, not the working copy; the settings merge preserves user
  hooks on shared events and in mixed groups; worktrees and submodules install with their own
  config; sweep discovery is unlimited by default.

## v0.1.0 — 2026-09-22

First release. Session machinery for coding agents around `bd`: a SessionStart hook that replaces
the raw `bd prime` dump with rules, context, a hot tier and a key-only index; a PreToolUse guard
(bare `pkill`/`killall`, `bd remember` as session state, untracked `scripts/` runs); git-layer
guards for agent-cache paths and the `CLAUDE.md` → `AGENTS.md` symlink; a corpus sweep with a
positive control per repo; an `AGENTS.md` template; an installer that never overwrites your
content; a self-test that installs into throwaway repos and proves every guard through
`git commit`; and an agent runbook (`AGENTS.md` at the repo root) for a fresh box.

**Tested on:** Ubuntu 26.04 / bash 5 / GNU coreutils, with bd 1.1.2 and 1.3.0, Claude Code
2.1.278. macOS and Windows/WSL are untested; the bash-4-only and GNU-only constructs that were
found have been replaced, but nobody has run it there.

**Found and fixed by running the runbook on a fresh box** (2026-09-21..22), each with a test that
fails against the previous code:

- The git-layer guards were installed but never wired without `bd` on the box.
- `dolt` was listed as required; nothing calls it. The self-test failed on the origin machine.
- With bd 1.3.0: every commit was blocked by a stale pattern in the symlink guard; the shell guard
  cried wolf in every shell on an embedded store; the installer fought bd over `core.hooksPath`,
  its pre-commit stanza and `settings.json`.
- The cache-path guard rejected the pipeline's own template and its own suite.
- The SessionStart hook silently fell back to the full dump on an empty hot list (how it ships),
  on an empty store, and used fixed scratch paths under `/tmp`.
- `memory-curate`'s link repair shipped with the author's issue prefix hardcoded; it now reads
  the store's.
- The `pkill` allowlist was judged over the whole command line; an admitted `bd remember` skipped
  the `scripts/` gate; `/root/` was not a home the cache-path regex knew.
- Documentation an agent obeys contradicted the code in six places.

**Known limitations, tracked:**

- No upgrade path: a changed tool reaches an installed project as `tools/<name>.new` to adopt by
  hand.
- One project per `~/.bashrc` for the shell guard.
- The pipeline repository does not run its own git-layer guards on its own commits.
