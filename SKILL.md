---
name: agy
description: Farm a task out to a Gemini agent through the Antigravity CLI (`agy -p`, headless), and resume that conversation later by ID. Use when the user asks to hand work to Gemini, Antigravity or agy, or to have a Gemini agent build, research or review something. Gemini runs in its own worktree and starts with the same CLAUDE.md instructions and memory a Claude agent would; Claude reviews what it produces.
---

# agy: Gemini agents from Claude Code

Flags checked against `agy --help` on 1.5.30 (2026-12-12). Docs: https://antigravity.google/docs/cli/headless.
Install: `curl -fsSL https://antigravity.google/cli/install.sh | bash` (installs to `~/.local/bin/agy`; it self-updates afterwards).

## 0. Preflight

```bash
command -v agy && agy models
```

- **Not installed, or not signed in:** stop. Have the user run `agy login` in a real terminal (browser OAuth, then paste the code back). A code only works in the process that printed it. A headless run that isn't signed in prints a login URL and waits until `--print-timeout`, then fails with `status: ERROR`. Never sign in on the user's behalf.
- **Never hardcode a model.** Pick a slug from `agy models`. Check the quota with `agy usage` before a big run (Gemini has a weekly and a five-hour limit).
- **On macOS, keep the machine awake** for long runs: start a capped `caffeinate -i -t <seconds>` first, or idle sleep can stall the run.

## 1. Worktree: always its own

agy edits files by itself. Give every run its own git worktree next to the repo, never a checkout you or another agent is using:

```bash
git -C <repo> worktree add ../<repo-name>-agy-<slug> -b agy/<slug> <base>
```

The working directory is the workspace (verified), so `cd` into the worktree; `--add-dir <path>` adds more.

## 2. Brief

Write it as a self-contained task: goal, files, scope, what is out of scope or already ruled out. Gemini knows nothing about this conversation. Put it in a file in a per-run temp folder (the session scratchpad if there is one), `<tmp>/agy-<slug>/brief.md`. Keep that folder until the conversation is finished. Always include these lines:

- Commit on the current branch only. Never push, never switch branches, never touch other worktrees.
- Stop processes by PID, never with `pkill`.
- End with a short report: what changed, what was skipped, what is unsure.

## 3. Context: what a Claude agent would start with

A Claude agent you spawn starts with your session's `CLAUDE.md` instructions and your memory index. Gemini starts with neither, so hand both over. That way the same brief works for either kind of agent:

```bash
~/.claude/skills/agy/scripts/build-prompt.sh <tmp>/agy-<slug> \
  --memory <your memory folder> \
  --instructions ~/.claude/CLAUDE.md --instructions <project>/CLAUDE.md
```

- **Use your own session's context, whatever repo Gemini will work in.** Pass your memory folder (your system prompt names it) and each `CLAUDE.md` that was loaded into your context (their paths are shown with their contents). Memory follows the session that spawns the agent, not the folder the agent works in. Leave out `--memory` when this session has no memory, and any `CLAUDE.md` that does not exist.
- **It writes `prompt.md`** (the context, then the brief) **and copies the memory folder to `memory/`**, both in the run folder. Gemini reads the copy, so nothing it writes can reach the real memory.
- **Leave out what Gemini already gets.** If the user's agy setup loads one of these by itself (a rules file that mirrors `CLAUDE.md`, a session hook that loads memory), drop that option, or it arrives twice.

## 4. Fire

Run it in the background (Bash `run_in_background: true`):

```bash
cd <worktree> && agy -p "$(cat <tmp>/agy-<slug>/prompt.md)" \
  --add-dir <tmp>/agy-<slug>/memory \
  --output-format json --model <slug> --print-timeout 20m \
  > <tmp>/agy-<slug>/out.json 2> <tmp>/agy-<slug>/err.log
```

- **`--add-dir <tmp>/agy-<slug>/memory`** lets it open the memory notes; without it a headless read outside the worktree is denied. Leave it out when you built the prompt without `--memory`.
- **Permission mode:** leave the default (`auto` since v1.5.7: edits inside the workspace and safe commands run, risky ones are denied). `--mode` takes `accept-edits`, `auto` or `plan`; use `plan` for a read-only research run. **Never pass `--dangerously-skip-permissions`** unless the user says so for that run.
- **Allow-lists** live in `~/.gemini/antigravity-cli/settings.json` → `permissions.allow` (e.g. `"command(regex:npm run (build|lint|test))"`). Change them only on the user's word.
- **Timeout:** `--print-timeout` defaults to no limit. Always set one; heavy models can take minutes per turn.

## 5. Read the result

```bash
jq '{status, conversation_id, num_turns, usage, error}' out.json; jq -r .response out.json; cat err.log
```

- **Only `"status": "SUCCESS"` is done.** `WAITING`, `INTERRUPTED`, `CANCELED`, `ERROR`, `INVALID` and `RUNNING` are not.
- **A denied tool action still exits 0.** The denial only shows in `err.log`. Read it every time, or the run will look finished when it wasn't.
- **An empty `response` with `SUCCESS`** means a denied action stopped the turn (seen with `--mode plan`, where even a read-only shell command is denied). Resume and tell it: no shell commands, read files with its file tools. Files outside the worktree need `--add-dir <path>`.
- **Its report is a claim, not proof.** Read the diff in the worktree yourself and review it like any other contributor's work. If a separate reviewer looks at it, give them the code, not Gemini's report.

## 6. Resume

```bash
agy -p "<follow-up>" --conversation <conversation_id> --output-format json --print-timeout 20m
```

- **Always resume by ID** (`--conversation`, alias `-r` / `--resume`). `agy conversations list` shows saved ones. Never use `--continue` or `-c`: it picks the most recent conversation, which may belong to a different run.
- **Write the ID down** in `<tmp>/agy-<slug>/conversation_id`. If the work outlives this session, record it somewhere durable (a note, the PR, memory). A lost ID is a lost conversation.
- **Resumed, not running:** each call is a fresh process that loads the conversation, does one turn and exits. Nothing happens between calls.
- **Send only the follow-up.** The conversation keeps the first turn's context and its added folders (verified), so a resume needs neither `prompt.md` nor `--add-dir` again. The memory copy must still be on disk.
- **One machine only.** Conversations are saved locally in `~/.gemini/antigravity-cli/conversations/` (verified), so a conversation started on one machine can't be resumed on another. `num_turns` and `usage` add up across resumes. `agy conversations clean` deletes old ones.
- **Live back-and-forth** in one process uses `--input-format stream-json --output-format stream-json` (no `-p`). Use it only when per-call resume is too slow.

## 7. Clean up

Never let agy push its branch. Once you've reviewed the work, push it and open the PR yourself (or hand it on). Remove a worktree only on the user's word: another session may still be using it.
