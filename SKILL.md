---
name: agy
description: Farm a task out to a Gemini agent through the Antigravity CLI (`agy -p`, headless), and resume that conversation later by ID. Use when the user asks to hand work to Gemini, Antigravity or agy, or to have a Gemini agent build, research or review something. Gemini runs in its own worktree and starts with the same CLAUDE.md instructions and memory a Claude agent would; scripts fire the run, hand a failing gate back to it and stage a stack for review; Claude reviews what it produces.
---

# agy: Gemini agents from Claude Code

Flags and behavior checked on agy 1.5.30, on macOS (2026-12-13). Where a line below says what a run can or cannot do, that is what was seen there: another version, system or settings file may differ, so trust the verdict `fire.sh` prints over this page. Docs: https://antigravity.google/docs/cli/headless.
Install: `curl -fsSL https://antigravity.google/cli/install.sh | bash` (installs to `~/.local/bin/agy`; it self-updates afterwards).

The scripts are in the `scripts/` folder beside this file (`$S` below; `~/.claude/skills/agy/scripts` when the skill is installed for the user). Each one's usage is the comment at its top.

| Script | What it does |
|---|---|
| `build-prompt.sh` | Brief + your session's context + the standing lines of a headless run → `prompt.md` |
| `fire.sh` | One headless turn, first or resumed, and a plain verdict: `OK`, `EMPTY` or `ERROR` |
| `gate-loop.sh` | Runs the repo's gate on your side and hands each failure back, until it is green |
| `stage-review.sh` | Cuts a stack of branches into one diff file per slice |
| `quota.sh` | What is left of each quota window the account reports |

## 0. Preflight

```bash
command -v agy && agy models && $S/quota.sh
```

- **Not installed, or not signed in:** stop. Have the user run `agy login` in a real terminal (browser OAuth, then paste the code back). A code only works in the process that printed it. A headless run that isn't signed in prints a login URL and waits until the timeout, then fails with `status: ERROR`. Never sign in on the user's behalf.
- **Never hardcode a model.** Pick a slug from `agy models`.
- **Quota depends on the user's plan.** `quota.sh` prints each window the account reports, with the percent left and when it resets; `fire.sh` prints the same before a first turn. Which models draw from which window, and what a turn costs, differ by plan. To learn what a turn costs here, compare the numbers before and after a first small run, and check them before a big one.
- **On macOS, keep the machine awake** for long runs: start a capped `caffeinate -i -t <seconds>` first, or idle sleep can stall the run.

## 1. Worktree: always its own

agy edits files by itself. Give every run its own git worktree next to the repo, never a checkout you or another agent is using:

```bash
git -C <repo> worktree add ../<repo-name>-agy-<slug> -b agy/<slug> <base>
```

A review run changes nothing, but it still gets a worktree, checked out at the tip it reviews: the working directory is the workspace.

## 2. Brief

Write it as a self-contained task: goal, files, scope, what is out of scope or already ruled out. Gemini knows nothing about this conversation. Put it in a per-run folder (the session scratchpad if there is one), `<tmp>/agy-<slug>/brief.md`, and keep that folder until the conversation is finished: every script reads and writes there.

- **Name only paths the run can read:** its worktree, the run folder, and folders you pass with `--add-dir`. Copy anything else into the run folder first. Put a path in backticks when it holds a space.
- **Say what the report must hold.** For a build: what changed, what was skipped, what is unsure. For a review: see section 6.

## 3. Prompt: the brief, plus what a Claude agent would start with

```bash
$S/build-prompt.sh <tmp>/agy-<slug> --headless build \
  --memory <your memory folder> \
  --instructions ~/.claude/CLAUDE.md --instructions <project>/CLAUDE.md
```

- **`--headless build` or `--headless review`** ends the task with the standing lines of a headless run: do the whole task in one turn, commit on the current branch only, the shell may be sandboxed, the gate is run for you, stop processes by PID (build); or change nothing, read only the named folders, run only the listed commands (review). Don't repeat them in the brief.
- **Use your own session's context, whatever repo Gemini will work in.** A Claude agent you spawn starts with your session's `CLAUDE.md` instructions and your memory index; Gemini starts with neither. Pass your memory folder (your system prompt names it) and each `CLAUDE.md` that was loaded into your context. Leave out `--memory` when this session has no memory, and any `CLAUDE.md` that does not exist.
- **It writes `prompt.md` and copies the memory folder to `memory/`**, both in the run folder. Gemini reads the copy, so nothing it writes can reach the real memory.
- **Leave out what Gemini already gets.** If the user's agy setup loads one of these by itself (a rules file that mirrors `CLAUDE.md`, a session hook that loads memory), drop that option, or it arrives twice.

## 4. Fire

Run it in the background (Bash `run_in_background: true`):

```bash
$S/fire.sh <tmp>/agy-<slug> <worktree> --model <slug>             # a build
$S/fire.sh <tmp>/agy-<slug> <worktree> --model <slug> --review    # a read-only run
```

It sends `prompt.md`, writes `out.json`, `err.log` and `conversation_id` into the run folder, and ends with one line:

```
fire: OK  file=out.json  conversation=<id>  tokens=<n>
```

- **`OK` (exit 0):** `status` is `SUCCESS` and there is an answer. Read it: `jq -r .response out.json`.
- **`EMPTY` (exit 10):** `SUCCESS` with nothing in it. A denied action ended the turn; the denial is in `err.log`. `fire.sh` has already resumed once with a message that says what the run may read and run (`--no-retry` turns that off), so a second empty answer needs you: read `err.log`, then resume with `--allow '<rule>'` for what it names (section 7).
- **`ERROR` (exit 11):** any other status (`WAITING`, `INTERRUPTED`, `CANCELED`, `ERROR`, `INVALID`, `RUNNING`), or no output. Not retried. Exit 1 means it never fired (no prompt, no conversation, `agy` missing), exit 2 a usage error.
- **A build** runs in the user's default permission mode: `fire.sh` passes none. That is `auto` unless their settings say otherwise. Seen in `auto`: edits and commits inside the worktree work, reads outside it are allowed, and the shell is sandboxed (no network, `docker` fails). So don't count on the agent to run a gate that needs either; run the gate yourself (section 5).
- **`--review`** runs in `--mode plan`, where every read outside the workspace and every shell command is denied unless a rule allows it. `fire.sh` writes those rules for this run only: its file tools may read the worktree, the run folder and each `--add-dir`, and its shell may run the commands listed in `scripts/lib.sh` (`git log`, `git diff`, `git show`, `cat`, `grep`, …). It refuses to fire (exit 3) when the brief names a path on disk outside those folders (system folders such as `/usr` and `/etc` aside), since that read would end the turn.
- **A review run is guarded, not confined.** The command rules match by prefix: they stop a reviewer from running a build or a test by accident, but `cat` takes any path and `git diff --output=<file>` writes one. Don't treat `--review` as a sandbox for work you don't trust.
- **`--allow '<rule>'`** adds a rule to this run: `read_file(/abs/dir)`, `write_file(/abs/dir)`, `command(<prefix>)`, `command(regex:<pattern>)`. The rules go to the CLI as `--settings <run folder>/settings.json`; the user's own saved settings (`~/.gemini/antigravity-cli/settings.json` by default) are never touched. Whether the two merge or the run's file replaces the saved one is not measured: if the user keeps rules there, check before relying on them.
- **`--schema <file>`** asks for an answer in that JSON shape; it arrives parsed in `out.json` under `structured_output`. An answer without it counts as `EMPTY`.
- **`--timeout`** defaults to `20m` (the CLI's own default is no limit). Heavy models can take minutes per turn.
- **Never pass `--dangerously-skip-permissions`** unless the user says so for that run.

## 5. A build: run the gate yourself, in a loop

```bash
$S/fire.sh <run> <worktree> --model <slug> && \
$S/gate-loop.sh <run> <worktree> --rounds 3 -- <the repo's gate command>
```

`gate-loop.sh` runs the gate in the worktree with your tools (docker, network, caches). A red gate goes back to the same conversation with the end of its output; so does work left uncommitted. It stops at `gate: GREEN in round N` (exit 0), at `gate: RED after N rounds` (exit 20), at `gate: PASSES, but work is still uncommitted` (exit 21: often a file the gate itself writes and the repo does not ignore), or with `fire.sh`'s exit code when a turn fails. Logs are `gate-N.log`, the messages it sent `gate-N-message.md`.

- **Green is the gate's word, not a review.** Read the diff in the worktree yourself and review it like any other contributor's work. Gemini's report is a claim, not proof. If a separate reviewer looks at it, give them the code, not the report.
- **Red after the rounds:** stop handing it back. Read `gate-N.log` and decide: a sharper message by hand (section 7), or take the slice over.

## 6. A review: staged diffs, a read-only run, findings in a fixed shape

```bash
$S/stage-review.sh <run> <repo> <base> <branch>...   # prints a DIFFS block: paste it into the brief
$S/build-prompt.sh <run> --headless review [--memory ...] [--instructions ...]
$S/fire.sh <run> <worktree> --model <slug> --review --schema $S/../schemas/review.json
jq .structured_output <run>/out.json
```

- **One diff per slice,** each branch against the one before it, tip to tip, in `<run>/diffs/`. Name `origin/<branch>` to review what is pushed. A branch that does not contain the one before it is refused: merge the fix up the stack first.
- **`schemas/review.json`** is a list of findings (`grade`: MUST, SHOULD, NIT or QUESTION; `slice`, `file`, `line`, `problem`, `case`), plus `clean_slices` and `not_checked`. Say in the brief what each grade means for this review, or pass a schema of your own.
- **It cannot run code.** A reviewer that needs to run a test gets the exact command through `--allow 'command(<prefix>)'`, and only on the user's word.
- **Keep the reviewer blind:** the brief holds the diffs and the standards, not who built the work or what you think of it.
- **Check a finding before you act on it.** A review is a claim too.

## 7. Resume

```bash
$S/fire.sh <run> <worktree> --resume <message file> [--allow '<rule>']...
```

- **Always by ID.** `fire.sh` reads it from `<run>/conversation_id` and passes the first turn's mode, schema and permission rules again: a resume is a new process, and without them a review run loses its allow rules. It writes `out-r1.json`, `out-r2.json`, … `--allow` on a resume widens the run from then on; the model, the mode and the schema are fixed by the first turn. By hand it is `agy -p "<follow-up>" --conversation <id>`. Never use `--continue` or `-c`: it picks the most recent conversation, which may belong to a different run.
- **Keep the ID.** If the work outlives this session, record it somewhere durable (a note, the PR, memory). A lost ID is a lost conversation.
- **Resumed, not running:** each call loads the conversation, does one turn and exits. Nothing happens between calls.
- **Send only the follow-up.** The conversation keeps the first turn's context and its added folders. The run folder must still be on disk.
- **Live back-and-forth** in one process uses `--input-format stream-json --output-format stream-json` (no `-p`). The scripts don't cover it; use it only when per-call resume is too slow.
- **One machine only.** Conversations are saved locally (`~/.gemini/antigravity-cli/conversations/` by default), so one started on one machine can't be resumed on another. `num_turns` and `usage` add up across resumes. `agy conversations clean` deletes old ones.

## 8. Clean up

Never let agy push its branch. Once you've reviewed the work, push it and open the PR yourself (or hand it on). Remove a worktree only on the user's word: another session may still be using it.

## Changing this skill

`tests/selftest.sh` runs every script against a stand-in `agy` (no sign-in, no quota). Run it after any change to `scripts/`.
