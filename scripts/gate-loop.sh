#!/usr/bin/env bash
# agy skill: run the repo's gate after a build turn and hand each failure back, until it is green.
# Usage: gate-loop.sh RUN_DIR WORKTREE [--rounds 3] [--tail 150] [--timeout 20m] -- GATE COMMAND...
#   The gate runs here, in WORKTREE, with your tools (docker, network, caches): the agent's own
#   shell may be sandboxed and unable to run it. A red gate, or work left uncommitted, is sent to
#   the run's conversation (fire.sh --resume) with the end of the gate's output. Logs: gate-N.log,
#   numbered on from any earlier loop in the same run folder.
# Exit: 0 green and committed; 20 still red after the rounds; 21 the gate passes but work is
#       still uncommitted after the rounds; otherwise fire.sh's exit code.
set -u
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
. "$here/lib.sh"

run=""; wt=""; rounds=3; tail=150; timeout=20m
while [ $# -gt 0 ]; do
  case "$1" in --rounds|--tail|--timeout) [ $# -ge 2 ] || die "$1 needs a value" 2 ;; esac
  case "$1" in
    --rounds) rounds=$2; shift 2 ;;
    --tail) tail=$2; shift 2 ;;
    --timeout) timeout=$2; shift 2 ;;
    --) shift; break ;;
    -*) die "unknown option: $1" 2 ;;
    *) if [ -z "$run" ]; then run=$1; elif [ -z "$wt" ]; then wt=$1; else die "unexpected: $1" 2; fi; shift ;;
  esac
done
[ -n "$run" ] && [ -n "$wt" ] && [ $# -gt 0 ] || die "usage: gate-loop.sh RUN_DIR WORKTREE [options] -- GATE COMMAND..." 2
[ -d "$run" ] && [ -d "$wt" ] || die "RUN_DIR and WORKTREE must both exist" 2
for v in "$rounds" "$tail"; do
  case "$v" in ''|0|*[!0-9]*) die "--rounds and --tail take a whole number above zero" 2 ;; esac
done
run=$(physical "$run"); wt=$(physical "$wt")
[ -s "$run/conversation_id" ] || die "no conversation in $run: fire the build first"

base=$(find "$run" -maxdepth 1 -name 'gate-[0-9]*.log' | wc -l | tr -d ' ')
round=1
while :; do
  n=$((base + round)); log=$run/gate-$n.log
  ( cd "$wt" && "$@" ) > "$log" 2>&1; rc=$?
  dirty=$(git -C "$wt" status --porcelain)
  if [ $rc = 0 ] && [ -z "$dirty" ]; then echo "gate: GREEN in round $round (${log##*/})"; exit 0; fi
  echo "gate: round $round: exit $rc$([ -z "$dirty" ] || echo ", uncommitted work")"
  if [ "$round" -ge "$rounds" ]; then
    [ $rc = 0 ] || { echo "gate: RED after $rounds rounds (${log##*/})"; exit 20; }
    echo "gate: PASSES, but work is still uncommitted after $rounds rounds:"
    echo "$dirty" | sed 's/^/  /'
    exit 21
  fi
  {
    if [ $rc != 0 ]; then
      echo "The gate was run for you after your turn and it failed (exit $rc). The command, run in your working directory:"
      printf '    '; printf '%q ' "$@"; echo
      echo "The last $tail lines of its output:"
      echo '```'; tail -n "$tail" "$log"; echo '```'
      echo "Fix the cause in the code or the tests, not by weakening a check."
    else
      echo "The gate passes."
    fi
    if [ -n "$dirty" ]; then
      echo "These changes are not committed:"; echo '```'; echo "$dirty"; echo '```'
      echo "Commit what belongs to the task, and remove or ignore the rest."
    fi
    echo "Commit on the current branch, in this one turn. The gate is run again after it."
  } > "$run/gate-$n-message.md"
  "$here/fire.sh" "$run" "$wt" --resume "$run/gate-$n-message.md" --timeout "$timeout" || exit $?
  round=$((round + 1))
done
