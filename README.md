# agy skill for Claude Code

A Claude Code skill that hands tasks to Gemini agents through Google's Antigravity CLI (`agy`) in headless mode, then resumes those conversations by ID. Gemini builds in its own git worktree; Claude reviews the result.

A Gemini agent starts with what a Claude agent spawned by the same session starts with: the session's `CLAUDE.md` instructions and its memory index, with a read-only copy of the memory notes. The same brief works for either.

## What the scripts do

`SKILL.md` is what Claude reads; the work is in `scripts/`:

- `build-prompt.sh` puts the session's context and the standing lines of a headless run around a brief.
- `fire.sh` runs one headless turn, first or resumed, and ends with a plain verdict: `OK`, `EMPTY` (a denied action ended the turn; it resumes once by itself) or `ERROR`. With `--review` the run is in plan mode, with allow rules written for that run alone.
- `gate-loop.sh` runs your repo's gate on your side (the agent's shell may be sandboxed) and hands each failure back to the same conversation until the gate is green or its rounds run out.
- `stage-review.sh` cuts a stack of branches into one diff per slice; `schemas/review.json` is the shape a review's findings come back in.
- `quota.sh` shows what is left of each quota window your account reports.

Nothing here changes your saved agy settings: a run's permission rules are passed with `--settings` and live in its run folder.

## Install

1. Install and sign in to `agy` (once per machine):
   ```
   curl -fsSL https://antigravity.google/cli/install.sh | bash
   agy login
   ```
2. Clone this repo into your Claude Code skills folder:
   ```
   git clone https://github.com/jcdaniel91/agy-skill.git ~/.claude/skills/agy
   ```
3. In Claude Code, ask it to "hand this to Gemini", or run `/agy`.

Requires `git` and `jq` 1.6 or newer. The scripts run on the bash macOS ships (3.2). Tested with agy 1.5.30 on macOS; not yet tried on Linux. Nothing here assumes a plan: quota windows are read from your account, never hardcoded.

## Test

```
tests/selftest.sh
```

Runs every script against a stand-in `agy`: no sign-in, no quota.

## License

[0BSD](LICENSE): use it for anything, no attribution needed. Provided as is, with no warranty.
