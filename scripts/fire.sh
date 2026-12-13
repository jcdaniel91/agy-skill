#!/usr/bin/env bash
# agy skill: run one headless turn and say plainly how it ended.
# Usage: fire.sh RUN_DIR WORKTREE --model SLUG [--review] [--add-dir DIR]... [--allow RULE]...
#                [--schema FILE] [--timeout 20m] [--no-retry]
#        fire.sh RUN_DIR WORKTREE --resume MESSAGE_FILE [--allow RULE]... [--timeout 20m] [--no-retry]
#   First turn: sends RUN_DIR/prompt.md (or brief.md); writes out.json, err.log, conversation_id.
#               A memory snapshot in RUN_DIR/memory (build-prompt.sh --memory) is added by itself.
#   --resume: sends MESSAGE_FILE to the saved conversation, with the first turn's mode, schema and
#             permissions; writes out-rN.json, err-rN.log. --allow here widens the run from now on.
#   --review: plan mode, for a run that changes nothing. Its file tools may read WORKTREE, RUN_DIR
#             and each --add-dir; its shell may run only the commands listed in lib.sh.
#   --allow:  a permission rule for this run only, e.g. 'read_file(/abs/dir)',
#             'write_file(/abs/dir)' or 'command(uv run pytest)'.
#   An empty answer (a denied action ended the turn) is resumed once, unless --no-retry.
# Exit: 0 answered; 1 cannot start; 2 usage; 3 the message names a path a review cannot read;
#       10 empty answer; 11 any status but SUCCESS.
set -u
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
. "$here/lib.sh"

run=""; wt=""; model=""; review=false; schema=""; timeout=20m; retry=1; resume=""
adds=(); allows=()
while [ $# -gt 0 ]; do
  case "$1" in --model|--add-dir|--allow|--schema|--timeout|--resume) [ $# -ge 2 ] || die "$1 needs a value" 2 ;; esac
  case "$1" in
    --model) model=$2; shift 2 ;;
    --review) review=true; shift ;;
    --add-dir) adds+=("$2"); shift 2 ;;
    --allow) allows+=("$2"); shift 2 ;;
    --schema) schema=$2; shift 2 ;;
    --timeout) timeout=$2; shift 2 ;;
    --no-retry) retry=0; shift ;;
    --resume) resume=$2; shift 2 ;;
    -*) die "unknown option: $1" 2 ;;
    *) if [ -z "$run" ]; then run=$1; elif [ -z "$wt" ]; then wt=$1; else die "unexpected: $1" 2; fi; shift ;;
  esac
done
[ -n "$run" ] && [ -n "$wt" ] || die "usage: fire.sh RUN_DIR WORKTREE --model SLUG [options] | --resume FILE" 2
[ -d "$run" ] && [ -d "$wt" ] || die "RUN_DIR and WORKTREE must both exist" 2
run=$(physical "$run"); wt=$(physical "$wt")
command -v agy >/dev/null || die "agy is not installed"
command -v jq >/dev/null || die "jq is not installed"
state=$run/fire.json; settings=$run/settings.json
roots=(); rules=()

if [ -n "$resume" ]; then
  [ -z "$model$schema" ] && [ "$review" = false ] && [ ${#adds[@]} = 0 ] \
    || die "--resume takes only --allow, --timeout and --no-retry: the first turn fixed the rest" 2
  [ -f "$resume" ] || die "no such message file: $resume" 2
  [ -s "$run/conversation_id" ] && [ -f "$state" ] && [ -f "$settings" ] || die "no conversation to resume in $run"
  message=$(physical "$resume"); lint=$message
  review=$(jq -r .review "$state"); schema=$(jq -r .schema "$state")
  while IFS= read -r x; do roots+=("$x"); done < <(jq -r '.roots[]' "$state")
  while IFS= read -r x; do rules+=("$x"); done < <(jq -r '.permissions.allow[]' "$settings")
else
  [ -n "$model" ] || die "--model is required (pick a slug from: agy models)" 2
  [ ! -e "$run/out.json" ] || die "$run already holds a first turn; use --resume, or a new run folder"
  if [ -n "$schema" ]; then [ -f "$schema" ] || die "no such schema file: $schema" 2; schema=$(physical "$schema"); fi
  message=$run/prompt.md; [ -f "$message" ] || message=$run/brief.md
  [ -f "$message" ] || die "no prompt.md or brief.md in $run"
  # The brief is what names paths to open; the context around it only cites where it came from.
  lint=$run/brief.md; [ -f "$lint" ] || lint=$message
  roots=("$wt" "$run")
  for d in ${adds[@]+"${adds[@]}"}; do
    [ -d "$d" ] || die "no such folder: $d" 2
    roots+=("$(physical "$d")")
  done
  if $review; then
    for root in "${roots[@]}"; do rules+=("read_file($root)"); done
    for c in "${REVIEW_COMMANDS[@]}"; do rules+=("command($c)"); done
  fi
fi
for r in ${allows[@]+"${allows[@]}"}; do
  rules+=("$r")
  case "$r" in read_file\(/*\)|write_file\(/*\))
    p=${r#*\(}; p=$(physical "${p%\)}"); [ -z "$p" ] || roots+=("$p") ;;
  esac
done

inside() { local r; for r in "${roots[@]}"; do case "$1/" in "$r"/*) return 0 ;; esac; done; return 1; }
home_path() { case "$1" in "~/"*) printf '%s\n' "$HOME/${1#\~/}" ;; *) printf '%s\n' "$1" ;; esac; }
system_path() {
  case "$1" in /bin/*|/sbin/*|/usr/*|/dev/*|/etc/*|/opt/*|/proc/*|/sys/*|/lib/*|/lib64/*|/run/*|/System/*|/Library/*|/Applications/*) return 0 ;; esac
  return 1
}
# Every absolute or ~/ path a file names: a backticked one whole (it may hold a space), and each
# one up to its first space or other character a bare path does not hold.
named_paths() {
  grep -oE '`~?/[^`]+`' "$1" | tr -d '`'
  grep -oE '(^|[^A-Za-z0-9._/~-])~?/[A-Za-z0-9._@%+-]+(/[A-Za-z0-9._@%+-]+)+' "$1" | sed -E 's/^[^~\/]//; s/[.,;:]+$//'
}
# The named paths that exist on disk, outside the system folders and outside what the run was given.
outside=$(named_paths "$lint" | sort -u | while IFS= read -r c; do
    c=$(home_path "$c"); ! system_path "$c" || continue
    p=$(physical "$c"); [ -n "$p" ] || continue
    inside "$p" || echo "$p"
  done | sort -u)
if [ -n "$outside" ] && [ "$review" = true ]; then
  echo "fire: REFUSED. The message names paths a review cannot read, and a denied read ends the turn:" >&2
  echo "$outside" | sed 's/^/  /' >&2
  if [ -n "$resume" ]; then echo "  Copy them into the run folder, or resume with --allow 'read_file(<folder>)'." >&2
  else echo "  Copy them into the run folder, or fire with --add-dir <folder>." >&2; fi
  exit 3
elif [ -n "$outside" ]; then
  echo "fire: note, the message names paths outside the worktree and the run folder:"
  echo "$outside" | sed 's/^/  /'
fi

# A resume is a new process: it needs the same mode, schema and permissions, so they are written down.
jq -n --argjson review "$review" --arg schema "$schema" \
  --args '{review: $review, schema: $schema, roots: ($ARGS.positional | unique)}' "${roots[@]}" > "$state"
printf '%s\n' ${rules[@]+"${rules[@]}"} | jq -Rn '{permissions: {allow: ([inputs | select(. != "")] | unique)}}' > "$settings"
[ -n "$resume" ] || "$here/quota.sh" --for "$model" 2>/dev/null || true

common=(--output-format json --print-timeout "$timeout")
[ "$review" != true ] || common+=(--mode plan)
[ -z "$schema" ] || common+=(--json-schema "$schema")
[ ${#rules[@]} = 0 ] || common+=(--settings "$settings")
first=(--model "$model")
for d in ${adds[@]+"${adds[@]}"}; do first+=(--add-dir "$(physical "$d")"); done
[ ! -d "$run/memory" ] || first+=(--add-dir "$run/memory")

# One turn: turn MESSAGE_FILE. Sets out, err, verdict and, for an empty answer, why.
turn() {
  local k conv status
  if [ -z "$resume" ] && [ ! -e "$run/out.json" ]; then
    out=$run/out.json; err=$run/err.log
    ( cd "$wt" && agy -p "$(cat "$1")" "${first[@]}" "${common[@]}" ) > "$out" 2> "$err"
    jq -r '.conversation_id // empty' "$out" > "$run/conversation_id" 2>/dev/null
  else
    k=$(( $(find "$run" -maxdepth 1 -name 'out-r[0-9]*.json' | wc -l) + 1 ))
    out=$run/out-r$k.json; err=$run/err-r$k.log; conv=$(cat "$run/conversation_id")
    ( cd "$wt" && agy -p "$(cat "$1")" --conversation "$conv" "${common[@]}" ) > "$out" 2> "$err"
  fi
  status=$(jq -r '.status // empty' "$out" 2>/dev/null); [ -n "$status" ] || status="NO OUTPUT"
  why=denied
  if [ "$status" != SUCCESS ]; then verdict="ERROR ($status)"
  elif [ -n "$schema" ] && [ "$(jq -r '.structured_output | type' "$out")" != null ]; then verdict=OK
  elif [ -z "$(jq -r '.response // "" | gsub("\\s"; "")' "$out")" ]; then verdict=EMPTY
  elif [ -n "$schema" ]; then verdict=EMPTY; why=shape
  else verdict=OK; fi
}

turn "$message"
if [ "$verdict" = EMPTY ] && [ "$retry" = 1 ] && [ -s "$run/conversation_id" ]; then
  echo "fire: empty answer in ${out##*/}, resuming once. stderr: $(head -c 300 "$err")"
  {
    if [ "$why" = shape ]; then
      echo "Your last answer did not come with the structured result this run asks for."
    else
      echo "Your last turn ended with nothing: an action you tried was denied, and a denied action ends a headless turn."
      if [ "$review" = true ]; then
        echo "Read only inside these folders:"; printf '  %s\n' "${roots[@]}"
        echo "Run only these commands; any other is denied:"; printf '  %s\n' "${REVIEW_COMMANDS[@]}"
      else
        echo "Stay inside your working directory and the folders this run was given, and skip any command that is refused."
      fi
    fi
    echo "Now do the whole task in this one turn, and end with the report it asks for."
  } > "$run/retry-message.md"
  turn "$run/retry-message.md"
fi

echo "fire: $verdict  file=${out##*/}  conversation=$(cat "$run/conversation_id" 2>/dev/null)  tokens=$(jq -r '.usage.total_tokens // "?"' "$out" 2>/dev/null)"
[ ! -s "$err" ] || echo "fire: stderr in ${err##*/}: $(head -c 400 "$err")"
case "$verdict" in OK) exit 0 ;; EMPTY) exit 10 ;; *) exit 11 ;; esac
