#!/usr/bin/env bash
# agy skill: what is left of each quota window the signed-in account reports.
# Usage: quota.sh
#   One line per window: group, window, percent left, reset time. Which windows exist, which
#   models draw from which, and what a turn costs all depend on the account's plan.
set -u
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
. "$here/lib.sh"
[ $# = 0 ] || die "usage: quota.sh" 2
command -v jq >/dev/null || die "jq is not installed"
json=$(agy usage --json 2>/dev/null) && [ -n "$json" ] || die "agy usage failed (installed and signed in?)"
printf '%s' "$json" | jq -r '
  .command.data.groups[] | .name as $n | .buckets[]
  | [$n, (.window // .name // .id // "?"),
     (if .remaining_fraction == null then "?" else (.remaining_fraction * 100 | ceil | tostring) + "%" end),
     (.reset_time // "-")] | @tsv' \
  || die "could not read the answer of: agy usage --json"
