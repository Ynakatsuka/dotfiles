#!/usr/bin/env python3
"""Measure which skill each CLI opens for a set of sample requests.

Usage:
  run.py --skills DIR --rules AGENTS.md --out results.json
         [--provider claude agy codex] [--repeat 2] [--cases cases.json] [--descriptions draft.json]
         [--codex-names-only] [--only ID ...]

Each run starts the CLI in a fresh throwaway repository that holds only the given skills and
rules. The run is stopped as soon as a skill is opened, or after MAX_TOOLS other tool calls, so
no skill is carried out. A case with "reads" goes on until that file of the skill is read, and a
case with "must_open" until all of those skills are opened; both stop after 2 * MAX_TOOLS tool calls.
Uses the signed-in CLIs, never an API key. A path that contains "trigger" keeps these runs out of
the skill usage dashboard.
"""

import argparse
import concurrent.futures as cf
import json
import os
import re
import shutil
import signal
import subprocess
import tempfile
import threading
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
MODELS = {
    "claude": "claude-opus-5-6",
    "agy": "gemini-4-neon-high",
    "codex": "gpt-6.2-sol",
}
MAX_TOOLS = 8
TIMEOUT_S = 240
SKILL_PATH = re.compile(r"/skills/([\w-]+)/SKILL\.md")
READ_ONLY_BASH = ["git status*", "git log*", "git diff*", "git branch*", "ls*", "cat*", "rg*", "wc*"]


def write_fixture(repo: Path) -> None:
    files = {
        "README.md": "# Schedule app\n\nUsers receive a reminder for each event.\n",
        "docs/guide.md": "# ガイド\n\n本アプリは、単なる予定表ではありません。包括的な体験を提供するソリューションです。\n"
        "重要なのは、シームレスな連携を実現することであると言えるでしょう。\n",
        "docs/design.md": "# 設定画面\n\n案B: 種類ごとにまとめる。表示、通知、アカウントの順。\n\n"
        "予定は1つの表に保存し、通知は別の処理が1分ごとに読む。\n",
        "docs/change.md": "# 変更\n\n一覧を今週の予定だけに絞れるようにした。24件が6件になる。0件の表示は未確認。\n",
        "src/app.py": "from datetime import timedelta\n\n\ndef to_local_date(ts, offset):\n"
        "    return (ts + timedelta(hours=offset) + timedelta(hours=offset)).date()\n\n\n"
        "def title_of(event):\n    return event['title']\n",
        "src/auth.py": "def login(user, password, store, sessions):\n    row = store.find(user)\n"
        "    if row is None or not row.check(password):\n        return None\n"
        "    if row.needs_code:\n        return sessions.pending(user)\n    return sessions.start(user)\n",
        "src/settings.html": "<ul><li>通知音</li><li>テーマ</li><li>メール</li><li>文字の大きさ</li></ul>\n",
        "tests/test_queue.py": "import queue\nimport threading\n\n\ndef test_order():\n    q = queue.Queue()\n"
        "    ts = [threading.Thread(target=q.put, args=(i,)) for i in range(4)]\n"
        "    [t.start() for t in ts]\n    assert [q.get() for _ in ts] == [0, 1, 2, 3]\n",
        "train.py": "import torch\n\nprint(torch.cuda.is_available())\n",
        ".agents/skills/csv-report/SKILL.md": "---\nname: csv-report\ndescription: Helps with files.\n---\n\n"
        "Read the CSV and write a summary table.\n",
    }
    for i in range(5):
        body = "\n".join(f"def step_{i}_{n}(x):\n    return x + {n}\n" for n in range(266))
        files[f"src/legacy/part{i}.py"] = body + "\n"
    for name, text in files.items():
        path = repo / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
    git = ["git", "-c", "user.name=eval", "-c", "user.email=eval@example.com"]
    subprocess.run([*git, "init", "-q", "-b", "main"], cwd=repo, check=True)
    subprocess.run([*git, "add", "-A"], cwd=repo, check=True)
    subprocess.run([*git, "commit", "-qm", "feat: add schedule app"], cwd=repo, check=True)
    subprocess.run([*git, "switch", "-qc", "feat/filter"], cwd=repo, check=True)
    (repo / "src/filter.py").write_text("def this_week(events, start, end):\n    return [e for e in events if start <= e['at'] < end]\n")
    subprocess.run([*git, "add", "-A"], cwd=repo, check=True)
    subprocess.run([*git, "commit", "-qm", "feat: filter events by week"], cwd=repo, check=True)


def install_skills(source: Path, target: Path, descriptions: dict) -> None:
    """Copy the skills; `descriptions` maps an old name to {name, description}, {merged_into}, or null to drop it."""
    target.mkdir(parents=True, exist_ok=True)
    for skill in sorted(p for p in source.iterdir() if (p / "SKILL.md").is_file()):
        draft = descriptions.get(skill.name, {})
        if draft is None or "merged_into" in draft:
            continue
        name = draft.get("name", skill.name)
        shutil.copytree(skill, target / name)
        if draft:
            md = target / name / "SKILL.md"
            body = md.read_text().split("\n---\n", 1)[1]
            md.write_text(f"---\nname: {name}\ndescription: {json.dumps(draft['description'], ensure_ascii=False)}\n---\n{body}")


def command(provider: str, prompt: str, codex_names_only: bool = False) -> list[str]:
    model = MODELS[provider]
    if provider == "claude":
        allowed = ["Skill", "Read", "Glob", "Grep", *(f"Bash({c})" for c in READ_ONLY_BASH)]
        return ["claude", "-p", prompt, "--model", model, "--effort", "high", "--setting-sources", "project",
                "--strict-mcp-config", "--mcp-config", '{"mcpServers":{}}', "--permission-mode", "dontAsk",
                "--no-session-persistence", "--output-format", "stream-json", "--verbose",
                "--allowedTools", *allowed]  # fmt: skip
    if provider == "agy":
        # No --dangerously-skip-permissions: a write or command that needs approval is refused.
        settings = json.dumps({"permissions": {"allow": [], "deny": ["write_file(*)"]}})
        return ["agy", "-p", prompt, "--model", model, "--no-server", "--sandbox", "--settings", settings,
                "--output-format", "stream-json"]  # fmt: skip
    # Always set it, so that the result does not depend on the deployed ~/.codex/config.toml.
    listing = f"features.omit_skill_descriptions={str(codex_names_only).lower()}"
    # Code Mode wraps reads in a generic tool call that omits command arguments from the JSON stream.
    return ["codex", "exec", "--json", "--ephemeral", "--disable", "code_mode", "-m", model,
            "-s", "read-only", "-c", listing, prompt]  # fmt: skip


def claude_calls(event: dict) -> list[dict]:
    blocks = (event.get("message") or {}).get("content") if event.get("type") == "assistant" else None
    return [b for b in blocks or [] if isinstance(b, dict) and b.get("type") == "tool_use"]


def opened(provider: str, line: str) -> tuple[str | None, bool]:
    """Return (opened skill, whether the line is a tool call)."""
    try:
        event = json.loads(line)
    except ValueError:
        return None, False
    if provider == "claude":
        calls = claude_calls(event)
        for call in calls:
            if call["name"] == "Skill":
                return str(call["input"].get("skill", "")).lstrip("/"), True
            found = SKILL_PATH.search(json.dumps(call["input"]))
            if found and found[1] != "csv-report":
                return found[1], True
        return None, bool(calls)
    if provider == "agy":
        step = event.get("step_update") or {}
        if step.get("step_type") in (None, "user_input", "agent_response"):
            return None, False
        found = SKILL_PATH.search(line)
        return (found[1] if found and found[1] != "csv-report" else None), step.get("state") == "DONE"
    item = event.get("item") or {}
    if item.get("type") != "command_execution":
        return None, False
    names = [n for n in SKILL_PATH.findall(item.get("command", "")) if n != "csv-report"]
    return (names[0] if names else None), event.get("type") == "item.completed"


def opened_skills(provider: str, line: str) -> list[str]:
    """Return every skill that the tool calls in the line open. Unlike `opened`, it ignores tool output."""
    try:
        event = json.loads(line)
    except ValueError:
        return []
    if provider == "claude":
        names = []
        for call in claude_calls(event):
            if call["name"] == "Skill":
                names.append(str(call["input"].get("skill", "")).lstrip("/"))
            else:
                names.extend(SKILL_PATH.findall(json.dumps(call["input"])))
        return names
    if provider == "agy":
        info = (event.get("step_update") or {}).get("tool_info") or {}
        return SKILL_PATH.findall(json.dumps(info.get("parameters")))
    item = event.get("item") or {}
    return SKILL_PATH.findall(item.get("command", "")) if item.get("type") == "command_execution" else []


def reads_file(provider: str, line: str, file: str) -> bool:
    """Tell whether the line is a tool call that reads `file` (skill/path) of an opened skill."""
    if provider == "codex":  # Its commands may use a path relative to the skill.
        item = json.loads(line).get("item") or {} if line.startswith("{") else {}
        return item.get("type") == "command_execution" and file.split("/", 1)[1] in item.get("command", "")
    is_call = '"tool_use"' in line if provider == "claude" else '"step_update"' in line
    return is_call and f"/skills/{file}" in line


def prepare(provider: str, root: Path, repo: Path, skills: Path | None, descriptions: dict) -> dict[str, str]:
    """Install the skills where the CLI looks for them and return the environment to run it in."""
    env = {k: v for k, v in os.environ.items() if not k.endswith("_API_KEY") and k != "CLAUDECODE"}
    if provider == "claude":
        if skills:
            install_skills(skills, repo / ".claude/skills", descriptions)
        return env
    home, real = root / "home", Path.home()
    home.mkdir()
    if skills:
        install_skills(skills, home / ".agents/skills", descriptions)
    if provider == "agy":
        (home / ".gemini").symlink_to(real / ".gemini")
    else:
        env["CODEX_HOME"] = env.get("CODEX_HOME", str(real / ".codex"))
    return {**env, "HOME": str(home)}


def run_one(provider: str, case: dict, repeat: int, args: argparse.Namespace) -> dict:
    root = Path(tempfile.mkdtemp(prefix="skill-trigger-"))
    repo = root / "schedule-app"
    repo.mkdir()
    write_fixture(repo)
    env = prepare(provider, root, repo, args.skills, args.descriptions)
    if provider == "claude":
        shutil.copy(args.rules, repo / "CLAUDE.md")
    names = {k: (v or {}).get("merged_into", (v or {}).get("name", k)) for k, v in args.descriptions.items()}
    reads, must_open = case.get("reads"), {names.get(e, e) for e in case.get("must_open", [])}
    has_goal, read_done, reached = bool(reads or must_open), not reads, False
    all_opened: dict[str, None] = {}
    started, tools, skill, tail = time.time(), 0, None, ""
    tool_error = None
    stderr_path = root / "stderr.txt"
    with stderr_path.open("w") as stderr:
        proc = subprocess.Popen(command(provider, case["prompt"], args.codex_names_only), cwd=repo, env=env, text=True,
                                stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=stderr,
                                start_new_session=True)  # fmt: skip
        timed_out = threading.Event()

        def stop() -> None:
            timed_out.set()
            os.killpg(proc.pid, signal.SIGKILL)

        timer = threading.Timer(TIMEOUT_S, stop)
        timer.start()
        stopped = False
        assert proc.stdout is not None
        for line in proc.stdout:
            tail = line
            if provider == "codex" and '"error"' in line and line.startswith("{"):
                item = json.loads(line).get("item") or {}
                if item.get("type") == "error":
                    tool_error = str(item.get("message", "Codex reported a tool error"))
            found, is_tool = opened(provider, line)
            skill = skill or found
            tools += is_tool
            read_done = read_done or reads_file(provider, line, reads)
            if must_open:
                all_opened.update(dict.fromkeys(opened_skills(provider, line)))
            reached = has_goal and read_done and must_open.issubset(all_opened)
            if reached or (skill and not has_goal) or tools >= (2 * MAX_TOOLS if has_goal else MAX_TOOLS):
                stopped = True
                os.killpg(proc.pid, signal.SIGKILL)
                break
        code = proc.wait()
        timer.cancel()
    error = None
    if timed_out.is_set():
        error = f"timeout after {TIMEOUT_S}s"
    elif not stopped and code != 0:
        error = f"exit {code}: {(stderr_path.read_text() or tail)[-300:]}"
    elif tool_error:
        error = tool_error
    shutil.rmtree(root, ignore_errors=True)
    expect = case["expect"]
    wanted = {names.get(e, e) for e in expect}
    own = skill if skill and (skill in wanted or (args.skills / skill).is_dir() or skill in names.values()) else None
    if case.get("out_of_scope"):
        correct = skill is None
    elif expect:
        correct = skill in wanted
    else:
        correct = own is None
    row = {"provider": provider, "model": MODELS[provider], "case": case["id"], "repeat": repeat, "opened": skill,
           "ok": None if error else correct and (reached or not has_goal),
           "tools_before": tools, "seconds": round(time.time() - started, 1), "error": error}  # fmt: skip
    if must_open:
        row["all_opened"] = list(all_opened)
    return row


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--skills", type=Path, required=True)
    parser.add_argument("--rules", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--provider", nargs="+", choices=MODELS, default=["claude", "agy"])
    parser.add_argument("--repeat", type=int, default=2)
    parser.add_argument("--descriptions", type=lambda p: json.loads(Path(p).read_text()), default={})
    parser.add_argument("--codex-names-only", action="store_true", help="hide the descriptions from Codex, its default")
    parser.add_argument("--cases", type=Path, default=HERE / "cases.json")
    parser.add_argument("--only", nargs="+")
    parser.add_argument("--jobs", type=int, default=6)
    args = parser.parse_args()
    cases = [c for c in json.loads(args.cases.read_text()) if not args.only or c["id"] in args.only]
    results: list[dict] = []
    with cf.ThreadPoolExecutor(args.jobs) as pool:
        futures = [pool.submit(run_one, p, c, r, args)
                   for r in range(args.repeat) for c in cases for p in args.provider]  # fmt: skip
        for future in cf.as_completed(futures):
            row = future.result()
            results.append(row)
            print(row["provider"], row["case"], row["opened"], "OK" if row["ok"] else row["error"] or "NG", flush=True)
    results.sort(key=lambda r: (r["provider"], r["case"], r["repeat"]))
    args.out.write_text(json.dumps(results, ensure_ascii=False, indent=1) + "\n")
    case_by_id = {case["id"]: case for case in cases}
    for provider in args.provider:
        groups: dict[str, list[dict]] = {"needed": [], "out of scope": [], "not needed": []}
        for row in results:
            if row["provider"] != provider:
                continue
            case = case_by_id[row["case"]]
            if case.get("out_of_scope"):
                group = "out of scope"
            elif case["expect"]:
                group = "needed"
            else:
                group = "not needed"
            groups[group].append(row)
        counts = ", ".join(f"{group} {sum(r['ok'] is True for r in rows)}/{len(rows)}" for group, rows in groups.items())
        errors = sum(1 for r in results if r["provider"] == provider and r["error"])
        print(f"{provider}: {counts}, errors {errors}")


if __name__ == "__main__":
    main()
