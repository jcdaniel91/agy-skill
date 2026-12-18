# agy skill: shared by the scripts here. Source it; it runs nothing.

# What a review run's shell may execute. They are prefix rules (see the CLI's permissions docs):
# they keep a reviewer from running a build or a test by accident, they do not confine it.
REVIEW_COMMANDS=(
  "git log" "git diff" "git show" "git status" "git ls-files" "git ls-tree"
  "git blame" "git rev-parse" "git merge-base"
  "ls" "cat" "head" "tail" "wc" "grep"
)

die() { echo "${0##*/}: $1" >&2; exit "${2:-1}"; }

# Physical path of a file or folder that exists; empty if it does not.
physical() {
  if [ -d "$1" ]; then (CDPATH='' cd -- "$1" 2>/dev/null && pwd -P)
  elif [ -e "$1" ]; then
    local d; d=$(CDPATH='' cd -- "$(dirname -- "$1")" 2>/dev/null && pwd -P) || return 0
    printf '%s/%s\n' "$d" "$(basename -- "$1")"
  fi
}
