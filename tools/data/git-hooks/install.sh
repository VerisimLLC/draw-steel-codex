#!/bin/sh
# Point the draw-steel-data checkout's git hooks at this folder (pre-commit: the mtime check).
#
#   sh tools/data/git-hooks/install.sh [path/to/draw-steel-data]
#
# Defaults to the data/ submodule of this codex. Sets core.hooksPath in that checkout's
# local git config, which is not versioned, so run it once per clone. It replaces
# .git/hooks for that clone; it refuses if .git/hooks holds a real hook already.
# Undo with: git -C <data> config --unset core.hooksPath

hooks=$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })
data=${1:-"$hooks/../../../data"}

gitdir=$(git -C "$data" rev-parse --git-common-dir) || exit 1
case $gitdir in
    /*|?:*) ;;
    *) gitdir="$data/$gitdir" ;;
esac
existing=$(ls "$gitdir/hooks" 2>/dev/null | grep -v '\.sample$')
if [ -n "$existing" ]; then
    echo "install.sh: $gitdir/hooks has hooks of its own ($existing); not replacing them." >&2
    exit 1
fi

git -C "$data" config core.hooksPath "$hooks" || exit 1
echo "data repo hooks now come from $hooks"
