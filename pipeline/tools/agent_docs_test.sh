#!/usr/bin/env bash
# agent_docs_test.sh — every path an agent doc points at must exist.
#
# WHY THIS EXISTS
#   AGENTS.md and the skills under .claude/skills/ are the first things an agent reads, and
#   they are almost entirely POINTERS: run this script, read that doc, the guard lives here.
#   A pointer that has rotted is worse than no pointer — the agent goes to the named place,
#   finds nothing, and concludes the thing does not exist. Agents assert "X is not installed"
#   from a check that was merely looking in the wrong place, and then act on it.
#
#   The usual cause is ordinary maintenance: sections get moved out of AGENTS.md into docs/,
#   and the pointers are left behind. This test is the stop for that.
#
# WHAT IT ASSERTS
#   1. CLAUDE.md is still the symlink (delegated to check-agent-docs-linked.sh if present).
#   2. Every repo-relative path cited in AGENTS.md resolves.
#   3. Every path cited in a skill's SKILL.md resolves.
#   4. Every docs/ops/*.md pointer in AGENTS.md resolves.
#   5. Every command named in the Build & Test block exists and is executable.
#   6. AGENTS.md carries no unfilled template placeholder.
#   8. Every path cited in a nested repo's CLAUDE.md resolves (own repo, then root).
#   9. Each nested repo exposes BOTH CLAUDE.md and AGENTS.md as one file.
#   7. NEGATIVE CONTROL: a probe doc citing a missing file must FAIL the path check.
#      Without (7) a checker that silently matches nothing would pass this suite — the exact
#      defect class the repo keeps hitting. See the memory
#      [[checks-narrower-than-what-they-check]].
#
# Exit 0 = all good. Exit 1 = a pointer is broken (fix the doc or restore the file).

set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
ROOT=$(pwd)
PASS=0; FAIL=0
ok()  { printf '  ok   %s\n' "$1"; PASS=$((PASS+1)); }
bad() { printf '  FAIL %s\n     %s\n' "$1" "${2:-}"; FAIL=$((FAIL+1)); }

# Deliberately-absent tokens. Everything else that LOOKS like a repo path must resolve.
# Kept short on purpose: a long allowlist is how a rotted pointer hides.
#
# Tokens that are legitimately absent from a checkout, and so are not pointer rot:
#   MEMORY.md  — named only to say DO NOT create one
#   .cairn/…   — created by `cairn init`, which the installer deliberately leaves to you so the
#                issue prefix is your choice; the database in it is git-ignored
# Add your own here (machine-specific mounts, generated output trees). Keep the list SHORT:
# every entry is a path this test stops checking, and an exemption you cannot justify in one
# line is usually a pointer you should have fixed instead.
ALLOW='^(MEMORY\.md|\.cairn(/.*)?)$'
# Per-repo exemptions and anchors live OUTSIDE this file, in tools/agent_docs_test.conf (sourced
# when present), so the test itself stays identical to the shipped one:
#   ALLOW_EXTRA='word/.*|/mnt/data/.*'      regex alternation appended to the allowlist
#   ROOTS_EXTRA='hpc/ vendor/'               extra top-level dirs that anchor a token as a path
#   NESTED_SKIP='vendored-clone'             nested directories whose agent docs are not yours
#                                            (T7, T8); separated by spaces
# Keep them SHORT, for the reason above.
ALLOW_EXTRA=''; ROOTS_EXTRA=''; NESTED_SKIP=''
[ -f "$ROOT/tools/agent_docs_test.conf" ] && . "$ROOT/tools/agent_docs_test.conf"
[ -z "$ALLOW_EXTRA" ] || ALLOW="^(MEMORY\.md|\.cairn(/.*)?|$ALLOW_EXTRA)\$"
export ROOTS_EXTRA

# Extract backticked path-looking tokens from a markdown file and report unresolved ones.
unresolved() {
  python3 - "$1" "$ALLOW" "${2:-}" <<'PY' | tr -d '\r'   # a native Windows Python ends lines with CR LF
import re, os, sys, glob
path, allow = sys.argv[1], sys.argv[2]
base = sys.argv[3] if len(sys.argv) > 3 and sys.argv[3] else os.getcwd()
s = open(path, encoding="utf-8", errors="replace").read()
root = os.getcwd()
out = []
# Extensions that make a bare `word.word` a file name. Anything else spelled in letters only is a
# file name too if some file under the doc's own directory has that extension (looked up once, when
# first needed); otherwise it is code: `process.exit`, `metadata.type`.
KNOWN = set('''md markdown txt rst pdf html htm css scss svg png jpg jpeg gif webp ico csv tsv json jsonl json5
yaml yml toml ini cfg conf env lock xml sql db sqlite log out err sh bash zsh fish ps bat cmd py pyi ipynb js mjs cjs
jsx ts mts cts tsx vue svelte go rs c h cc cpp hpp java kt swift rb php pl lua r jl ex exs erl hs ml scala clj cs fs
zig nix tf proto graphql patch diff zip tar gz bz2 xz zst whl so dll dylib exe o a service timer socket'''.split())
seen = None
def extensions():
    global seen
    if seen is None:
        seen = set()
        for _, dirnames, filenames in os.walk(base):
            dirnames[:] = [d for d in dirnames if d not in ('.git', '.pixi', 'node_modules')]
            seen.update(n.rsplit('.', 1)[1].lower() for n in filenames if '.' in n[1:])
    return seen
for m in re.finditer(r'`([^`\n]+)`', s):
    t = m.group(1).strip()
    if not re.match(r'^[~./A-Za-z0-9_-][A-Za-z0-9_./~-]*$', t):
        continue
    # A token counts as a path only if it is anchored in this repo or carries a file
    # extension. Without this, prose like `retracted/superseded` and slash-commands like
    # `/schedule` get treated as paths and the test cries wolf until nobody runs it.
    # Directories that anchor a token as a repo path. Add your own top-level dirs here;
    # anything with a file extension is checked regardless of where it sits.
    ROOTS = ('tools/', 'docs/', 'scripts/', '.claude/', '.cairn/', '.beads-hooks/') \
            + tuple(d for d in os.environ.get('ROOTS_EXTRA', '').split() if d.endswith('/'))
    has_ext = re.search(r'\.[A-Za-z0-9]{1,6}$', t) is not None
    # Two shapes that only look like a file name: an issue id (`proj-7m8.18`) and a version (`v0.14.1`).
    if re.fullmatch(r'(?:[A-Za-z][A-Za-z0-9]*-)+[A-Za-z0-9]+(?:\.[0-9]+)+|v?[0-9]+(?:\.[0-9]+)+(?:[a-z]+[0-9]*)?', t):
        continue
    if not (t.startswith(ROOTS) or has_ext):
        continue
    # A bare token with no directory must still look like a real filename. This drops
    # suffix conventions written as prose (`_test.sh`) and bare extensions (`.err`),
    # which are the only two things that survived the anchor test.
    if '/' not in t and not re.match(r'^[A-Za-z0-9][A-Za-z0-9._-]*\.[A-Za-z0-9]{1,6}$', t):
        continue
    if re.match(allow, t):
        continue
    if '...' in t:            # an elided value (`0x0000...0000`), not a path
        continue
    ext = t.rsplit('.', 1)[-1]
    if '/' not in t and ext.isalpha() and ext.lower() not in KNOWN and ext.lower() not in extensions():
        continue
    p = os.path.expanduser(t)
    # Resolve against the doc's own repo FIRST, then the root, because a nested CLAUDE.md
    # legitimately cites root tooling like `tools/sweep.sh`.
    if p.startswith('/'):
        cands = [p]
    else:
        cands = [os.path.join(base, p), os.path.join(root, p)]
    if any(os.path.exists(c.rstrip('/')) for c in cands):
        continue
    # AN ANCHORED PATH MUST RESOLVE EXACTLY. The stem fallbacks below exist for docs that cite
    # an output FAMILY by stem; applied to a token that names a real directory in this repo they
    # are far too loose. Found the expensive way: AGENTS.md cited `.claude/skills/README.md`, the
    # installer did not ship it, and this test stayed green because `find -name "*README.md*"`
    # matched an unrelated README elsewhere in the tree. A guard weaker than the check it gates.
    if '/' in t and t.startswith(ROOTS):
        out.append(t)
        continue
    # A NAME STEM: docs often name a family of outputs by stem (`results.q5`) where the real
    # files carry a suffix or prefix. A glob hit counts.
    if any(glob.glob(c + '*') or glob.glob(os.path.join(os.path.dirname(c), '*' + os.path.basename(c)))
           for c in cands):
        continue
    # Last resort: the stem appears ANYWHERE in a real filename under this repo, e.g. a doc
    # citing `results.q5` for a real results.q5.bed.
    bn = os.path.basename(t.rstrip('/'))
    # os.walk, not `find`: under a native Windows Python the subprocess resolved to another
    # find (System32's), and this fallback then failed every token (Actions windows job, 2026-10-06).
    # TypeScript imports name the compiled file (`durable-write.js`) of a `.ts` source.
    bns = [bn] + ([re.sub(r'js$', 'ts', bn)] if re.search(r'\.[cm]?js$', bn) else [])
    hit = False
    for dirpath, dirnames, filenames in os.walk(base):
        dirnames[:] = [d for d in dirnames if d not in ('.git', '.pixi')]
        if any(b in n for b in bns for n in filenames + dirnames):
            hit = True
            break
    if not hit:
        out.append(t)
print("\n".join(sorted(set(out))))
PY
}

echo "agent-docs conformance"
echo "======================"

# ---- 1 symlink ------------------------------------------------------------
if [ -x tools/check-agent-docs-linked.sh ]; then
  if tools/check-agent-docs-linked.sh >/dev/null 2>&1; then
    ok "T1  CLAUDE.md/AGENTS.md link intact"
  else
    bad "T1  CLAUDE.md/AGENTS.md link intact" "run tools/check-agent-docs-linked.sh"
  fi
else
  [ -L CLAUDE.md ] && ok "T1  CLAUDE.md is a symlink" || bad "T1  CLAUDE.md is a symlink"
fi

# ---- 2 AGENTS.md paths ----------------------------------------------------
U=$(unresolved AGENTS.md)
if [ -z "$U" ]; then ok "T2  every path cited in AGENTS.md resolves"
else bad "T2  every path cited in AGENTS.md resolves" "$(echo "$U" | tr '\n' ' ')"; fi

# ---- 3 skills -------------------------------------------------------------
SKILL_FAIL=""
for sk in .claude/skills/*/SKILL.md; do
  [ -e "$sk" ] || continue
  U=$(unresolved "$sk")
  [ -n "$U" ] && SKILL_FAIL="$SKILL_FAIL $sk:[$(echo "$U" | tr '\n' ' ')]"
done
if [ -z "$SKILL_FAIL" ]; then ok "T3  every path cited in a skill resolves"
else bad "T3  every path cited in a skill resolves" "$SKILL_FAIL"; fi

# ---- 4 docs/ops pointers --------------------------------------------------
MISS=""
for p in $(grep -o 'docs/ops/[A-Za-z0-9._/-]*\.md' AGENTS.md | sort -u); do
  [ -f "$p" ] || MISS="$MISS $p"
done
if [ -z "$MISS" ]; then ok "T4  every docs/ops pointer resolves"
else bad "T4  every docs/ops pointer resolves" "$MISS"; fi

# ---- 5 Build & Test commands ----------------------------------------------
MISS=""
while read -r c; do
  [ -z "$c" ] && continue
  case "$c" in
    tools/*) [ -x "$c" ] || MISS="$MISS $c" ;;
    *)       command -v "$c" >/dev/null 2>&1 || MISS="$MISS $c" ;;
  esac
done < <(awk '/^## Build & Test/,/^## What is in this repo/' AGENTS.md |
         awk '/^```bash/{f=1;next}/^```/{f=0}f{print $1}')
if [ -z "$MISS" ]; then ok "T5  every Build & Test command exists"
else bad "T5  every Build & Test command exists" "$MISS"; fi

# ---- 6 no unfilled placeholders -------------------------------------------
if grep -qE '^_Add .*_$|# npm install' AGENTS.md; then
  bad "T6  no unfilled template placeholder" "$(grep -nE '^_Add .*_$|# npm install' AGENTS.md | head -2)"
else ok "T6  no unfilled template placeholder"; fi

# ---- 7 nested-repo agent docs ---------------------------------------------
# A nested project directory may carry its own CLAUDE.md. Those never load at session start,
# so they are not a payload problem — but they are the FIRST thing an agent reads once it
# enters that subtree, so a rotted pointer there is just as expensive.
skipped() { case " $NESTED_SKIP " in *" $1 "*) return 0 ;; esac; return 1; }
NEST_FAIL=""
for nd in */CLAUDE.md; do
  [ -e "$nd" ] || continue
  d=$(dirname "$nd")
  skipped "$d" && continue
  U=$(unresolved "$nd" "$ROOT/$d")
  [ -n "$U" ] && NEST_FAIL="$NEST_FAIL $nd:[$(echo "$U" | tr '\n' ' ')]"
done
if [ -z "$NEST_FAIL" ]; then ok "T7  every path cited in a nested CLAUDE.md resolves"
else bad "T7  every path cited in a nested CLAUDE.md resolves" "$NEST_FAIL"; fi

# ---- 8 nested repos expose BOTH agent-doc names ---------------------------
# The root keeps AGENTS.md as the real file with CLAUDE.md symlinked to it. The nested
# repos had only CLAUDE.md, so an agent following the AGENTS.md convention found nothing
# on entering that subtree. They now symlink the other way (AGENTS.md -> CLAUDE.md) —
# direction does not matter, both names resolving to ONE file does.
NAME_FAIL=""
for nd in */CLAUDE.md; do
  [ -e "$nd" ] || continue
  d=$(dirname "$nd")
  skipped "$d" && continue
  if [ ! -f "$d/AGENTS.md" ]; then NAME_FAIL="$NAME_FAIL $d(no AGENTS.md)"; continue; fi
  a=$(readlink -f "$d/CLAUDE.md"); b=$(readlink -f "$d/AGENTS.md")
  [ "$a" = "$b" ] || NAME_FAIL="$NAME_FAIL $d(diverged)"
done
if [ -z "$NAME_FAIL" ]; then ok "T8  nested repos: CLAUDE.md and AGENTS.md are one file"
else bad "T8  nested repos: CLAUDE.md and AGENTS.md are one file" "$NAME_FAIL"; fi

# ---- 9 NEGATIVE CONTROL ---------------------------------------------------
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
printf 'See `tools/this_file_does_not_exist_%s.sh` for details.\n' "$$" > "$TMP/probe.md"
if [ -n "$(unresolved "$TMP/probe.md")" ]; then
  ok "T9  negative control: a missing path IS detected"
else
  bad "T9  negative control: a missing path IS detected" \
      "the checker matched nothing — every other result above is meaningless"
fi

# A second negative control, for the loose-fallback bug above: an ANCHORED path whose basename
# exists elsewhere in the tree must STILL be reported missing. `SKILL.md` really does exist under
# .claude/skills/<name>/, so before the fix this probe passed the checker and a broken pointer
# would have shipped.
printf 'See `docs/ops/SKILL.md` for details.\n' > "$TMP/probe2.md"
if [ -n "$(unresolved "$TMP/probe2.md")" ]; then
  ok "T9b negative control: an anchored path is not satisfied by a same-named file elsewhere"
else
  bad "T9b negative control: an anchored path is not satisfied by a same-named file elsewhere" \
      "a missing anchored path resolved against an unrelated file — T2 above cannot be trusted"
fi

# And the opposite: what is not a path must not be reported, or the suite is red for good.
printf 'See `proj-7m8.18` (since `v0.14.1`).\n' > "$TMP/probe3.md"
U=$(unresolved "$TMP/probe3.md")
printf 'See `libmissing%s.so.6`.\n' "$$" > "$TMP/probe4.md"
if [ -z "$U" ] && [ -n "$(unresolved "$TMP/probe4.md")" ]; then ok "T9c an issue id or a version is not taken for a path"
else bad "T9c an issue id or a version is not taken for a path" "$U"; fi

# Code names, elided values and the compiled name of a TypeScript source are not missing files;
# a bare file name with a usual extension, or with one this tree uses, still is.
mkdir -p "$TMP/nest/src"; : > "$TMP/nest/src/durable-write.ts"; : > "$TMP/nest/src/a.zqx"
printf 'Use `process.exit`, `brain.add`, `cfg.brain.path`, `0x0000...0000`, `durable-write.js`.\n' > "$TMP/nest/ok.md"
printf 'See `gone%s.ts`, `gone%s.js`, `gone%s.zqx`, `gone%s.q5`.\n' "$$" "$$" "$$" "$$" > "$TMP/nest/gone.md"
U=$(unresolved "$TMP/nest/ok.md" "$TMP/nest")
N=$(unresolved "$TMP/nest/gone.md" "$TMP/nest" | grep -c "^gone$$\.")
if [ -z "$U" ] && [ "$N" -eq 4 ]; then ok "T9d code names are not taken for paths, missing files still are"
else bad "T9d code names are not taken for paths, missing files still are" "reported: $U; missing files found: $N of 4"; fi

echo "======================"
[ -z "$NESTED_SKIP" ] || echo "not checked (NESTED_SKIP): $NESTED_SKIP"
echo "pass $PASS  fail $FAIL"
[ $FAIL -eq 0 ] || exit 1
