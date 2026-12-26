#!/usr/bin/env bash
# Two clones of one repo, the git hooks this pipeline ships, a real cairn and real pulls: does the
# work of both arrive, and does an abort leave the store alone? The other suites stub cairn or git, and
# that is how a lockout between the pre-commit check and `cairn sync` got past them (workspace-d3ct.1).
# Needs cairn 0.13.0 (`cairn merge --staged`); with an older one it says so and passes.
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
if ! cairn merge --help 2>/dev/null | grep -q -- --staged; then
  echo "  SKIP  this cairn has no \`cairn merge --staged\` (0.13.0): nothing was tested"
  echo "RESULT: 0 passed, 0 failed"; exit 0
fi
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_EDITOR=true
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
unset BEADS_DIR CAIRN_DIR
pass=0; fail=0
chk() { if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1));
        else printf '  FAIL  %s (got %s, want %s)\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

state()  { cairn sync --status 2>/dev/null | cut -d: -f1; }
has()    { cairn list --all --limit 0 2>/dev/null | grep -c -- "$1" | tr -d ' '; }
save()   { tools/refresh-beads-exports.sh >/dev/null 2>&1; git add .cairn code; git commit -q -m "$1" >/dev/null 2>&1; }
pull()   { case $1 in rebase) git pull -q --rebase origin main;; merge) git pull -q --no-rebase origin main;;
             cherry-pick) git fetch -q origin && git cherry-pick origin/main;; esac >/dev/null 2>&1; }
goes()   { git "$1" --continue >"$T/out" 2>&1; echo $?; }

# Two clones: a wrote to the store and to `code` and pushed; b wrote to `code`, and with $1=both to the
# store as well. Leaves us in b.
clones() {
  cd "$T" && rm -rf o.git a b && git init -q --bare -b main o.git && git clone -q o.git a 2>/dev/null && cd a || exit 1
  mkdir -p tools .beads-hooks && cp "$HERE/tools/refresh-beads-exports.sh" tools/ && cp "$HERE"/.beads-hooks/* .beads-hooks/
  git config core.hooksPath .beads-hooks; export BEADS_ACTOR=alice
  cairn init -p t -q >/dev/null; cairn create -q --title shared; echo 0 > code; git add tools .beads-hooks; save base
  git push -q origin main 2>/dev/null; git clone -q "$T/o.git" "$T/b" 2>/dev/null
  cairn create -q --title from-a; echo a > code; save a; git push -q origin main 2>/dev/null
  cd "$T/b" || exit 1; git config core.hooksPath .beads-hooks; export BEADS_ACTOR=bob; cairn sync >/dev/null 2>&1
  [ "$1" = both ] && cairn create -q --title from-b
  echo b > code; save b
}

for op in merge rebase cherry-pick; do
  echo "### $op: one clone wrote to the store, both changed the same code"
  clones one; pull $op
  chk "$op stops on the code"                       "$(git ls-files -u | cut -f2 | sort -u | tr '\n' ' ')" "code "
  git $op --abort
  chk "  abort: the store is as it was"             "$(state) $(has from-a)" "equal 0"
  pull $op; echo both > code; git add code
  chk "  resolved: --continue goes through"         "$(goes $op)" 0
  cairn sync >/dev/null 2>&1
  chk "  the store has the other clone's work"      "$(state) $(has from-a)" "equal 1"
done

for op in merge rebase; do
  echo "### $op: both clones wrote to the store and changed the same code"
  clones both; pull $op
  git $op --abort
  chk "$op: abort: the store is as it was"          "$(state) $(has from-a) $(has from-b)" "equal 0 1"
  pull $op; cairn merge >/dev/null 2>&1
  chk "  cairn merge joins the files"               "$? $(git ls-files -u | cut -f2 | sort -u | tr '\n' ' ')" "0 code "
  echo both > code; git add code
  cp .cairn/memories.jsonl "$T/keep"; echo '{}' >> .cairn/memories.jsonl; git add .cairn
  git commit -q -m tampered >/dev/null 2>&1
  chk "  files changed after it: refused"           "$?" 1
  cp "$T/keep" .cairn/memories.jsonl; git add .cairn
  chk "  --continue goes through"                   "$(goes $op)" 0
  cairn sync >/dev/null 2>&1
  chk "  the store has both clones' work"           "$(state) $(has from-a) $(has from-b)" "equal 1 1"
  git push -q origin main 2>/dev/null; cd "$T/a" && git pull -q --no-rebase origin main >/dev/null 2>&1
  chk "  the other clone's pull syncs it"           "$(state) $(has from-a) $(has from-b)" "equal 1 1"
  chk "  and both export the same history"          "$(cairn export --events | cksum)" "$(cd "$T/b" && cairn export --events | cksum)"
done

echo "### a rebase without conflicts brings the store up by itself (post-rewrite)"
clones one; git reset -q --hard HEAD~1; echo x > other; git add other; git commit -q -m other >/dev/null 2>&1; pull rebase
chk "pulled and synced"                             "$(state) $(has from-a)" "equal 1"

echo
printf 'RESULT: %d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
