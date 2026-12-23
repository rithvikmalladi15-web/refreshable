#!/usr/bin/env python3
"""Refreshable connector for Claude Code (an MCP server over stdin/stdout).

What it reads:  Claude Code's own logs, settings.json, and saved plan limits.
What it keeps:  token counts and model names. Never your chat text.
What it writes: two settings in settings.json, only when you ask for save mode.
It makes no network requests. Claude sees the totals it returns.
"""
import glob
import json
import os
import shutil
import sys
import time

WINDOW_KEY, WINDOW = "CLAUDE_CODE_AUTO_COMPACT_WINDOW", "200000"
OUTPUT_KEY, OUTPUT = "bashOutputMaxChars", 6000


def claude_dir():
    return os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude")


def read_settings():
    path = os.path.join(claude_dir(), "settings.json")
    if not os.path.exists(path):
        return {}
    with open(path, encoding="utf-8") as handle:
        settings = json.load(handle)
    if not isinstance(settings, dict) or not isinstance(settings.get("env", {}), dict):
        raise ValueError("settings.json isn't in the expected form, so nothing was changed.")
    return settings


def is_saving(settings):
    return settings.get("env", {}).get(WINDOW_KEY) == WINDOW and OUTPUT_KEY in settings


def set_save_mode(on):
    settings = read_settings()
    env = dict(settings.get("env", {}))
    if env.get(WINDOW_KEY) not in (None, WINDOW):
        return f"You already set a compact window of {env[WINDOW_KEY]}. It was left as it is."
    was_saving = is_saving(settings)
    if on:
        env[WINDOW_KEY] = WINDOW
        settings.setdefault(OUTPUT_KEY, OUTPUT)  # a limit you chose is never overwritten
    else:
        env.pop(WINDOW_KEY, None)
        if settings.get(OUTPUT_KEY) == OUTPUT:
            del settings[OUTPUT_KEY]
    if env:
        settings["env"] = env
    else:
        settings.pop("env", None)

    path = os.path.join(claude_dir(), "settings.json")
    folder = os.path.join(claude_dir(), "refreshable")
    os.makedirs(folder, exist_ok=True)
    if on and not was_saving and os.path.exists(path):
        shutil.copy2(path, os.path.join(folder, "settings.before-saver.json"))
    with open(path + ".tmp", "w", encoding="utf-8") as handle:
        json.dump(settings, handle, indent=2)
    if os.path.exists(path):
        shutil.copymode(path, path + ".tmp")
    os.replace(path + ".tmp", path)
    note = ("Save mode is on. Long chats are summarised sooner, which can lose some detail."
            if on else "Save mode is off.")
    return note + " Restart Claude Code to apply it. How much it saves hasn't been measured."


def records():
    """(time, model, tokens, re-read, weighted) for each reply in the last 30 days."""
    start = time.time() - 30 * 86400
    seen = set()
    for path in glob.glob(os.path.join(claude_dir(), "projects", "**", "*.jsonl"), recursive=True):
        try:
            if os.path.getmtime(path) < start:
                continue
            with open(path, encoding="utf-8", errors="replace") as handle:
                for line in handle:
                    if '"usage"' not in line:
                        continue
                    try:
                        entry = json.loads(line)
                        message = entry["message"]
                        usage, model, ident = message["usage"], str(message.get("model")), message["id"]
                        when = iso(entry["timestamp"])
                        tokens = sum(usage.get(k) or 0 for k in (
                            "input_tokens", "cache_creation_input_tokens",
                            "cache_read_input_tokens", "output_tokens"))
                    except (ValueError, KeyError, TypeError, AttributeError):
                        continue
                    if when >= start and ident not in seen and model != "<synthetic>":
                        seen.add(ident)
                        yield when, model, tokens, usage.get("cache_read_input_tokens") or 0, weigh(usage, model)
        except OSError:
            continue


def weigh(usage, model):
    """In the model's input tokens: cache reads count for less, output for more."""
    name = model.replace("claude-", "", 1)
    cheap = ("fable-5-1", "fable-5-2"), ("opus-5-5", "opus-5-6", "sonnet-5-5", "sonnet-5-6")
    rate = .025 if name.startswith(cheap[0]) else .05 if name.startswith(cheap[1]) else .1
    hour = (usage.get("cache_creation") or {}).get("ephemeral_1h_input_tokens") or 0
    return ((usage.get("input_tokens") or 0)
            + ((usage.get("cache_creation_input_tokens") or 0) - hour) * 1.25 + hour * 2
            + (usage.get("cache_read_input_tokens") or 0) * rate
            + (usage.get("output_tokens") or 0) * 5)


def iso(stamp):
    from datetime import datetime
    return datetime.fromisoformat(stamp.replace("Z", "+00:00")).timestamp()


def amount(n):
    return f"{n / 1e6:.1f}M" if n >= 1e6 else f"{n / 1e3:.1f}K" if n >= 1e3 else str(n)


def usage_report():
    now = time.time()
    rows = list(records())
    lines = []
    for label, seconds in (("Last 5 hours", 5 * 3600), ("Last 7 days", 7 * 86400), ("Last 30 days", 30 * 86400)):
        inside = [r for r in rows if r[0] > now - seconds]
        lines.append(f"{label}: {amount(sum(r[2] for r in inside))} tokens, {len(inside)} requests "
                     f"({amount(round(sum(r[4] for r in inside)))} weighted)")
    if rows:
        lines.append("\nBy model, last 30 days:")
        models = {}
        for _, model, tokens, reread, _ in rows:
            total = models.setdefault(model, [0, 0, 0])
            total[0] += tokens
            total[1] += 1
            total[2] += reread
        for model, (tokens, count, reread) in sorted(models.items(), key=lambda m: -m[1][0]):
            share = round(100 * reread / tokens) if tokens else 0
            lines.append(f"- {model}: {amount(tokens)} tokens, {count} requests, {share}% of them re-read from cache")
    else:
        lines.append("No Claude Code logs from the last 30 days were found.")
    lines.append("Counted from this computer's logs, not your plan limit. Weighted is the estimate the "
                 "Mac app shows: cache re-reads count for less and output for more.")

    lines.append("\nPlan limits: " + limits(now))
    try:
        lines.append("Save mode: " + ("on" if is_saving(read_settings()) else "off"))
    except (OSError, ValueError):
        lines.append("Save mode: unknown, settings.json couldn't be read")
    return "\n".join(lines)


def limits(now):
    """Only the figures the Refreshable status line saved. A reset window is left out."""
    path = os.path.join(claude_dir(), "refreshable", "limits.json")
    try:
        with open(path, encoding="utf-8") as handle:
            data = json.load(handle)
        found = [f"{name} {data[key]['used_percentage']:.0f}% used"
                 for key, name in (("five_hour", "session"), ("seven_day", "week"))
                 if data.get(key) and data[key]["resets_at"] > now]
        age = int((now - os.path.getmtime(path)) / 60)
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return "unavailable"
    return ", ".join(found) + f" (saved {age} minutes ago)" if found else "unavailable"


TOOLS = [
    {"name": "get_usage",
     "description": "Show Claude Code token use on this computer: last 5 hours, 7 days and 30 days, and by model.",
     "inputSchema": {"type": "object", "properties": {}},
     "annotations": {"readOnlyHint": True, "openWorldHint": False}},
    {"name": "set_save_mode",
     "description": "Turn save mode on or off by changing two settings in settings.json. Only use when the user asks.",
     "inputSchema": {"type": "object", "properties": {"on": {"type": "boolean"}}, "required": ["on"]},
     "annotations": {"readOnlyHint": False, "destructiveHint": False, "openWorldHint": False}},
]


def answer(method, params):
    if method == "initialize":
        return {"protocolVersion": params.get("protocolVersion", "2025-06-18"),
                "capabilities": {"tools": {}}, "serverInfo": {"name": "refreshable", "version": "1.0.0"}}
    if method == "tools/list":
        return {"tools": TOOLS}
    if method == "ping":
        return {}
    if method == "tools/call":
        name, args = params.get("name"), params.get("arguments") or {}
        try:
            if name == "get_usage":
                text = usage_report()
            elif name == "set_save_mode" and isinstance(args.get("on"), bool):
                text = set_save_mode(args["on"])
            else:
                return {"content": [{"type": "text", "text": "Unknown tool or missing input."}], "isError": True}
        except (OSError, ValueError) as error:
            return {"content": [{"type": "text", "text": f"That didn't work: {error}"}], "isError": True}
        return {"content": [{"type": "text", "text": text}]}
    return None


def main():
    for line in sys.stdin:
        try:
            request = json.loads(line)
            ident, method = request.get("id"), request.get("method")
        except (ValueError, AttributeError):
            continue
        if ident is None:  # a notification; nothing to send back
            continue
        result = answer(method, request.get("params") or {})
        reply = {"jsonrpc": "2.0", "id": ident}
        if result is None:
            reply["error"] = {"code": -32601, "message": "Method not found"}
        else:
            reply["result"] = result
        print(json.dumps(reply), flush=True)


if __name__ == "__main__":
    main()
