#!/usr/bin/env bash
# agy skill: cut a stack of branches into one diff file per slice, for a reviewer to read in order.
# Usage: stage-review.sh RUN_DIR REPO BASE BRANCH...
#   Each BRANCH is diffed against the one before it (the first against BASE), tip to tip, so a
#   fix merged up the stack shows in the slice it was made in; a branch that does not contain
#   the one before it is refused. Refs are read as given: name
#   `origin/<branch>` to review what is pushed. Writes RUN_DIR/diffs/NN-<branch>.diff and prints
#   a DIFFS block to paste into the brief.
set -u
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
. "$here/lib.sh"
[ $# -ge 4 ] || die "usage: stage-review.sh RUN_DIR REPO BASE BRANCH..." 2
run=$1; repo=$2; prev=$3; shift 3
[ -d "$run" ] || die "no such run folder: $run" 2
run=$(physical "$run"); mkdir -p "$run/diffs"

echo "DIFFS (one per slice, in stack order):"
n=1
for b in "$@"; do
  for ref in "$prev" "$b"; do git -C "$repo" rev-parse -q --verify "$ref^{commit}" >/dev/null || die "no such ref in $repo: $ref"; done
  git -C "$repo" merge-base --is-ancestor "$prev" "$b" || die "$prev is not an ancestor of $b: merge it up the stack first, or fix the order"
  f=$run/diffs/$(printf '%02d' $n)-$(printf '%s' "${b#origin/}" | tr '/ ' '--').diff
  git -C "$repo" diff --no-color --no-ext-diff "$prev..$b" > "$f"
  echo "- $f  ($b on $prev, $(git -C "$repo" diff --shortstat "$prev..$b" | sed 's/^ //'))"
  prev=$b; n=$((n + 1))
done
