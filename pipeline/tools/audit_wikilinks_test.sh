#!/usr/bin/env bash
# Acceptance suite for .claude/skills/memory-curate/audit_wikilinks.py.
#
# WHY IT EXISTS
# The script shipped with `ISSUE_PREFIX = 'WS'` -- the prefix of the workspace it was written in.
# In any other store, every [[<prefix>-id]] issue reference read as a dangling memory link, and
# --apply rewrote each one to "<id> (memory pruned)". A skill that mutates the memory store needs
# a suite that tries to make it do the wrong thing; this one did not have one.
#
# Hermetic: a throwaway git repo whose .cairn/config.json names the prefix, and a stub `cairn` on
# PATH that answers `memories --json` and records `remember`. The last case runs the real cairn,
# where there is one, for the bodies a Windows shell would rewrite on the way.
set -uo pipefail
SCRIPT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)/.claude/skills/memory-curate/audit_wikilinks.py
[ -f "$SCRIPT" ] || { echo "missing: $SCRIPT" >&2; exit 2; }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
pass=0; fail=0
chk() { if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1));
        else printf '  FAIL  %s (got %s, want %s)\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

R=$T/repo; mkdir -p "$T/bin" "$R/.cairn"; git -C "$R" init -q
cat > "$T/bin/cairn" <<STUB
#!/usr/bin/env bash
case "\$1 \$2" in
  "memories --json")
    alpha='see [[AB-1a2b]] and [[gone-key]] and [[beta]]'
    [ -e "$T/stored" ] && alpha=\$(cat "$T/stored")
    printf '{"schema_version":1,"alpha":"%s","beta":"plain"}\n' "\$alpha" ;;
  "remember --key") printf '%s\n' "\$5" >> "$T/remembered"
    printf '%s' "\${STUB_MANGLE:-}\$5" > "$T/stored" ;;
  *) exit 0 ;;
esac
STUB
chmod +x "$T/bin/cairn"
config() { printf '%s\n' "$1" > "$R/.cairn/config.json"; }
run() { (cd "$R" && PATH="$T/bin:$PATH" python3 "$SCRIPT" "$@") 2>"$T/err"; }

echo "### the prefix comes from the store (.cairn/config.json), and issue links under it are left alone"
config '{"prefix": "ab"}'
out=$(run); rc=$?
chk "dry run exits 0"                          "$rc" 0
chk "AB-1a2b is NOT touched (prefixes match without case)" "$(grep -c 'AB-1a2b' <<<"$out")" 0
chk "gone-key IS de-linked"                    "$(grep -c 'delink gone-key' <<<"$out")" 1
chk "beta (exists) is not touched"             "$(grep -c 'beta' <<<"$out")" 0
chk "nothing written on a dry run"             "$([ -e "$T/remembered" ] && echo written || echo no)" no
config '{"prefix": "zz", "issue_prefixes": ["ab"]}'
chk "a prefix in issue_prefixes counts too"    "$(run | grep -c 'AB-1a2b')" 0

echo "### the SAME store under a different prefix: what used to happen with the constant"
config '{"prefix": "zz"}'                      # the store's prefix is zz; AB-1a2b is now a dangling link
out=$(run)
chk "AB-1a2b is de-linked when the store's prefix is not AB" "$(grep -c 'delink AB-1a2b' <<<"$out")" 1

echo "### no prefix -> refuse, do not guess"
rm -f "$R/.cairn/config.json"
run >/dev/null; rc=$?
chk "no config.json: exits non-zero"           "$([ "$rc" -ne 0 ] && echo nonzero || echo zero)" nonzero
chk "  says it is refusing to guess"           "$(grep -c 'Refusing to guess' "$T/err")" 1
config '{}'
run >/dev/null; rc=$?
chk "a config naming no prefix: exits non-zero" "$([ "$rc" -ne 0 ] && echo nonzero || echo zero)" nonzero
chk "  says it is refusing to guess"           "$(grep -c 'refusing to guess' "$T/err")" 1

echo "### --apply writes exactly the planned edits"
config '{"prefix": "ab"}'; rm -f "$T/remembered"
run --apply >/dev/null; rc=$?
chk "apply exits 0"                            "$rc" 0
chk "one memory rewritten"                     "$(wc -l < "$T/remembered" | tr -d ' ')" 1
chk "the rewrite keeps the issue link and prunes the dead one" \
    "$(grep -c '\[\[AB-1a2b\]\].*gone-key (memory pruned)' "$T/remembered")" 1

echo "### lineage: a supersedes:: link to a deleted memory is a record, not a dangling link"
printf '%s' 'new. supersedes::[[old-key]] refines::[[gone-key]] and `[[gone-key]]` and [[old-key]] [[x (memory pruned)]]' > "$T/stored"
rm -f "$T/remembered"
out=$(run --apply)
chk "says how many it kept"                    "$(grep -c '^1 supersedes:: link(s) .*kept' <<<"$out")" 1
chk "kept; other links to missing keys pruned; inline code and non-links as they were" "$(cat "$T/remembered")" \
    'new. supersedes::[[old-key]] refines::gone-key (memory pruned) and `[[gone-key]]` and old-key (memory pruned) [[x (memory pruned)]]'
rm -f "$T/remembered"
out=$(run --apply)
chk "a second run changes nothing"             "$(grep -c '^0 memories to edit' <<<"$out")/$([ -e "$T/remembered" ] && echo written || echo no)" "1/no"
printf '%s' 'supersedes::[[old-key]]' > "$T/stored"
sed "s/^REPOINT = {}/REPOINT = {'old-key': ('beta', 'test')}/" "$SCRIPT" > "$T/mapped.py"
chk "an explicit REPOINT entry still applies"  "$(SCRIPT=$T/mapped.py run | grep -c 'REPOINT old-key -> beta')" 1

echo "### a store that keeps something else than was sent: stop, and say so"
rm -f "$T/stored"
out=$(STUB_MANGLE=x run --apply); rc=$?
chk "exits 1"                                  "$rc" 1
chk "  names the memory and where the old body is" "$(grep -c 'FAILED alpha: .*cairn history --memory alpha' <<<"$out")" 1

echo "### the real cairn: bodies reach the store as written"
if command -v cairn >/dev/null 2>&1; then
  export BEADS_ACTOR=tester
  Q=$T/real; mkdir -p "$Q"; git -C "$Q" init -q; (cd "$Q" && cairn init -p proj >/dev/null 2>&1)
  # seeded from Python through the exported environment, not as shell arguments
  cat > "$T/bodies.py" <<'PY'
import json, sys
B = {"a-path": "/usr/bin/foo runs it; [[gone]]", "b-assign": "key=/usr/bin/foo [[gone]]",
     "c-quotes": '"/etc/p" and \\"z\\" C:\\d\\ [[gone]]', "d-lines": "é — *\n/usr/lib [[gone]]\n"}
if sys.argv[1] == "seed":
    rows = [{"_type": "memory", "key": k, "value": v} for k, v in B.items()]
    open(sys.argv[2], "w", encoding="utf-8", newline="\n").write(
        "".join(json.dumps(r) + "\n" for r in rows))
else:
    got = json.load(open(sys.argv[2], encoding="utf-8"))
    print(sum(got.get(k) == v.replace("[[gone]]", "gone (memory pruned)") for k, v in B.items()))
PY
  python3 "$T/bodies.py" seed "$T/seed.jsonl"
  rm -rf "$Q/.cairn"; (cd "$Q" && cairn init -p proj --from "$T/seed.jsonl" >/dev/null 2>"$T/err")
  (cd "$Q" && python3 "$SCRIPT" --apply) >"$T/out" 2>>"$T/err"; rc=$?
  chk "apply exits 0"                          "$rc" 0
  (cd "$Q" && cairn memories --json) > "$T/got.json"
  chk "all 4 bodies are exactly as planned"    "$(python3 "$T/bodies.py" check "$T/got.json" | tr -d '\r')" 4
  [ "$rc" -eq 0 ] || cat "$T/err" "$T/out" >&2
else
  echo "  SKIP  no cairn on PATH"
fi

echo
printf 'RESULT: %d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
