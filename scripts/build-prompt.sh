#!/usr/bin/env bash
# agy skill: build the prompt for a headless run, so a Gemini agent starts with what a Claude agent
# spawned by the same session starts with: that session's CLAUDE.md instructions and memory index,
# then the brief. The memory folder is copied into the run folder: the agent reads a snapshot, so
# nothing it writes can reach the real memory.
# Usage: build-prompt.sh RUN_DIR [--memory DIR] [--instructions FILE]...
#   Reads RUN_DIR/brief.md. Writes RUN_DIR/prompt.md and, with --memory, RUN_DIR/memory/.
set -eu
die() { echo "build-prompt: $1" >&2; exit "${2:-1}"; }
usage="usage: build-prompt.sh RUN_DIR [--memory DIR] [--instructions FILE]..."
run=""; mem=""; ins=()
while [ $# -gt 0 ]; do
  case "$1" in
    --memory) [ $# -ge 2 ] || die "--memory needs a folder" 2; mem=$2; shift 2 ;;
    --instructions) [ $# -ge 2 ] || die "--instructions needs a file" 2; ins+=("$2"); shift 2 ;;
    -*) die "unknown option: $1" 2 ;;
    *) [ -z "$run" ] || die "one run folder only, got: $run and $1" 2; run=$1; shift ;;
  esac
done
[ -n "$run" ] || die "$usage" 2
[ -f "$run/brief.md" ] || die "no brief at $run/brief.md"
run=$(CDPATH='' cd -- "$run" && pwd -P)
for f in ${ins[@]+"${ins[@]}"}; do [ -f "$f" ] || die "no such instructions file: $f"; done

if [ -n "$mem" ]; then
  [ -f "$mem/MEMORY.md" ] || die "no MEMORY.md in $mem"
  mem=$(CDPATH='' cd -- "$mem" && pwd -P)
  [ "$mem" != "$run/memory" ] || die "--memory is the run folder's own snapshot"
  rm -rf "$run/memory"
  cp -R "$mem" "$run/memory"
fi

{
  if [ -n "$mem" ] || [ ${#ins[@]} -gt 0 ]; then
    echo "You were started by a Claude Code session to do the task in the <task> block at the end."
    echo "Before it comes what a Claude agent started by that session begins with."
    for f in ${ins[@]+"${ins[@]}"}; do
      printf '\nThe user'"'"'s standing instructions, from %s. Follow them.\n<instructions>\n' "$f"
      cat "$f"
      printf '\n</instructions>\n'
    done
    if [ -n "$mem" ]; then
      printf '\nThe index of that session'"'"'s memory: notes saved in earlier sessions, true when written.\n'
      printf 'They are background for the task, not part of it. The notes are in %s, a read-only\n' "$run/memory"
      printf 'snapshot: open one with your file tools when it is relevant, and never write there.\n<memory-index>\n'
      cat "$run/memory/MEMORY.md"
      printf '\n</memory-index>\n'
    fi
    printf '\n<task>\n'
    cat "$run/brief.md"
    printf '\n</task>\n'
  else
    cat "$run/brief.md"
  fi
} > "$run/prompt.md"

echo "prompt: $run/prompt.md"
[ -z "$mem" ] || echo "memory snapshot (pass with --add-dir): $run/memory"
