#!/usr/bin/env python3
"""Repair dangling [[wikilinks]] in the cairn memory store.

REPOINT: only where a successor memory demonstrably carries the same claim.
DE-LINK: everywhere else -- `[[x]]` -> `x (memory pruned)`, preserving the
         historical name while removing the false navigation promise.
KEEP:    `supersedes::[[x]]`. A replaced memory is deleted, so its successor's link to it is
         meant to have no target: it is the record of what replaced what, and `cairn check`
         lists it as lineage. A mistyped one is a `cairn check` error, for a person to fix.
Issue refs ([[ab-1234]]) are a valid cross-namespace pointer and are left alone. The prefix
comes from the store itself (.cairn/config.json: `prefix` and `issue_prefixes`); this script refuses
to run without it.
"""
import json, os, re, subprocess, sys

APPLY = '--apply' in sys.argv
sys.stdout.reconfigure(encoding='utf-8')


def windows_bash():
    """Git Bash's bash on PATH. The ones in System32 and WindowsApps are WSL's launcher."""
    for d in os.environ.get('PATH', '').split(os.pathsep):
        exe = os.path.join(d, 'bash.exe')
        if os.path.isfile(exe) and not re.search(r'[\\/](system32|windowsapps)([\\/]|$)', d, re.I):
            return exe
    sys.exit('audit_wikilinks: no Git Bash on PATH to run cairn with. Run this from Git Bash.')


def cairn(script, **values):
    """Run a cairn command line whose variable parts are "$NAME", passed in the environment.

    A native Windows Python starts only .exe files, so there `cairn`, a script, needs Git Bash;
    and MSYS then rewrites any argument that looks like a path (measured: a body starting
    `/usr/bin/foo` was stored as `C:/Program Files/Git/usr/bin/foo`). MSYS2_ARG_CONV_EXCL
    exempts arguments by prefix; exempting all of them would break the `cairn` wrapper itself."""
    env = {**os.environ, **values}
    if os.name == 'nt':
        heads = [re.split(r'[;\n]', v)[0][:40] for v in values.values()]
        env['MSYS2_ARG_CONV_EXCL'] = ';'.join(h for h in heads if h)
    return subprocess.run([windows_bash() if os.name == 'nt' else 'bash', '-c',
                           'exec cairn ' + script], env=env, capture_output=True, encoding='utf-8')


def memories():
    r = cairn('memories --json')
    if r.returncode != 0:
        sys.exit(f'audit_wikilinks: cairn memories failed: {r.stderr[:300]}')
    found = json.loads(r.stdout)
    found.pop('schema_version', None)
    return found


def issue_prefixes():
    """The issue prefixes of THIS store, or exit. Links to issues are pointers into the issue
    namespace, not dangling memory links, so they are skipped rather than repaired -- and a wrong
    prefix here de-links every issue reference in the store on --apply. This used to be the
    constant 'WS', the prefix of the workspace it was written in; the first other store it was
    run against had a different one. Never guess it. cairn keeps the store's prefix and any
    others its issue ids use in .cairn/config.json, at the checkout's top."""
    top = subprocess.run(['git', 'rev-parse', '--show-toplevel'], capture_output=True, text=True)
    path = (top.stdout.strip() or '.') + '/.cairn/config.json'
    try:
        cfg = json.load(open(path, encoding='utf-8'))
    except (OSError, ValueError) as exc:
        sys.exit(f"audit_wikilinks: cannot read this store's issue prefix from {path} ({exc}). "
                 "Refusing to guess -- a wrong prefix would de-link every [[issue]] reference. "
                 "Run this inside the cairn project.")
    found = [p for p in [cfg.get('prefix'), *(cfg.get('issue_prefixes') or [])] if p]
    if not found:
        sys.exit(f"audit_wikilinks: {path} names no issue prefix; refusing to guess.")
    return tuple(p.lower() + '-' for p in found)


ISSUE_PREFIXES = issue_prefixes()
# cairn's own link grammar (cairn/links.py EDGE_RE): what it does not match is not a link.
LINK = re.compile(r'(?:([a-z][a-z-]*)::)?\[\[([A-Za-z0-9][A-Za-z0-9._-]*)\]\]')

# successor verified to carry the cited claim -> (target, evidence)
#
# THIS TABLE IS DELIBERATELY EMPTY. Fill it in for the repair you are actually doing, run
# without --apply to see the plan, then re-run with --apply. Each entry is a claim you have
# CHECKED: that the target memory really does carry what the dangling link promised. Never
# repoint on name similarity -- a link that points somewhere plausible but wrong is worse
# than one that is visibly broken, because nothing will ever flag it again.
#
# Example of the shape:
#   'old-key-that-no-longer-exists':
#       ('successor-key', 'states the same threshold, with the measurement that settled it'),
REPOINT = {}

d = memories()
keys = set(d)


def repair(key, body):
    """(new body, notes, supersedes:: links kept)."""
    notes, kept = [], []

    def one(m):
        written, link = m.group(1), m.group(2)
        rel = f'{written}::' if written else ''
        if link in keys or link.lower().startswith(ISSUE_PREFIXES):
            return m.group(0)
        if len(link) <= 2 or link == 'key':      # cairn's escapes for writing about the notation
            return m.group(0)                    # (cairn/links.py PROSE_TARGETS): not links
        if link in ('wikilink', 'wikilinks'):                     # prose, not a link
            notes.append(f'prose  {link} -> backticks')
            return f'{rel}`{link}`'
        if link in REPOINT and REPOINT[link][0] != key:           # never self-link
            notes.append(f'REPOINT {link} -> {REPOINT[link][0]}')
            return f'{rel}[[{REPOINT[link][0]}]]'
        if written == 'supersedes':
            kept.append(link)
            return m.group(0)
        notes.append(f'delink {link}' + (' [self-ref]' if link in REPOINT else ''))
        return f'{rel}{link} (memory pruned)'

    # link syntax written as inline code (`[[key]]`) is documentation, not a link: left as it is
    parts = re.split(r'(`[^`]*`)', body)
    new = ''.join(part if i % 2 else LINK.sub(one, part) for i, part in enumerate(parts))
    return new, sorted(set(notes)), kept


edits = {}   # key -> (new_body, [notes])
n_kept = 0
for k, v in d.items():
    new, notes, kept = repair(k, v)
    n_kept += len(kept)
    if new != v:
        edits[k] = (new, notes)

if n_kept:
    print(f'{n_kept} supersedes:: link(s) to deleted memories kept as lineage')
print(f'{len(edits)} memories to edit\n')
for k, (_, notes) in sorted(edits.items()):
    print(f'{k}')
    for n in notes:
        print(f'    {n}')

if not APPLY:
    print('\n(dry run — pass --apply to write)')
    sys.exit(0)

for k, (body, _) in sorted(edits.items()):
    r = cairn('remember --key "$AW_KEY" -- "$AW_BODY"', AW_KEY=k, AW_BODY=body)
    if r.returncode != 0:
        print(f'FAILED {k}: {r.stderr[:200]}')
        sys.exit(1)
    if memories().get(k) != body:
        print(f'FAILED {k}: stored text differs from what was sent. Stopped; the old body is in '
              f'`cairn history --memory {k}`')
        sys.exit(1)
print(f'\napplied to {len(edits)} memories')
