#!/usr/bin/env python3
"""Generate shipped.sha256 from this branch and the payload about to ship."""
import argparse
import hashlib
import io
import os
from pathlib import Path
import subprocess
import sys


# These are rendered, linked, merged or stamped, never upgraded as ordinary copies.
# An empty memory-hot.txt is a setting ("index only"), not an old copy of ours.
SPECIAL = {"AGENTS.md", "CLAUDE.md", ".claude/settings.json", ".claude/memory-curation.txt",
           ".claude/memory-hot.txt"}
MANIFEST = Path("shipped.sha256")


def git(*args, data=None):
    return subprocess.check_output(["git", *args], input=data)


def history(paths):
    # The new blob of each change, including the root, both sides of merges and
    # merge resolutions. A rename ships the bytes at a NEW path, not its history.
    # While a merge waits for its commit, the other side is only in MERGE_HEAD.
    merging = subprocess.run(["git", "rev-parse", "--verify", "-q", "MERGE_HEAD"],
                             stdout=subprocess.PIPE).stdout.decode().split()
    changes = git("log", "--full-history", "-m", "--root", "--raw", "--no-renames",
                  "--no-abbrev", "--format=", "-z", "HEAD", *merging, "--", "pipeline/")
    fields = iter(changes.split(b"\0"))
    blobs = {}
    for meta in fields:
        if not meta:
            continue
        _, mode, _, oid, _ = meta.split()
        rel = next(fields).decode("utf-8").removeprefix("pipeline/")
        if mode.startswith(b"100") and rel in paths:
            blobs.setdefault(oid, set()).add(rel)

    # One git process, not one per revision. Hash the raw bytes, independent of
    # git's object format and of any filters in the project we install into.
    batch = io.BytesIO(git("cat-file", "--batch", data=b"".join(oid + b"\n" for oid in blobs)))
    for _ in blobs:
        oid, _, size = batch.readline().split()
        digest = hashlib.sha256(batch.read(int(size))).hexdigest()
        batch.read(1)  # newline after the blob
        for name in blobs[oid]:
            yield name, digest


def render(entries):
    return "".join(f"{digest}  {name}\n" for name, digest in sorted(entries)).encode("utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="check without writing")
    args = parser.parse_args()
    os.chdir(Path(__file__).resolve().parent)
    payload = Path("pipeline")
    paths = {p.relative_to(payload).as_posix() for p in payload.rglob("*")
             if p.is_file() and not p.is_symlink()} - SPECIAL
    entries = {(name, hashlib.sha256((payload / name).read_bytes()).hexdigest()) for name in paths}
    checkout = Path(".git").exists()
    full = checkout and git("rev-parse", "--is-shallow-repository").strip() == b"false"
    if not full and not args.check:
        sys.exit("Refusing to rebuild shipped.sha256 without full git history")
    if checkout:
        entries.update(history(paths))
    expected = render(entries)
    if not args.check:
        MANIFEST.write_bytes(expected)
        return

    actual = MANIFEST.read_bytes() if MANIFEST.is_file() else b""
    if not full:
        print("No full git history: checking only the versions available here.")
    # Lines beyond the history are fine: a squash or an amend drops commits whose bytes were ours too.
    if not set(expected.splitlines()) <= set(actual.splitlines()):
        sys.exit("shipped.sha256 is out of date; run ./generate-shipped.py in a full checkout")


if __name__ == "__main__":
    main()
