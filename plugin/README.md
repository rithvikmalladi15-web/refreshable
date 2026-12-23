# Refreshable connector

Ask Claude Code "how much have I used?" and get token counts for the last 5 hours, 7 days and 30 days, split by model. Ask it to "turn save mode on" and it changes two settings.

## What it touches

- Reads `~/.claude/projects` logs for token counts and model names, plus `settings.json` and saved plan limits.
- Writes `settings.json` only when you ask for save mode, and keeps a backup.
- Makes no network requests. The totals it returns become part of your chat, so Claude sees them.

The whole thing is one file: `mcp.py`. It needs `python3`.

## Install, in Claude Code

    /plugin marketplace add rithvikmalladi15-web/refreshable
    /plugin install refreshable@refreshable

Remove it with `/plugin uninstall refreshable@refreshable`. Turn save mode off first if you turned it on.

Not affiliated with Anthropic.
