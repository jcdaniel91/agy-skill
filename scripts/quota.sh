#!/usr/bin/env bash
# agy skill: what is left of each quota window, and a way to wait for the five-hour one.
# Usage: quota.sh                      every bucket
#        quota.sh --for SLUG           the buckets a model slug draws from
#        quota.sh --wait SLUG [PCT]    return at once if that model's five-hour window holds PCT%
#                                      (default 50) or more; otherwise sleep until it resets
# Quota is shared by every model in a group; a turn costs in proportion to its tokens.
set -u
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
. "$here/lib.sh"
command -v jq >/dev/null || die "jq is not installed"

group_of() { case "$1" in gemini*) echo gemini ;; *) echo 3p ;; esac; }
buckets() {  # buckets [id prefix]: group, window, percent left, reset time
  local json; json=$(agy usage --json 2>/dev/null) && [ -n "$json" ] || die "agy usage failed (installed and signed in?)"
  printf '%s' "$json" | jq -r --arg g "${1:-}" '
    .command.data.groups[] | .name as $n | .buckets[]
    | select($g == "" or (.id | startswith($g + "-")))
    | [$n, .window, ((.remaining_fraction * 100 | ceil | tostring) + "%"), ((.reset_time // "-") | sub("\\.[0-9]+Z$"; "Z"))] | @tsv'
}

usage="usage: quota.sh [--for SLUG | --wait SLUG [PCT]]"
case "${1:-}" in --for|--wait) [ $# -ge 2 ] || die "$usage" 2 ;; esac
case "${1:-}" in
  "") buckets ;;
  --for) rows=$(buckets "$(group_of "${2:?}")") || exit 1; printf '%s\n' "$rows" | sed 's/^/quota: /' ;;
  --wait)
    g=$(group_of "${2:?}"); want=${3:-50}
    while :; do
      rows=$(buckets "$g") || exit 1; row=$(printf '%s\n' "$rows" | awk -F'\t' '$2 == "5h"')
      left=$(printf '%s' "$row" | cut -f3 | tr -d '%'); reset=$(printf '%s' "$row" | cut -f4)
      [ -n "$left" ] || die "could not read the five-hour window for $2"
      [ "$left" -lt "$want" ] || { echo "quota: $2 five-hour window at $left%"; exit 0; }
      [ "$reset" != "-" ] || die "the five-hour window is at $left% and names no reset time"
      now=$(date -u +%s)
      then=$(date -u -j -f '%Y-%m-%dT%H:%M:%SZ' "$reset" +%s 2>/dev/null || date -u -d "$reset" +%s)
      echo "quota: $2 five-hour window at $left%, waiting for its reset at $reset"
      sleep $(( then > now ? then - now + 30 : 60 ))
    done ;;
  *) die "$usage" 2 ;;
esac
