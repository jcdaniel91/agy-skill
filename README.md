# agy skill for Claude Code

A Claude Code skill that hands tasks to Gemini agents through Google's Antigravity CLI (`agy`) in headless mode, then resumes those conversations by ID. Gemini builds in its own git worktree; Claude reviews the result.

A Gemini agent starts with what a Claude agent spawned by the same session starts with: the session's `CLAUDE.md` instructions and its memory index, with a read-only copy of the memory notes. The same brief works for either.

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

Requires `git` and `jq`. Tested with agy 1.5.30 on macOS.

## License

[0BSD](LICENSE): use it for anything, no attribution needed. Provided as is, with no warranty.
