#!/usr/bin/env python3
"""Keep the top-level `mtime` of compendium YAML in step with its content.

The engine decides whether to merge newer upstream rules into a module's or a game's
override of an asset by comparing the upstream `mtime` against the override's fork time
(monsters: MonsterAsset.TryMergeFork; object tables: the _fork merge in
CloudAssetInfo.Merge). A YAML edit that leaves `mtime` alone is invisible to that check,
so every override taken before the edit keeps the old rules forever (AM93B7SB: the Max
Hamm token pack froze 194 monsters at their August stat blocks).

The app stamps `mtime` itself when it saves an asset. Anything that edits YAML by hand
(people, scripts, Claude) must stamp it too. This script does that.

Usage, from anywhere (paths resolve against the data repo):

    python tools/data/stamp_mtime.py                 # stamp YAML changed vs HEAD (staged or not)
    python tools/data/stamp_mtime.py --check         # list changed YAML whose mtime was not bumped; exit 1 if any
    python tools/data/stamp_mtime.py --check --staged  # the same for the staged versions (the pre-commit hook)
    python tools/data/stamp_mtime.py FILE [FILE...]  # stamp these files now, unconditionally
    python tools/data/stamp_mtime.py --backfill [--dry-run]
        # one-time repair: set each file's mtime to the time of the last commit that changed
        # its content without bumping mtime, when that is later than the file's mtime.

Only the top-level `mtime: <millis>` line (column 0) is touched. Nested mtimes, ctime and
every other byte are left alone.
"""

import argparse
import os
import re
import subprocess
import sys
import time

DATA_DIR = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "data"))

# Whole-corpus mechanical rewrites that changed no content. A file whose last change is
# one of these was not really edited by it. Short hashes are fine: they are matched as
# prefixes of full hashes.
MECHANICAL_COMMITS = (
    "a6b04d5",  # initial import of the library (adds only)
    "f717d52",  # canonical YAML key order, strip fork bases
    "8d4977c",  # re-serialize the library from the app (verified structure-identical)
    "9be5d1b",  # normalize line endings to LF
)

MTIME_RE = re.compile(rb"^mtime: (\d+)[ \t]*\r?$", re.M)


def git(*args, binary=False):
    out = subprocess.run(["git", "-C", DATA_DIR, *args], check=True, capture_output=True)
    return out.stdout if binary else out.stdout.decode("utf-8", "replace")


def is_mechanical(sha):
    return any(sha.startswith(prefix) for prefix in MECHANICAL_COMMITS)


def read_mtime(data):
    matches = MTIME_RE.findall(data)
    return int(matches[0]) if len(matches) == 1 else None


def write_mtime(path, new_mtime):
    """Rewrite the single top-level mtime line. Returns False if the file has none or several."""
    with open(path, "rb") as f:
        data = f.read()
    if len(MTIME_RE.findall(data)) != 1:
        return False
    data = MTIME_RE.sub(lambda m: m.group(0).replace(m.group(1), str(new_mtime).encode()), data, count=1)
    with open(path, "wb") as f:
        f.write(data)
    return True


def strip_mtime(data):
    return MTIME_RE.sub(b"", data.replace(b"\r\n", b"\n"))


def now_ms():
    return int(time.time() * 1000)


# ---------------------------------------------------------------------------------------
# Changed-vs-HEAD mode (the everyday one)


def changed_yaml(staged):
    if staged:
        names = git("diff", "--cached", "--name-only", "--diff-filter=M", "--", "*.yaml").split("\n")
    else:
        names = git("diff", "--name-only", "HEAD", "--", "*.yaml").split("\n")
    return [n for n in names if n.strip()]


def committed_version(rev, relpath):
    """The file as stored at rev ("HEAD", or "" for the index); None if it isn't there."""
    try:
        return git("show", f"{rev}:{relpath}", binary=True)
    except subprocess.CalledProcessError:
        return None


def needs_stamp(relpath, staged=False):
    """True if the file's content changed vs HEAD but its mtime did not. With staged, the
    staged version is judged instead of the working copy."""
    if staged:
        cur = committed_version("", relpath)
        if cur is None:
            return False
    else:
        path = os.path.join(DATA_DIR, relpath)
        if not os.path.exists(path):
            return False  # deleted
        with open(path, "rb") as f:
            cur = f.read()
    old = committed_version("HEAD", relpath)
    if old is None:
        return False  # a new file carries its own creation mtime
    cur_m, old_m = read_mtime(cur), read_mtime(old)
    if cur_m is None:
        return False  # not an asset record (e.g. _meta.yaml)
    if cur_m != old_m:
        return False  # already bumped
    return strip_mtime(cur) != strip_mtime(old)


def run_changed(check_only, staged):
    stale = [p for p in changed_yaml(staged) if needs_stamp(p, staged)]
    if check_only:
        for p in stale:
            print(f"mtime not bumped: {p}")
        return 1 if stale else 0
    if staged:
        print("--staged only works with --check", file=sys.stderr)
        return 2
    stamp = now_ms()
    for p in stale:
        write_mtime(os.path.join(DATA_DIR, p), stamp)
        print(f"stamped {p} -> {stamp}")
    if not stale:
        print("nothing to stamp")
    return 0


def run_files(files):
    stamp = now_ms()
    rc = 0
    for f in files:
        path = f if os.path.isabs(f) else os.path.join(os.getcwd(), f)
        if not os.path.exists(path):
            path = os.path.join(DATA_DIR, f)
        if write_mtime(path, stamp):
            print(f"stamped {f} -> {stamp}")
        else:
            print(f"no single top-level mtime in {f}; left alone", file=sys.stderr)
            rc = 1
    return rc


# ---------------------------------------------------------------------------------------
# Backfill mode (one-time repair from git history)


def last_content_commits():
    """Map current path -> (sha, commit time) of the newest non-mechanical commit that
    modified its content. Pure renames, adds and deletes don't count as edits."""
    log = git("log", "-M", "--name-status", "--format=@%H %ct", "--", "*.yaml")
    current = {}  # historical path -> current path (follows renames newest to oldest)
    result = {}
    sha = ct = None
    for line in log.split("\n"):
        if line.startswith("@"):
            sha, ct = line[1:].split()
            ct = int(ct)
            continue
        if not line.strip():
            continue
        parts = line.split("\t")
        status = parts[0]
        if status.startswith("R"):
            old, new = parts[1], parts[2]
            cur = current.get(new, new)
            current[old] = cur
            if status != "R100" and not is_mechanical(sha) and cur not in result:
                result[cur] = (sha, ct)
        elif status == "M":
            path = parts[1]
            cur = current.get(path, path)
            if not is_mechanical(sha) and cur not in result:
                result[cur] = (sha, ct)
    return result


def commits_that_bumped_mtime(pairs):
    """Of the (path, sha) pairs, return those whose commit changed the top-level mtime line."""
    by_sha = {}
    for path, sha in pairs:
        by_sha.setdefault(sha, []).append(path)
    bumped = set()
    for sha, paths in by_sha.items():
        for i in range(0, len(paths), 200):
            chunk = paths[i:i + 200]
            diff = git("show", "-M", "-U0", "--format=", sha, "--", *chunk)
            path = None
            for line in diff.split("\n"):
                if line.startswith("+++ "):
                    path = line[6:] if line.startswith("+++ b/") else None
                elif line.startswith("+mtime: ") and path:
                    bumped.add((path, sha))
    return bumped


def run_backfill(dry_run):
    last = last_content_commits()
    candidates = []
    for path, (sha, ct) in last.items():
        full = os.path.join(DATA_DIR, path)
        if not os.path.exists(full):
            continue
        with open(full, "rb") as f:
            mtime = read_mtime(f.read())
        if mtime is None:
            continue
        stamp = ct * 1000
        if stamp > mtime:
            candidates.append((path, sha, mtime, stamp))

    bumped = commits_that_bumped_mtime([(p, s) for p, s, _, _ in candidates])
    todo = [c for c in candidates if (c[0], c[1]) not in bumped]

    by_dir = {}
    for path, _, _, _ in todo:
        top = path.split("/")[0] if path.split("/")[0] != "objectTables" else "/".join(path.split("/")[:2])
        by_dir[top] = by_dir.get(top, 0) + 1
    print(f"{len(last)} YAML files have a content edit in history")
    print(f"{len(candidates)} were edited after their mtime; {len(candidates) - len(todo)} of those edits bumped mtime themselves")
    print(f"{len(todo)} to restamp:")
    for k in sorted(by_dir, key=lambda k: -by_dir[k]):
        print(f"  {by_dir[k]:5d}  {k}")
    if dry_run:
        for path, sha, old, new in sorted(todo)[:40]:
            print(f"  {path}: {old} -> {new} ({sha[:8]})")
        return 0
    failed = 0
    for path, sha, old, new in todo:
        if not write_mtime(os.path.join(DATA_DIR, path), new):
            failed += 1
            print(f"could not rewrite mtime in {path}", file=sys.stderr)
    print(f"restamped {len(todo) - failed} files")
    return 1 if failed else 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("files", nargs="*", help="stamp these files now")
    ap.add_argument("--check", action="store_true", help="report changed YAML whose mtime was not bumped")
    ap.add_argument("--backfill", action="store_true", help="one-time restamp from git history")
    ap.add_argument("--staged", action="store_true", help="with --check: judge the staged versions")
    ap.add_argument("--dry-run", action="store_true", help="with --backfill: report only")
    ap.add_argument("--repo", help="the data repo to work on (default: data/ beside this tool)")
    args = ap.parse_args()
    if args.repo:
        global DATA_DIR
        DATA_DIR = os.path.abspath(args.repo)
    if args.backfill:
        return run_backfill(args.dry_run)
    if args.files:
        return run_files(args.files)
    return run_changed(args.check, args.staged)


if __name__ == "__main__":
    sys.exit(main())
