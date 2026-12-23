"""Real A/B test of save mode's command-output limit on your own Claude Code.

Runs the same small tasks with the limit at 30,000 characters (Claude Code's usual)
and at 6,000 (save mode), and writes what each run really used to results.json.
It uses a little of your plan. The 200k chat-summary setting is NOT tested here.
"""
import datetime
import glob
import json
import os
import subprocess
import sys
import tempfile

MODEL = os.environ.get("BENCH_MODEL", "claude-sonnet-5-6")
REPEATS = int(os.environ.get("BENCH_REPEATS", "3"))
LEVEL = os.environ.get("BENCH_LEVEL", "standard")  # or "max": lower limit and medium effort
LIMITS = {"off": 30000, "on": 4000 if LEVEL == "max" else 6000}
EXTRA = {"env": {"CLAUDE_CODE_EFFORT_LEVEL": "medium"}} if LEVEL == "max" else {}
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                   "results-max.json" if LEVEL == "max" else "results.json")

# Each script prints a long log. The question has one right answer.
NOISE = "for i in range({n}): print(f'{{i:05d}} service=worker-{{i % 7}} status=ok latency={{(i * 37) % 251}}ms')"
TASKS = [
    ("error in the middle", "\n".join([NOISE.format(n=200), "print('ERROR code=E4417 disk quota exceeded')",
                                       NOISE.format(n=200)]), "E4417"),
    ("error at the end", "\n".join([NOISE.format(n=400), "print('ERROR code=K2093 connection refused')"]), "K2093"),
    ("short output", "\n".join([NOISE.format(n=20), "print('ERROR code=M7750 bad config')"]), "M7750"),
]
PROMPT = "Run `python3 log.py` and tell me the error code it reports. Reply with the code only."


def find_claude():
    if os.environ.get("CLAUDE_BIN"):
        return os.environ["CLAUDE_BIN"]
    pattern = os.path.expanduser(
        "~/Library/Application Support/Claude/claude-code/*/*/claude.app/Contents/MacOS/claude")
    found = sorted(glob.glob(pattern), key=os.path.getmtime)
    if not found:
        sys.exit("Claude Code wasn't found on this Mac.")
    return found[-1]


def signed_in(claude):
    out = subprocess.run([claude, "auth", "status"], capture_output=True, text=True).stdout
    try:
        return json.loads(out).get("loggedIn") is True
    except ValueError:
        return False


def weighted(usage):
    """Same weighting as the app: typical API price ratios, so an estimate."""
    hour = (usage.get("cache_creation") or {}).get("ephemeral_1h_input_tokens", 0)
    rate = 0.05 if MODEL.startswith(("claude-sonnet-5-", "claude-opus-5-5", "claude-opus-5-6")) else 0.1
    return (usage.get("input_tokens", 0)
            + (usage.get("cache_creation_input_tokens", 0) - hour) * 1.25 + hour * 2
            + usage.get("cache_read_input_tokens", 0) * rate
            + usage.get("output_tokens", 0) * 5)


def run(claude, script, answer, limit, extra):
    with tempfile.TemporaryDirectory() as folder:
        with open(os.path.join(folder, "log.py"), "w") as f:
            f.write(script + "\n")
        done = subprocess.run(
            [claude, "-p", PROMPT, "--model", MODEL, "--setting-sources", "",
             "--settings", json.dumps({"bashOutputMaxChars": limit, **extra}), "--strict-mcp-config",
             "--allowedTools", "Bash(python3 log.py*)", "Bash(grep *)", "Bash(tail *)", "Read", "Grep",
             "--output-format", "stream-json", "--verbose"],
            cwd=folder, capture_output=True, text=True, timeout=300)
    result, seen = None, 0
    for line in done.stdout.splitlines():
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if event.get("type") == "result":
            result = event
        content = (event.get("message") or {}).get("content")
        if event.get("type") == "user" and isinstance(content, list):
            seen += sum(len(json.dumps(b.get("content", ""))) for b in content if b.get("type") == "tool_result")
    if not result or result.get("is_error"):
        sys.exit("A run failed, so nothing was saved: " + str((result or {}).get("result") or done.stderr[-400:]))
    return {"tokens": weighted(result["usage"]), "turns": result.get("num_turns"),
            "output_chars_seen": seen, "right": answer in str(result.get("result"))}


def main():
    claude = find_claude()
    if not signed_in(claude):
        print("Sign in first. Your browser will open.")
        subprocess.run([claude, "auth", "login"])
        if not signed_in(claude):
            sys.exit("Still not signed in, so no test was run.")
    runs = []
    total = len(TASKS) * REPEATS * len(LIMITS)
    for repeat in range(REPEATS):
        for name, script, answer in TASKS:
            for mode, limit in LIMITS.items():
                got = run(claude, script, answer, limit, EXTRA if mode == "on" else {})
                runs.append({"task": name, "mode": mode, **got})
                print(f"{len(runs)}/{total} {name}, save mode {mode}: "
                      f"{got['tokens']:,.0f} tokens, {'right' if got['right'] else 'WRONG'}")

    def summary(mode):
        mine = [r for r in runs if r["mode"] == mode]
        return {"tokens": sum(r["tokens"] for r in mine), "right": sum(r["right"] for r in mine), "runs": len(mine)}

    off, on = summary("off"), summary("on")
    data = {"date": datetime.date.today().isoformat(), "model": MODEL, "off": off, "on": on,
            "saved": 1 - on["tokens"] / off["tokens"], "runs": runs}
    with open(OUT, "w") as f:
        json.dump(data, f, indent=1)
    print(f"\nSave mode used {abs(data['saved']):.0%} {'less' if data['saved'] >= 0 else 'MORE'}. "
          f"Right answers: {on['right']}/{on['runs']} on, {off['right']}/{off['runs']} off.\nSaved to {OUT}")


if __name__ == "__main__":
    main()
