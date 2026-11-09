# Concurrent sessions against one cairn store

**This document is OPTIONAL and environment-dependent.** It applies only if more than one agent
session may run against this repo at once. If you work one session at a time, none of it is
needed — install it with `install.sh --with-concurrent`, or skip it.

"Peer" below means another agent session on this store — the harness's own word for a session
it can message — not a foreign-lab peer reviewer; peer-review tooling that sits beside this
pipeline uses the same word for a different thing, which is why the install flag is no longer
`--with-peer`.

Nothing else in the pipeline assumes concurrent sessions. (Until 0.2.0 one piece always shipped:
the `flock` in `tools/dolt-guard.sh`, which stopped two shells racing to start the old tracker's
Dolt server. cairn has no server, so there is nothing to race.)

## The SET-not-append trap becomes a race

**Several agent sessions can run against one cairn store at once.** That is *safe at the storage
layer* and needs no coordination: the store is one SQLite database (`.cairn/cairn.db`, WAL mode),
and each write is one `BEGIN IMMEDIATE` transaction, so writes from separate processes queue
rather than interleave. Measured on scratch stores (cairn 0.4.0): 8 parallel `cairn remember` on
distinct keys, 10 and then 200 parallel `cairn note` on one issue, 6 parallel `cairn create`, 2
parallel `cairn update` of different fields on one issue — everything landed, no error, `cairn
check` clean. The queue has a limit: a writer still waiting after 5 s exits 2 with `database is
locked` and writes nothing. That failure is loud, so run the write again. A second working tree
made with `tools/new-worktree.sh` shares the same database through `.cairn/redirect`.

**What concurrency changes is the SET rule, not the database.** Because `cairn remember --key X`
and `cairn update --<field>` REPLACE rather than append, a second session can overwrite between
your read and your write: you `cairn recall`, they rewrite, you write back your stale-plus-edit
body, and their change is gone. `cairn show` / `cairn memories` display only what survived, so it
looks like one clean write (measured: two parallel `cairn remember` on one key, one survivor, both
exit 0). `cairn history --memory X` still holds the lost body, but nothing tells you to look.
Within a single session this is a mistake you can avoid by reading first; across sessions it is a
genuine race with no error message.

Practice, in descending order of value:

1. **Partition by scope, not by lock.** Sessions working disjoint issues and disjoint memory keys
   cannot collide, and this is what actually keeps the store safe day to day. Before a session
   starts, know which area it owns. Issues are enforced: `--claim` is compare-and-swap on the
   assignee, per session where `BEADS_ACTOR` is exported. Memory keys are not.
2. **`cairn recall <key>` immediately before `cairn remember --key <key>`** — not a recall from
   earlier in the session. Narrow the window rather than trusting a stale read.
3. **`cairn note <id>`** for anything appending to a running record, always.
4. **One working tree per session that edits files.** In one checkout there is no merge: two
   sessions editing one file overwrite each other on disk and git says nothing, and the index is
   shared, so a plain `git commit` sweeps in what the other session staged. Stage named paths and
   commit by pathspec (`git commit -m ... -- <paths>`), or give each session its own tree.

If two sessions may edit the same key, say so in the memory body rather than assuming the other
session will read your mind. **More than one clone** (another machine) is a different case: each
has its own store, git carries the four exports, and `cairn sync` refuses a store whose history
has diverged from them; `cairn merge` (cairn 0.13.0; `cairn sync` after the commit), run during the git merge or rebase, joins
the two clones' writes unless both changed the same thing, which it names and refuses.

## Two decay patterns to look for specifically

- *Negatives evaporate.* A tested-and-failed hypothesis leaves no artifact, so nothing contradicts
  it if the record is lost — it just looks unexplored and gets re-attempted. Record the
  operationalisation, the numbers, the scope limits, and an explicit "do not re-propose".
- *Hedges harden.* Qualifiers get dropped as claims move up into summaries ("dominant **with a real
  but secondary secondary effect**" → "dominant, NOT the other thing"). When correcting, check the
  summary layer *and* the memory key name — a key name is itself a claim.


## Talking to a peer session

If your harness can message other live sessions, the expensive mistake is **broadcasting
repo-specific instructions to sessions that are not in your repo.**

Learned directly: asked to share a change with the other sessions, an agent sent a ~30-line
briefing to all three live peers. Only one plausibly shared the workspace. One replied that it was
in a different repo with its own store, so none of it applied; the others reported the message
as noise.

**The cause was a missing fact, not a judgement slip.** A peer listing typically reports name,
kind, state — **not the peer's working directory or repo.** A session's title is not evidence
either ("Check status" says nothing about where it is). So there was no evidence any peer shared
the workspace, and the broadcast went out as if there were.

What to do instead, cheapest first:

1. **Ask before briefing.** One line — "are you working in `<repo>`?" — costs the peer almost
   nothing. A long briefing to a session on another project costs it context it did not ask for.
2. **Make the message self-scoping in its FIRST line**, which is usually all the recipient sees as
   a preview: *"Only relevant if you are in `<repo>` — ignore otherwise."*
3. **Prefer letting the peer discover it.** A change git carries — a committed symlink, a tracked
   script, an updated `AGENTS.md` — reaches every clone on the next pull with no message at all.
   Ask whether the message is needed before composing it.

### An issue-prefix does not imply a separate store

A peer reasoning "my ids are `ab-*` and yours are `xy-*`, so we cannot collide" has the right
conclusion for the wrong reason. **cairn resolves its store by upward directory discovery, not by
prefix.** What separates two sessions is having separate `.cairn/` stores. A session working
anywhere under a repo hits that repo's store whatever its task is — and the SET-not-append
semantics above turn that into a silent overwrite rather than a visible conflict.

### If a peer edits your working tree

Treat a peer's report as a claim to verify, not a fact. Check `git log` and `git status` yourself
before building on it: a peer that committed your uncommitted work has changed what `HEAD` means
for you, and only your own `git diff HEAD` will tell you whether anything of yours is still
outstanding.
