#!/usr/bin/env bash
# agy skill: self-test of the scripts against a stand-in `agy` (no sign-in, no quota).
# Usage: tests/selftest.sh
set -u
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)
T=$(mktemp -d); T=$(CDPATH='' cd -- "$T" && pwd -P); trap 'rm -rf "${T:?}"' EXIT
mkdir -p "$T/bin"; cp "$root/tests/stub-agy" "$T/bin/agy"; chmod +x "$T/bin/agy"
export PATH="$T/bin:$PATH"
fails=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }
commit() { git -C "$W" -c user.name=t -c user.email=t@example.invalid commit -qm "$1"; }
fresh() {  # fresh NAME [plan line]...: a new stub, repo and run folder; sets R (run) and W (worktree)
  local name=$1; shift
  R=$T/$name/run; W=$T/$name/repo; export AGY_STUB=$T/$name/stub
  mkdir -p "$R" "$W" "$AGY_STUB"
  printf '%s\n' "$@" > "$AGY_STUB/plan"
  git -C "$W" init -q -b main; echo one > "$W/a.txt"; git -C "$W" add a.txt; commit one
  echo "Do the task." > "$R/brief.md"
}
calls() { find "$AGY_STUB/calls" -type f 2>/dev/null | wc -l | tr -d ' '; }
allowed() { jq -e --arg r "$1" '.permissions.allow | index($r)' "$R/settings.json" >/dev/null; }
fire=$root/scripts/fire.sh; gate=$root/scripts/gate-loop.sh
fix='run:echo fixed > fixed.txt; git add fixed.txt; git -c user.name=t -c user.email=t@example.invalid commit -qm fix'

parses() { local f; for f in "$root"/scripts/*.sh "$root"/tests/selftest.sh "$root"/tests/stub-agy; do "$1" -n "$f" || return 1; done; }
[ ! -x /bin/bash ] || check "every script parses with the system bash" 'parses /bin/bash' 

# --- fire.sh: a first turn
fresh first ok
"$fire" "$R" "$W" --model gemini-x --timeout 7m > "$T/log" 2>&1; rc=$?
check "a first turn answers" '[ $rc = 0 ] && grep -q "fire: OK" "$T/log" && [ "$(cat "$R/conversation_id")" = conv-1 ]'
check "a first turn names the model, the timeout and no settings" \
  'grep -qx -- --model "$AGY_STUB/calls/0" && grep -qx -- 7m "$AGY_STUB/calls/0" && ! grep -qx -- --settings "$AGY_STUB/calls/0"'
check "the quota of the model's group is shown first" 'grep -q "quota: Gemini Models.*weekly.*42%" "$T/log"'
"$fire" "$R" "$W" --model gemini-x > "$T/log" 2>&1; rc=$?
check "a second first turn in one run folder is refused" '[ $rc = 1 ] && [ "$(calls)" = 1 ]'

fresh stray ok
echo '{}' > "$R/outline.json"
"$fire" "$R" "$W" --model gemini-x > "$T/log" 2>&1; rc=$?
check "another json file in the run folder does not turn a first turn into a resume" \
  '[ $rc = 0 ] && [ -f "$R/out.json" ] && grep -qx -- --model "$AGY_STUB/calls/0" && ! grep -qx -- --conversation "$AGY_STUB/calls/0"'

# --- fire.sh: what a review may read
fresh lint ok
mkdir -p "$T/lint/elsewhere"; echo x > "$T/lint/elsewhere/plan.md"
echo "Read $T/lint/elsewhere/plan.md and /v1/orgs/current first. Scripts start with #!/usr/bin/env bash and log to /dev/null." > "$R/brief.md"
"$fire" "$R" "$W" --model gemini-x --review > "$T/log" 2>&1; rc=$?
check "a review that names an unreadable path is refused before it is fired" \
  '[ $rc = 3 ] && [ "$(calls)" = 0 ] && [ ! -e "$R/fire.json" ] && grep -q "elsewhere/plan.md" "$T/log"'
check "a path that is not on disk, and a system path, are not held against it" \
  '! grep -q "/v1/orgs" "$T/log" && ! grep -q "/usr/bin" "$T/log" && ! grep -q "/dev/null" "$T/log"'
"$fire" "$R" "$W" --model gemini-x --review --add-dir "$T/lint/elsewhere" > "$T/log" 2>&1; rc=$?
check "the same review fires once the folder is added" \
  '[ $rc = 0 ] && grep -qx -- plan "$AGY_STUB/calls/0" && grep -qx -- --settings "$AGY_STUB/calls/0" && grep -qx -- "$T/lint/elsewhere" "$AGY_STUB/calls/0"'
check "a review may read its folders and run only the listed commands" \
  'allowed "read_file($T/lint/elsewhere)" && allowed "read_file($W)" && allowed "command(git diff)" && ! allowed "command(git commit)"'

fresh spaced ok
mkdir -p "$T/spaced/my plans"; echo x > "$T/spaced/my plans/plan.md"
echo "Read \`$T/spaced/my plans/plan.md\` first." > "$R/brief.md"
"$fire" "$R" "$W" --model gemini-x --review > "$T/log" 2>&1; rc=$?
check "a backticked path with a space in it is seen" '[ $rc = 3 ] && grep -q "my plans/plan.md" "$T/log"'
mkdir -p "$T/spaced/cited"; echo x > "$T/spaced/cited/plan.md"
echo "The rule is at \`$T/spaced/cited/plan.md:12\`." > "$R/brief.md"
"$fire" "$R" "$W" --model gemini-x --review > "$T/log" 2>&1; rc=$?
check "a backticked path with a line number after it is seen" '[ $rc = 3 ] && grep -q "cited/plan.md\$" "$T/log"'

fresh tilde ok
mkdir -p "$T/tilde/home/notes"; echo x > "$T/tilde/home/notes/plan.md"
echo "Read ~/notes/plan.md first." > "$R/brief.md"
HOME="$T/tilde/home" "$fire" "$R" "$W" --model gemini-x --review > "$T/log" 2>&1; rc=$?
check "a path under the home folder is seen" '[ $rc = 3 ] && grep -q "home/notes/plan.md" "$T/log"'

fresh context ok
mkdir -p "$T/context/rules"; echo "Notes live in $T/context/rules, read them." > "$T/context/rules/CLAUDE.md"
"$root/scripts/build-prompt.sh" "$R" --headless review --instructions "$T/context/rules/CLAUDE.md" > /dev/null
"$fire" "$R" "$W" --model gemini-x --review > "$T/log" 2>&1; rc=$?
check "the context around a brief is not held against a review" '[ $rc = 0 ] && [ "$(calls)" = 1 ]'
check "a prompt with context keeps the headless lines inside the task" \
  'grep -q "Notes live in" "$R/prompt.md" && [ "$(sed -n "/<task>/,/<\/task>/p" "$R/prompt.md" | grep -c "headless and read-only")" = 1 ]'

fresh note ok
mkdir -p "$T/note/elsewhere"; echo x > "$T/note/elsewhere/plan.md"; echo "Read $T/note/elsewhere/plan.md." > "$R/brief.md"
"$fire" "$R" "$W" --model gemini-x > "$T/log" 2>&1; rc=$?
check "a build that names an outside path is fired with a note" '[ $rc = 0 ] && grep -q "fire: note" "$T/log" && [ "$(calls)" = 1 ]'

fresh memory ok
mkdir -p "$R/memory"; echo "- none" > "$R/memory/MEMORY.md"
"$fire" "$R" "$W" --model gemini-x > "$T/log" 2>&1; rc=$?
check "a memory snapshot in the run folder is added to the run" \
  '[ $rc = 0 ] && grep -qx -- --add-dir "$AGY_STUB/calls/0" && grep -qx -- "$R/memory" "$AGY_STUB/calls/0"'

# --- fire.sh: verdicts and the one retry
fresh retry empty ok
"$fire" "$R" "$W" --model gemini-x --review > "$T/log" 2>&1; rc=$?
check "an empty answer is resumed once and then answers" '[ $rc = 0 ] && [ "$(calls)" = 2 ] && [ -f "$R/out-r1.json" ] && grep -q "resuming once" "$T/log"'
check "the resume names the conversation, the permissions and no model" \
  'grep -qx -- conv-1 "$AGY_STUB/calls/1" && grep -qx -- --settings "$AGY_STUB/calls/1" && grep -qx -- plan "$AGY_STUB/calls/1" && ! grep -qx -- --model "$AGY_STUB/calls/1"'
check "the retry tells a review what it may read and run" 'grep -q "git diff" "$R/retry-message.md" && grep -q "  $W\$" "$R/retry-message.md"'

fresh noretry empty
"$fire" "$R" "$W" --model gemini-x --no-retry > "$T/log" 2>&1; rc=$?
check "an empty answer without a retry exits 10 and shows the denial" '[ $rc = 10 ] && [ "$(calls)" = 1 ] && grep -q "fire: EMPTY" "$T/log" && grep -q "read_file" "$T/log"'

fresh twice empty empty
"$fire" "$R" "$W" --model gemini-x > "$T/log" 2>&1; rc=$?
check "two empty answers stop at one retry" '[ $rc = 10 ] && [ "$(calls)" = 2 ]'

fresh error error
"$fire" "$R" "$W" --model gemini-x > "$T/log" 2>&1; rc=$?
check "a status that is not SUCCESS exits 11 and is not retried" '[ $rc = 11 ] && [ "$(calls)" = 1 ] && grep -q "ERROR (ERROR)" "$T/log"'

fresh silent silent
"$fire" "$R" "$W" --model gemini-x > "$T/log" 2>&1; rc=$?
check "no output at all is an error by that name" '[ $rc = 11 ] && [ "$(calls)" = 1 ] && grep -q "ERROR (NO OUTPUT)" "$T/log"'

fresh schema nostruct ok
( cd "$root" && "$fire" "$R" "$W" --model gemini-x --schema schemas/review.json ) > "$T/log" 2>&1; rc=$?
check "an answer without the structured result is asked for it again" \
  '[ $rc = 0 ] && [ "$(calls)" = 2 ] && grep -q "structured result" "$R/retry-message.md" && ! grep -q "denied" "$R/retry-message.md"'
check "a schema named by a relative path reaches both turns as an absolute one" \
  'grep -qx -- "$root/schemas/review.json" "$AGY_STUB/calls/0" && grep -qx -- "$root/schemas/review.json" "$AGY_STUB/calls/1"'

fresh structonly structonly
"$fire" "$R" "$W" --model gemini-x --schema "$root/schemas/review.json" > "$T/log" 2>&1; rc=$?
check "a structured result with no prose beside it is an answer" '[ $rc = 0 ] && [ "$(calls)" = 1 ]'

# --- fire.sh: resumes
fresh "re sume" ok ok ok ok
"$fire" "$R" "$W" --model gemini-x --review --schema "$root/schemas/review.json" --allow "command(make test)" > /dev/null 2>&1
echo "One more thing." > "$R/more.md"
( cd "$R" && "$fire" "$R" "$W" --resume more.md ) > "$T/log" 2>&1; rc=$?
check "a resume carries the first turn's mode, schema and permissions" \
  '[ $rc = 0 ] && grep -qx -- plan "$AGY_STUB/calls/1" && grep -qx -- --settings "$AGY_STUB/calls/1" && grep -qx -- --json-schema "$AGY_STUB/calls/1" && allowed "command(make test)"'
check "a message file named by a relative path is the message sent" 'grep -qx -- "One more thing." "$AGY_STUB/calls/1"'
mkdir -p "$T/re sume/extra"; echo x > "$T/re sume/extra/x.txt"; echo "Now read \`$T/re sume/extra/x.txt\`." > "$R/wider.md"
"$fire" "$R" "$W" --resume "$R/wider.md" > "$T/log" 2>&1; rc=$?
check "a resumed review that names an unreadable path is refused" '[ $rc = 3 ] && [ "$(calls)" = 2 ] && ! allowed "read_file($T/re sume/extra)"'
"$fire" "$R" "$W" --resume "$R/wider.md" --allow "read_file($T/re sume/extra)" > "$T/log" 2>&1; rc=$?
check "a resume can widen what the run may read" '[ $rc = 0 ] && [ "$(calls)" = 3 ] && allowed "read_file($T/re sume/extra)" && allowed "command(make test)"'
"$fire" "$R" "$W" --resume "$R/wider.md" --allow "read_file($T/re sume/extra)" > "$T/log" 2>&1
check "the same rule given twice is kept once" '[ "$(jq --arg r "read_file($T/re sume/extra)" "[.permissions.allow[] | select(. == \$r)] | length" "$R/settings.json")" = 1 ]'
"$fire" "$R" "$W" --resume "$R/more.md" --model gemini-y > "$T/log" 2>&1; rc=$?
check "a resume refuses what only a first turn can set" '[ $rc = 2 ] && [ "$(calls)" = 4 ]'
mkdir -p "$T/re sume/empty-run"
"$fire" "$T/re sume/empty-run" "$W" --resume "$R/more.md" > "$T/log" 2>&1; rc=$?
check "a resume without a conversation is refused" '[ $rc = 1 ] && [ "$(calls)" = 4 ]'

# --- gate-loop.sh
fresh "ga te" ok "$fix" ok
"$fire" "$R" "$W" --model gemini-x > /dev/null 2>&1
"$gate" "$R" "$W" -- test -f fixed.txt > "$T/log" 2>&1; rc=$?
check "a red gate is handed back and the fix turns it green" '[ $rc = 0 ] && grep -q "GREEN in round 2" "$T/log" && grep -q "test -f fixed.txt" "$R/gate-1-message.md"'
"$gate" "$R" "$W" -- test -f fixed.txt > "$T/log" 2>&1; rc=$?
check "a second loop in the same run folder numbers its logs on" '[ $rc = 0 ] && [ -f "$R/gate-3.log" ] && [ "$(calls)" = 2 ]'

fresh gatered ok ok ok
"$fire" "$R" "$W" --model gemini-x > /dev/null 2>&1
"$gate" "$R" "$W" --rounds 2 --timeout 9m -- sh -c 'echo boom; exit 7' > "$T/log" 2>&1; rc=$?
check "a gate still red after its rounds exits 20" '[ $rc = 20 ] && [ "$(calls)" = 2 ] && grep -q "boom" "$R/gate-1-message.md" && grep -q "(exit 7)" "$R/gate-1-message.md"'
check "the handed-back turn uses the loop's timeout" 'grep -qx -- 9m "$AGY_STUB/calls/1"'

fresh gatedirty ok 'run:git add stray.txt; git -c user.name=t -c user.email=t@example.invalid commit -qm stray'
"$fire" "$R" "$W" --model gemini-x > /dev/null 2>&1; echo stray > "$W/stray.txt"
"$gate" "$R" "$W" -- true > "$T/log" 2>&1; rc=$?
check "uncommitted work is handed back though the gate passes" \
  '[ $rc = 0 ] && grep -q "uncommitted work" "$T/log" && grep -q "stray.txt" "$R/gate-1-message.md" && grep -q "The gate passes" "$R/gate-1-message.md"'

fresh gatestuck ok ok ok
"$fire" "$R" "$W" --model gemini-x > /dev/null 2>&1; echo stray > "$W/stray.txt"
"$gate" "$R" "$W" --rounds 2 -- true > "$T/log" 2>&1; rc=$?
check "a passing gate with work never committed is not called red" '[ $rc = 21 ] && grep -q "PASSES, but" "$T/log" && ! grep -q "RED" "$T/log" && grep -q "stray.txt" "$T/log"'

fresh gatefire ok error
"$fire" "$R" "$W" --model gemini-x > /dev/null 2>&1
"$gate" "$R" "$W" -- false > "$T/log" 2>&1; rc=$?
check "a failed turn inside the loop stops it with that turn's exit code" '[ $rc = 11 ]'

fresh gatenone
"$gate" "$R" "$W" -- touch ran.txt > "$T/log" 2>&1; rc=$?
check "a loop without a conversation stops before it runs the gate" '[ $rc = 1 ] && [ ! -e "$W/ran.txt" ]'
"$gate" "$R" "$W" --rounds x -- true > "$T/log" 2>&1; rc=$?
check "a round count that is not a number is a usage error" '[ $rc = 2 ]'

# --- stage-review.sh
fresh stage
git -C "$W" checkout -q -b s1; echo two > "$W/b.txt"; git -C "$W" add b.txt; commit two
git -C "$W" checkout -q -b feat/s2; echo three > "$W/c.txt"; git -C "$W" add c.txt; commit three
"$root/scripts/stage-review.sh" "$R" "$W" main s1 feat/s2 > "$T/log" 2>&1; rc=$?
check "a stack is cut into one diff per slice" \
  '[ $rc = 0 ] && grep -q "b.txt" "$R/diffs/01-s1.diff" && ! grep -q "c.txt" "$R/diffs/01-s1.diff" && grep -q "c.txt" "$R/diffs/02-feat-s2.diff" && ! grep -q "b.txt" "$R/diffs/02-feat-s2.diff" && [ "$(grep -c "^- " "$T/log")" = 2 ]'
"$root/scripts/stage-review.sh" "$R" "$W" main nope > "$T/log" 2>&1; rc=$?
check "a ref that does not exist stops the staging" '[ $rc != 0 ] && grep -q "no such ref" "$T/log"'
git -C "$W" checkout -q s1; echo late > "$W/late.txt"; git -C "$W" add late.txt; commit late
"$root/scripts/stage-review.sh" "$R" "$W" main s1 feat/s2 > "$T/log" 2>&1; rc=$?
check "a slice that does not contain the one below it stops the staging" '[ $rc != 0 ] && grep -q "not an ancestor" "$T/log"'

# --- build-prompt.sh
echo "Brief." > "$R/brief.md"
"$root/scripts/build-prompt.sh" "$R" --headless review > /dev/null
check "a review prompt ends with the read-only lines and the commands" 'grep -q "headless and read-only" "$R/prompt.md" && grep -q "    git diff" "$R/prompt.md"'
"$root/scripts/build-prompt.sh" "$R" --headless build > /dev/null
check "a build prompt ends with the build lines" 'grep -q "Commit your work on the current branch" "$R/prompt.md" && ! grep -q "read-only" "$R/prompt.md"'

# --- quota.sh
"$root/scripts/quota.sh" --for claude-x > "$T/log" 2>&1
check "only the buckets of a model's group are read" '[ "$(grep -c "Claude and GPT" "$T/log")" = 2 ] && ! grep -q Gemini "$T/log"'
check "a five-hour window above the mark does not wait" '"$root/scripts/quota.sh" --wait gemini-x 50 | grep -q "at 90%"'
AGY_STUB_USAGE_FAILS=1 "$root/scripts/quota.sh" > "$T/log" 2>&1; rc=$?
check "a usage call that fails is an error, not an empty answer" '[ $rc = 1 ] && grep -q "agy usage failed" "$T/log"'

echo; if [ $fails = 0 ]; then echo "all passed"; else echo "$fails failed"; fi; exit $fails
