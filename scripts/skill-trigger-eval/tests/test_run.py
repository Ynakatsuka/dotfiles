"""Check how run.py stops and scores a session, with fake CLIs that replay prepared tool calls."""

import argparse
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

EVAL = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(EVAL))
import run

CASES = {case["id"]: case for case in json.loads((EVAL / "cases.json").read_text())}
UI_PR = CASES["brief-ui-pr"]
OTHER = "other"  # a tool call that opens no skill
FAKE_CLI = """#!/bin/sh
cat "$FAKE_STREAM"
[ -n "$FAKE_EXITS" ] || exec sleep 60
"""


def tool_call(provider: str, skill: str) -> str:
    path = f"/x/skills/{skill}/SKILL.md"
    if provider == "claude":
        call = {"name": "Skill", "input": {"skill": skill}}
        if skill == OTHER:
            call = {"name": "Bash", "input": {"command": "ls"}}
        return json.dumps({"type": "assistant", "message": {"content": [{"type": "tool_use", **call}]}})
    if provider == "agy":
        info = {"parameters": {"Path": "README.md" if skill == OTHER else path}}
        return json.dumps({"step_update": {"step_type": "tool", "state": "DONE", "tool_info": info}})
    command = "ls" if skill == OTHER else f"cat {path}"
    return json.dumps({"type": "item.completed", "item": {"type": "command_execution", "command": command}})


class RunOneTest(unittest.TestCase):
    def setUp(self) -> None:
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        for name in run.MODELS:
            cli = self.root / name
            cli.write_text(FAKE_CLI)
            cli.chmod(0o755)
        for name in ("my-design", "my-pr", "my-browser", "my-visual"):
            skill = self.root / "skills" / name / "SKILL.md"
            skill.parent.mkdir(parents=True)
            skill.write_text(f"---\nname: {name}\ndescription: test\n---\n")
        (self.root / "rules.md").touch()

    def replay(
        self, case: dict, provider: str, lines: list[str], exits: bool = False, descriptions: dict | None = None
    ) -> dict:
        (self.root / "stream").write_text("\n".join(lines) + "\n")
        env = {"PATH": f"{self.root}:{os.environ['PATH']}", "FAKE_STREAM": str(self.root / "stream"),
               "FAKE_EXITS": "1" if exits else ""}  # fmt: skip
        args = argparse.Namespace(skills=self.root / "skills", rules=self.root / "rules.md",
                                  descriptions=descriptions or {}, codex_names_only=False)  # fmt: skip
        with mock.patch.dict(os.environ, env):
            return run.run_one(provider, case, 0, args)

    def test_must_open_goes_on_past_the_first_skill(self) -> None:
        for provider in run.MODELS:
            with self.subTest(provider):
                calls = [tool_call(provider, s) for s in ("my-design", OTHER, "my-pr", "my-browser")]
                row = self.replay(UI_PR, provider, calls)
                self.assertIs(row["ok"], True)
                self.assertEqual((row["opened"], row["all_opened"]), ("my-design", ["my-design", "my-pr"]))
                self.assertEqual(row["tools_before"], 3)

    def test_must_open_fails_at_the_limit_or_when_the_session_ends(self) -> None:
        for provider in run.MODELS:
            with self.subTest(provider):
                calls = [tool_call(provider, "my-design")] + [tool_call(provider, OTHER)] * 30
                row = self.replay(UI_PR, provider, calls)
                self.assertEqual((row["ok"], row["tools_before"], row["error"]), (False, 16, None))
                row = self.replay(UI_PR, provider, calls[:3], exits=True)
                self.assertEqual((row["ok"], row["tools_before"], row["error"]), (False, 3, None))

    def test_must_open_accepts_the_last_call_within_the_limit(self) -> None:
        for others, ok in ((14, True), (15, False)):
            calls = [tool_call("codex", s) for s in ("my-design", *[OTHER] * others, "my-pr")]
            self.assertIs(self.replay(UI_PR, "codex", calls)["ok"], ok)

    def test_must_open_still_checks_the_first_skill(self) -> None:
        calls = [tool_call("claude", s) for s in ("my-visual", "my-pr")]
        self.assertIs(self.replay(UI_PR, "claude", calls)["ok"], False)

    def test_must_open_follows_a_renamed_skill(self) -> None:
        renamed = {"my-pr": {"name": "pull-request", "description": "test"}}
        calls = [tool_call("claude", s) for s in ("my-design", "pull-request")]
        self.assertIs(self.replay(UI_PR, "claude", calls, descriptions=renamed)["ok"], True)

    def test_must_open_ignores_a_path_in_tool_output(self) -> None:
        listing = json.loads(tool_call("agy", OTHER))
        listing["step_update"]["tool_info"]["output"] = "/x/skills/my-pr/SKILL.md"
        calls = [tool_call("agy", "my-design"), json.dumps(listing)]
        row = self.replay(UI_PR, "agy", calls, exits=True)
        self.assertEqual((row["ok"], row["all_opened"]), (False, ["my-design"]))

    def test_other_cases_stop_at_the_first_skill_or_after_eight_calls(self) -> None:
        for provider in run.MODELS:
            with self.subTest(provider):
                calls = [tool_call(provider, s) for s in ("my-design", "my-pr")]
                row = self.replay(CASES["brief-fix-pr"], provider, calls)
                self.assertEqual((row["ok"], row["opened"], row["tools_before"]), (False, "my-design", 1))
                self.assertNotIn("all_opened", row)
                row = self.replay(CASES["no-typo"], provider, [tool_call(provider, OTHER)] * 30)
                self.assertEqual((row["ok"], row["opened"], row["tools_before"]), (True, None, 8))


if __name__ == "__main__":
    unittest.main()
