#!/usr/bin/env bash
# agy skill: build the prompt for a headless run, so a Gemini agent starts with what a Claude agent
# spawned by the same session starts with: that session's CLAUDE.md instructions and memory index,
# then the brief. The memory folder is copied into the run folder: the agent reads a snapshot, so
# nothing it writes can reach the real memory.
# Usage: build-prompt.sh RUN_DIR [--headless build|review] [--memory DIR] [--instructions FILE]...
#   Reads RUN_DIR/brief.md. Writes RUN_DIR/prompt.md and, with --memory, RUN_DIR/memory/.
#   --headless ends the task with the standing lines a headless run needs: build for a run that
#   edits and commits, review for a read-only run fired with `fire.sh --review`.
set -eu
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
. "$here/lib.sh"
usage="usage: build-prompt.sh RUN_DIR [--headless build|review] [--memory DIR] [--instructions FILE]..."
run=""; mem=""; ins=(); headless=""
while [ $# -gt 0 ]; do
  case "$1" in
    --memory) [ $# -ge 2 ] || die "--memory needs a folder" 2; mem=$2; shift 2 ;;
    --headless) [ $# -ge 2 ] || die "--headless needs build or review" 2; headless=$2; shift 2 ;;
    --instructions) [ $# -ge 2 ] || die "--instructions needs a file" 2; ins+=("$2"); shift 2 ;;
    -*) die "unknown option: $1" 2 ;;
    *) [ -z "$run" ] || die "one run folder only, got: $run and $1" 2; run=$1; shift ;;
  esac
done
[ -n "$run" ] || die "$usage" 2
case "$headless" in ""|build|review) ;; *) die "--headless takes build or review, got: $headless" 2 ;; esac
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

# The standing lines of a headless run, after the brief.
headless_lines() {
  case "$headless" in
    build)
      cat <<'LINES'

## You are running headless
- Do the whole task in this one turn: nobody answers a question, and a turn that ends after
  reading or planning has done nothing.
- Commit your work on the current branch. Never push, never switch branches, never touch
  another worktree.
- Your shell may be sandboxed, with no network and no docker. Never retry a command that is
  refused: a denied action can end your turn with nothing. Run the tests you can run. The
  repo's full gate is run for you after your turn, and a failure comes back to you with its
  output.
- Stop a process you started by its PID, never with `pkill`.
- End with a short report: what changed, what was skipped, what you are unsure of.
LINES
      ;;
    review)
      cat <<'LINES'

## You are running headless and read-only
- Change nothing: no edits, no commits, no plan file.
- Read only inside your working directory and the folders this brief names. A read anywhere
  else is denied, and a denied action ends your turn with nothing.
- Run only these commands; any other is denied the same way:
LINES
      printf '    %s\n' "${REVIEW_COMMANDS[@]}"
      cat <<'LINES'
- Do the whole review in this one turn: do not stop after reading or planning. Your final
  message is the complete report.
LINES
      ;;
  esac
}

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
    headless_lines
    printf '\n</task>\n'
  else
    cat "$run/brief.md"
    headless_lines
  fi
} > "$run/prompt.md"

echo "prompt: $run/prompt.md"
[ -z "$mem" ] || echo "memory snapshot (fire.sh adds it to the run): $run/memory"
