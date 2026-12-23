"""A/B test of save mode's chat-summary setting (200k) on one long chat.

Both runs do the same work: read FILES long files one at a time, then answer
questions about earlier ones. The only difference is CLAUDE_CODE_AUTO_COMPACT_WINDOW.
The plan was fixed before the first real run. It uses a fair amount of your plan.
"""
import datetime
import json
import os
import random
import subprocess
import sys
import tempfile

from bench import MODEL, find_claude

FILES = int(os.environ.get("BENCH_FILES", "20"))
QUESTIONS = int(os.environ.get("BENCH_QUESTIONS", "10"))
LINES = int(os.environ.get("BENCH_LINES", "600"))
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "results-longchat.json")


def make_files(folder):
    """The same files every time: filler records with one release code each."""
    rng = random.Random(7)
    codes = []
    for n in range(1, FILES + 1):
        code = f"R{rng.randrange(10000, 99999)}"
        lines = [f"{i:04d} job=sync-{rng.randrange(97)} region=r{rng.randrange(12)} "
                 f"state=done ms={rng.randrange(9000)}" for i in range(LINES)]
        lines.insert(rng.randrange(LINES // 4, 3 * LINES // 4), f"release code for this file: {code}")
        with open(os.path.join(folder, f"notes_{n:02d}.txt"), "w") as f:
            f.write("\n".join(lines) + "\n")
        codes.append(code)
    return codes


def prompts(codes):
    asked = [(f"Read notes_{n:02d}.txt in full, once. Reply with its release code only.", code)
             for n, code in enumerate(codes, 1)]
    rng = random.Random(11)
    for n in rng.choices(range(1, FILES + 1), k=QUESTIONS):
        asked.append((f"What was the release code in notes_{n:02d}.txt? Reply with the code only.", codes[n - 1]))
    return asked


def run(claude, window):
    env = {k: v for k, v in os.environ.items()
           if k not in ("CLAUDE_CODE_AUTO_COMPACT_WINDOW", "CLAUDE_CODE_EFFORT_LEVEL")}
    extra = {"CLAUDE_CODE_AUTO_COMPACT_WINDOW": window} if window else {}
    with tempfile.TemporaryDirectory() as folder:
        codes = make_files(folder)
        proc = subprocess.Popen(
            [claude, "-p", "--model", MODEL, "--setting-sources", "", "--settings", json.dumps({"env": extra}),
             "--strict-mcp-config", "--allowedTools", "Read", "Grep", "--max-budget-usd", "12",
             "--input-format", "stream-json", "--output-format", "stream-json", "--verbose"],
            cwd=folder, env={**env, **extra}, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        right, compactions, result, peak = 0, 0, None, 0
        for number, (prompt, code) in enumerate(prompts(codes), 1):
            proc.stdin.write(json.dumps({"type": "user", "message": {"role": "user", "content": prompt}}) + "\n")
            proc.stdin.flush()
            for line in proc.stdout:
                event = json.loads(line)
                if event.get("subtype") == "compact_boundary":
                    compactions += 1
                usage = (event.get("message") or {}).get("usage")
                if event.get("type") == "assistant" and usage:
                    peak = max(peak, sum(usage.get(k, 0) for k in
                                         ("input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens")))
                if event.get("type") == "result":
                    result = event
                    break
            else:
                sys.exit("Claude Code stopped early.")
            if result.get("is_error"):
                sys.exit(f"Turn {number} failed: {result.get('result') or result.get('subtype')}")
            right += code in str(result.get("result"))
            print(f"window {window or 'default'} turn {number}: chat {peak:,} peak, "
                  f"${result['total_cost_usd']:.2f} so far, {compactions} summaries", flush=True)
        proc.stdin.close()
        proc.wait()
    return {"cost": result["total_cost_usd"], "right": right, "asked": FILES + QUESTIONS,
            "summaries": compactions, "peak_chat": peak, "model_usage": result.get("modelUsage")}


def main():
    claude = find_claude()
    off, on = run(claude, None), run(claude, "200000")
    data = {"date": datetime.date.today().isoformat(), "model": MODEL, "files": FILES, "questions": QUESTIONS,
            "lines": LINES, "off": off, "on": on, "saved": 1 - on["cost"] / off["cost"]}
    with open(OUT, "w") as f:
        json.dump(data, f, indent=1)
    print(f"\nOff ${off['cost']:.2f}, 200k ${on['cost']:.2f}: saved {data['saved']:.0%}. "
          f"Right {on['right']}/{on['asked']} on, {off['right']}/{off['asked']} off. Saved to {OUT}")


if __name__ == "__main__":
    main()
