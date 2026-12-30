"""Unit tests for the my-better debate orchestrator."""

from __future__ import annotations

import json
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from typing import Any
from unittest import mock

SCRIPTS_DIR = Path(__file__).resolve().parent.parent / "scripts"
if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

import debate_runner


def sample_round1(tag: str) -> dict[str, Any]:
    return {
        "stance_summary": f"Stance from {tag}",
        "recommended_approach": f"Approach from {tag}",
        "claims": [
            {
                "id": "C1",
                "statement": f"Primary claim from {tag}",
                "evidence": f"src/core.py:10 ({tag})",
                "confidence": "high",
            }
        ],
        "key_assumptions": [f"Assumption {tag}"],
        "risks_and_failure_modes": [f"Risk {tag}"],
        "open_questions": [f"Question {tag}"],
    }


def sample_critique(
    tag: str,
    *,
    target_claim_id: str = "A-R1-1",
    act: str = "concede_with_reason",
    responses: list[dict[str, str]] | None = None,
    tensions: list[dict[str, str]] | None = None,
    new_claims: list[dict[str, str]] | None = None,
    flip_conditions: list[str] | None = None,
    minority_report: str = "",
) -> dict[str, Any]:
    if responses is None:
        responses = [
            {
                "target_claim_id": target_claim_id,
                "act": act,
                "reasoning": f"Reasoning from {tag}",
                "evidence": f"src/core.py:42 ({tag})",
            }
        ]
    return {
        "position_changed": act == "concede_with_reason",
        "updated_stance": f"Updated stance from {tag}",
        "responses": responses,
        "new_claims": new_claims or [],
        "remaining_tensions": tensions or [],
        "flip_conditions": (
            flip_conditions
            if flip_conditions is not None
            else [f"Flip if latency < 10ms ({tag})"]
        ),
        "minority_report": minority_report,
    }


def sample_judge(preferred: str = "Participant A") -> dict[str, Any]:
    return {
        "verdict": f"{preferred} has stronger code-grounded evidence.",
        "preferred_participant": preferred,
        "reasoning": f"{preferred} refuted Participant B's assumption with file:line proof.",
        "agreed_points": ["Both agree on schema versioning."],
        "unresolved_tensions": ["Operational complexity vs. tail latency."],
        "flip_conditions": ["Pick Participant B if team cannot run a queue."],
        "blind_spots_caught": ["Hidden retry storm under partial outage."],
    }


def claude_stream_stdout(
    payload: dict[str, Any],
    *,
    is_error: bool = False,
    permission_denials: list[Any] | None = None,
) -> str:
    events = [
        {"type": "system", "subtype": "init"},
        {
            "type": "result",
            "is_error": is_error,
            "permission_denials": permission_denials or [],
            "structured_output": payload,
        },
    ]
    return "\n".join(json.dumps(event) for event in events) + "\n"


def agy_stream_stdout(
    payload: dict[str, Any],
    *,
    model: str = debate_runner.GEMINI_JUDGE_MODEL,
    include_tool_call: bool = False,
    status: str = "SUCCESS",
    response_override: str | None = None,
) -> str:
    events: list[dict[str, Any]] = [
        {"event": "init", "init": {"model": model}},
    ]
    if include_tool_call:
        events.append(
            {
                "event": "step_update",
                "step_update": {"step_type": "tool", "tool_name": "run_command"},
            }
        )
    events.append(
        {
            "event": "result",
            "result": {
                "status": status,
                "response": (
                    response_override
                    if response_override is not None
                    else json.dumps(payload, ensure_ascii=False)
                ),
            },
        }
    )
    return "\n".join(json.dumps(event) for event in events) + "\n"


class RunDebateTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory(prefix="test-my-better-debate-")
        self.tmp_path = Path(self.tmp.name)
        self.brief_path = self.tmp_path / "brief.md"
        self.brief_path.write_text(
            "# Decision\nShould we use a pull queue or push webhooks?\n",
            encoding="utf-8",
        )
        self.fake_repo = self.tmp_path / "repo"
        self.fake_repo.mkdir()

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def _fixed_labels(self) -> Any:
        return mock.patch.object(
            debate_runner,
            "assign_blind_labels",
            return_value=(
                {"Participant A": "astra", "Participant B": "opus"},
                {"astra": "Participant A", "opus": "Participant B"},
            ),
        )

    def _make_fake_subprocess(
        self,
        *,
        r2_astra: dict[str, Any],
        r2_opus: dict[str, Any],
        r3_astra: dict[str, Any] | None = None,
        r3_opus: dict[str, Any] | None = None,
        judge_payload: dict[str, Any] | None = None,
        judge_response_override: str | None = None,
        judge_stderr: str = "",
        judge_model: str = debate_runner.GEMINI_JUDGE_MODEL,
        judge_tool_call: bool = False,
        fail_astra_on_round: int | None = None,
        timeout_astra_on_round: int | None = None,
        raise_oserror_on_astra_round: int | None = None,
        opus_permission_denial_on_round: int | None = None,
        opus_is_error_on_round: int | None = None,
    ) -> tuple[list[dict[str, Any]], Any]:
        recorded: list[dict[str, Any]] = []
        astra_round = 0
        opus_round = 0

        def fake_run(command: list[str], **kwargs: Any) -> subprocess.CompletedProcess[str]:
            nonlocal astra_round, opus_round
            recorded.append(
                {
                    "command": list(command),
                    "cwd": kwargs.get("cwd"),
                    "env": kwargs.get("env"),
                    "input": kwargs.get("input"),
                }
            )
            exe = command[0]
            if exe == "git":
                return subprocess.CompletedProcess(command, 0, stdout="", stderr="")

            if exe == "/usr/bin/codex":
                astra_round += 1
                if timeout_astra_on_round == astra_round:
                    raise subprocess.TimeoutExpired(
                        command,
                        kwargs.get("timeout", 1),
                        output="partial stdout",
                        stderr="partial stderr",
                    )
                if raise_oserror_on_astra_round == astra_round:
                    raise OSError("simulated spawn error")
                if fail_astra_on_round == astra_round:
                    return subprocess.CompletedProcess(
                        command,
                        1,
                        stdout="",
                        stderr="error: unsupported model gpt-6.3-astra\n",
                    )
                out_path = Path(command[command.index("-o") + 1])
                if astra_round == 1:
                    payload = sample_round1("alpha")
                elif astra_round == 2:
                    payload = r2_astra
                else:
                    assert r3_astra is not None
                    payload = r3_astra
                out_path.write_text(json.dumps(payload), encoding="utf-8")
                return subprocess.CompletedProcess(command, 0, stdout="ok\n", stderr="")

            if exe == "/usr/bin/claude":
                opus_round += 1
                denials = (
                    [{"tool_name": "Edit"}]
                    if opus_permission_denial_on_round == opus_round
                    else []
                )
                is_error = opus_is_error_on_round == opus_round
                if opus_round == 1:
                    payload = sample_round1("beta")
                elif opus_round == 2:
                    payload = r2_opus
                else:
                    assert r3_opus is not None
                    payload = r3_opus
                return subprocess.CompletedProcess(
                    command,
                    0,
                    stdout=claude_stream_stdout(
                        payload, is_error=is_error, permission_denials=denials
                    ),
                    stderr="",
                )

            if exe == "/usr/bin/agy":
                assert judge_payload is not None or judge_response_override is not None
                return subprocess.CompletedProcess(
                    command,
                    0,
                    stdout=agy_stream_stdout(
                        judge_payload or {},
                        model=judge_model,
                        include_tool_call=judge_tool_call,
                        response_override=judge_response_override,
                    ),
                    stderr=judge_stderr,
                )

            raise AssertionError(f"unexpected command: {command}")

        return recorded, fake_run

    def _patch_which(self, missing: set[str] | None = None) -> Any:
        missing_set = missing or set()
        mapping = {
            "git": "/usr/bin/git",
            "codex": "/usr/bin/codex",
            "claude": "/usr/bin/claude",
            "agy": "/usr/bin/agy",
        }

        def fake_which(name: str) -> str | None:
            if name in missing_set:
                return None
            return mapping.get(name)

        return mock.patch.object(debate_runner.shutil, "which", side_effect=fake_which)

    def test_converges_after_round2_in_repo_mode(self) -> None:
        recorded, fake_run = self._make_fake_subprocess(
            r2_astra=sample_critique(
                "alpha", target_claim_id="B-R1-1", act="concede_with_reason"
            ),
            r2_opus=sample_critique("beta", target_claim_id="A-R1-1", act="qualify"),
        )
        out_dir = self.tmp_path / "run-converged"
        args = debate_runner.parse_args(
            [
                "--brief",
                str(self.brief_path),
                "--repo-root",
                str(self.fake_repo),
                "--out-dir",
                str(out_dir),
            ]
        )
        with (
            self._patch_which(),
            mock.patch.object(debate_runner.subprocess, "run", side_effect=fake_run),
            self._fixed_labels(),
        ):
            summary = debate_runner.execute_debate(args)

        self.assertEqual(summary["status"], "complete")
        self.assertEqual(summary["rounds_executed"], 2)
        self.assertTrue(summary["converged_after_round2"])
        self.assertEqual(summary["effort"], "xhigh")
        self.assertEqual(summary["repo_mode"], "repo")
        self.assertFalse((out_dir / "round-3").exists())
        self.assertTrue((out_dir / "report.md").is_file())
        self.assertEqual(stat.S_IMODE(out_dir.stat().st_mode), 0o700)

        codex_calls = [c for c in recorded if c["command"][0] == "/usr/bin/codex"]
        claude_calls = [c for c in recorded if c["command"][0] == "/usr/bin/claude"]
        self.assertEqual(len(codex_calls), 2)
        self.assertEqual(len(claude_calls), 2)

        codex_cmd = codex_calls[0]["command"]
        self.assertIn(f'model="{debate_runner.ASTRA_MODEL}"', codex_cmd)
        self.assertIn('model_reasoning_effort="xhigh"', codex_cmd)
        self.assertIn("read-only", codex_cmd)
        self.assertNotIn("shell_tool", codex_cmd)
        self.assertEqual(
            codex_cmd[codex_cmd.index("-C") + 1], str(self.fake_repo.resolve())
        )

        claude_cmd = claude_calls[0]["command"]
        self.assertEqual(claude_cmd[claude_cmd.index("--model") + 1], "opus")
        self.assertEqual(claude_cmd[claude_cmd.index("--effort") + 1], "xhigh")
        self.assertEqual(claude_cmd[claude_cmd.index("--tools") + 1], "Read,Grep,Glob")
        self.assertEqual(claude_calls[0]["env"]["CLAUDE_CODE_EFFORT_LEVEL"], "xhigh")
        self.assertEqual(claude_calls[0]["cwd"], self.fake_repo.resolve())

        for call in (codex_calls[1], claude_calls[1]):
            prompt_lower = call["input"].lower()
            self.assertNotIn("astra", prompt_lower)
            self.assertNotIn("opus", prompt_lower)
            self.assertNotIn("gpt-6.3", prompt_lower)
            self.assertIn("Participant A", call["input"])
            self.assertIn("Participant B", call["input"])

        report_text = (out_dir / "report.md").read_text(encoding="utf-8")
        self.assertIn("Question alpha", report_text)

    def test_empty_or_self_targeted_responses_do_not_converge(self) -> None:
        for case_name, r2_astra in (
            ("empty_responses", sample_critique("alpha", responses=[])),
            (
                "self_claim_id",
                sample_critique(
                    "alpha", target_claim_id="A-R1-1", act="concede_with_reason"
                ),
            ),
        ):
            with self.subTest(case=case_name):
                _, fake_run = self._make_fake_subprocess(
                    r2_astra=r2_astra,
                    r2_opus=sample_critique(
                        "beta", target_claim_id="A-R1-1", act="concede_with_reason"
                    ),
                    r3_astra=sample_critique(
                        "alpha-r3", target_claim_id="B-R1-1", act="qualify"
                    ),
                    r3_opus=sample_critique(
                        "beta-r3", target_claim_id="A-R1-1", act="qualify"
                    ),
                )
                out_dir = self.tmp_path / f"run-{case_name}"
                args = debate_runner.parse_args(
                    [
                        "--brief",
                        str(self.brief_path),
                        "--no-repo",
                        "--out-dir",
                        str(out_dir),
                    ]
                )
                with (
                    self._patch_which(),
                    mock.patch.object(
                        debate_runner.subprocess, "run", side_effect=fake_run
                    ),
                    self._fixed_labels(),
                ):
                    summary = debate_runner.execute_debate(args)

                self.assertFalse(summary["converged_after_round2"])
                self.assertEqual(summary["rounds_executed"], 3)

    def test_runs_round3_preserves_r2_notes_and_unblinds_gemini_judge(self) -> None:
        tension = {
            "topic": "Queue durability",
            "my_view": "Use transactional outbox",
            "other_view": "Direct webhook retry",
            "why_unresolved": "Depends on whether at-least-once delivery is mandatory.",
        }
        recorded, fake_run = self._make_fake_subprocess(
            r2_astra=sample_critique(
                "alpha",
                target_claim_id="B-R1-1",
                act="refute",
                tensions=[tension],
                flip_conditions=["R2-only flip condition"],
                minority_report="R2-only minority note.",
            ),
            r2_opus=sample_critique("beta", target_claim_id="A-R1-1", act="challenge"),
            r3_astra=sample_critique(
                "alpha-r3",
                target_claim_id="B-R1-1",
                act="qualify",
                tensions=[tension],
                flip_conditions=["R3 flip condition"],
                minority_report="Keep DLQ alerts mandatory.",
            ),
            r3_opus=sample_critique("beta-r3", target_claim_id="A-R1-1", act="qualify"),
            judge_payload=sample_judge(preferred="Participant B"),
        )
        out_dir = self.tmp_path / "run-r3-judge"
        args = debate_runner.parse_args(
            [
                "--brief",
                str(self.brief_path),
                "--no-repo",
                "--judge",
                "gemini",
                "--timeout-seconds",
                "60",
                "--out-dir",
                str(out_dir),
            ]
        )
        with (
            self._patch_which(),
            mock.patch.object(debate_runner.subprocess, "run", side_effect=fake_run),
            self._fixed_labels(),
        ):
            summary = debate_runner.execute_debate(args)

        self.assertEqual(summary["rounds_executed"], 3)
        self.assertFalse(summary["converged_after_round2"])
        self.assertEqual(summary["repo_mode"], "isolated")

        codex_calls = [c for c in recorded if c["command"][0] == "/usr/bin/codex"]
        claude_calls = [c for c in recorded if c["command"][0] == "/usr/bin/claude"]
        agy_calls = [c for c in recorded if c["command"][0] == "/usr/bin/agy"]
        self.assertEqual(len(codex_calls), 3)
        self.assertEqual(len(claude_calls), 3)
        self.assertEqual(len(agy_calls), 1)

        self.assertIn("shell_tool", codex_calls[0]["command"])
        self.assertIn("unified_exec", codex_calls[0]["command"])
        self.assertEqual(
            claude_calls[0]["command"][claude_calls[0]["command"].index("--tools") + 1],
            "",
        )

        # Short --timeout-seconds keeps agy --print-timeout strictly below subprocess timeout.
        agy_cmd = agy_calls[0]["command"]
        print_timeout = agy_cmd[agy_cmd.index("--print-timeout") + 1]
        self.assertEqual(print_timeout, "45s")

        judge_stream = json.loads(agy_calls[0]["input"])
        judge_text = judge_stream["message"]["content"][0]["text"]
        self.assertNotIn("astra", judge_text.lower())
        self.assertNotIn("opus", judge_text.lower())
        self.assertIn("Participant A", judge_text)
        self.assertIn("Participant B", judge_text)

        report_text = (out_dir / "report.md").read_text(encoding="utf-8")
        self.assertIn("Round 3 Final Rebuttals", report_text)
        self.assertIn("R2-only flip condition", report_text)
        self.assertIn("R2-only minority note.", report_text)
        self.assertIn("Keep DLQ alerts mandatory.", report_text)
        self.assertIn("Participant B (Opus (opus))", report_text)

    def test_max_rounds_2_and_in_place_brief_succeed(self) -> None:
        _, fake_run = self._make_fake_subprocess(
            r2_astra=sample_critique("alpha", target_claim_id="B-R1-1", act="refute"),
            r2_opus=sample_critique("beta", target_claim_id="A-R1-1", act="challenge"),
        )
        out_dir = self.tmp_path / "run-cap2"
        out_dir.mkdir()
        in_place_brief = out_dir / "brief.md"
        in_place_brief.write_text("# Topic\nCompare A vs B.\n", encoding="utf-8")

        args = debate_runner.parse_args(
            [
                "--brief",
                str(in_place_brief),
                "--no-repo",
                "--max-rounds",
                "2",
                "--out-dir",
                str(out_dir),
            ]
        )
        with (
            self._patch_which(),
            mock.patch.object(debate_runner.subprocess, "run", side_effect=fake_run),
            self._fixed_labels(),
        ):
            summary = debate_runner.execute_debate(args)

        self.assertEqual(summary["rounds_executed"], 2)
        self.assertFalse(summary["converged_after_round2"])
        self.assertFalse((out_dir / "round-3").exists())

    def test_rejects_reused_or_repo_inside_out_dir(self) -> None:
        reused = self.tmp_path / "reused"
        reused.mkdir()
        (reused / "report.md").write_text("stale", encoding="utf-8")
        args_reused = debate_runner.parse_args(
            ["--brief", str(self.brief_path), "--no-repo", "--out-dir", str(reused)]
        )
        with self._patch_which(), self.assertRaises(debate_runner.DebateError):
            debate_runner.execute_debate(args_reused)

        inside_repo = self.fake_repo / "out"
        args_inside = debate_runner.parse_args(
            [
                "--brief",
                str(self.brief_path),
                "--repo-root",
                str(self.fake_repo),
                "--out-dir",
                str(inside_repo),
            ]
        )
        with self._patch_which(), self.assertRaises(debate_runner.DebateError):
            debate_runner.execute_debate(args_inside)

    def test_detect_git_root_surfaces_real_git_errors(self) -> None:
        not_repo = subprocess.CompletedProcess(
            ["git"], 128, stdout="", stderr="fatal: not a git repository\n"
        )
        with mock.patch.object(debate_runner.subprocess, "run", return_value=not_repo):
            self.assertIsNone(debate_runner.detect_git_root(self.tmp_path))

        dubious = subprocess.CompletedProcess(
            ["git"], 128, stdout="", stderr="fatal: detected dubious ownership\n"
        )
        with (
            mock.patch.object(debate_runner.subprocess, "run", return_value=dubious),
            self.assertRaises(debate_runner.DebateError) as ctx,
        ):
            debate_runner.detect_git_root(self.tmp_path)
        self.assertIn("dubious ownership", str(ctx.exception))

    def test_redteam_mode_assigns_proposer_and_challenger_roles(self) -> None:
        recorded, fake_run = self._make_fake_subprocess(
            r2_astra=sample_critique(
                "alpha", target_claim_id="B-R1-1", act="concede_with_reason"
            ),
            r2_opus=sample_critique(
                "beta", target_claim_id="A-R1-1", act="concede_with_reason"
            ),
        )
        out_dir = self.tmp_path / "run-redteam"
        args = debate_runner.parse_args(
            [
                "--brief",
                str(self.brief_path),
                "--mode",
                "redteam",
                "--proposer",
                "astra",
                "--no-repo",
                "--out-dir",
                str(out_dir),
            ]
        )
        with (
            self._patch_which(),
            mock.patch.object(debate_runner.subprocess, "run", side_effect=fake_run),
            self._fixed_labels(),
        ):
            debate_runner.execute_debate(args)

        codex_r1 = next(c for c in recorded if c["command"][0] == "/usr/bin/codex")
        claude_r1 = next(c for c in recorded if c["command"][0] == "/usr/bin/claude")
        self.assertIn("You are the PROPOSER", codex_r1["input"])
        self.assertIn("You are the CHALLENGER", claude_r1["input"])

        manifest = json.loads((out_dir / "manifest.json").read_text(encoding="utf-8"))
        self.assertEqual(manifest["mode"], "redteam")
        self.assertEqual(manifest["proposer"], "astra")

    def test_surfaces_codex_failure_timeout_and_oserror_in_manifest(self) -> None:
        for case_name, extra, expected_text in (
            ("exit1", {"fail_astra_on_round": 1}, "check the installed Codex CLI version"),
            ("timeout", {"timeout_astra_on_round": 1}, "timed out"),
            ("oserror", {"raise_oserror_on_astra_round": 1}, "simulated spawn error"),
        ):
            with self.subTest(case=case_name):
                _, fake_run = self._make_fake_subprocess(
                    r2_astra=sample_critique("alpha", target_claim_id="B-R1-1"),
                    r2_opus=sample_critique("beta", target_claim_id="A-R1-1"),
                    **extra,
                )
                out_dir = self.tmp_path / f"run-fail-{case_name}"
                args = debate_runner.parse_args(
                    [
                        "--brief",
                        str(self.brief_path),
                        "--no-repo",
                        "--out-dir",
                        str(out_dir),
                    ]
                )
                with (
                    self._patch_which(),
                    mock.patch.object(
                        debate_runner.subprocess, "run", side_effect=fake_run
                    ),
                    self.assertRaises(debate_runner.DebateError) as ctx,
                ):
                    debate_runner.execute_debate(args)

                self.assertIn(expected_text, str(ctx.exception))
                self.assertFalse((out_dir / "report.md").exists())
                manifest = json.loads(
                    (out_dir / "manifest.json").read_text(encoding="utf-8")
                )
                self.assertEqual(manifest["status"], "failed")
                if case_name == "timeout":
                    stderr_log = out_dir / "round-1" / "astra.stderr.log"
                    self.assertTrue(stderr_log.is_file())
                    self.assertEqual(stderr_log.read_text(encoding="utf-8"), "partial stderr")

    def test_surfaces_claude_permission_denial_and_is_error(self) -> None:
        for case_name, extra, expected_text in (
            ("denial", {"opus_permission_denial_on_round": 2}, "permission denials"),
            ("is_error", {"opus_is_error_on_round": 1}, "returned error result"),
        ):
            with self.subTest(case=case_name):
                _, fake_run = self._make_fake_subprocess(
                    r2_astra=sample_critique("alpha", target_claim_id="B-R1-1"),
                    r2_opus=sample_critique("beta", target_claim_id="A-R1-1"),
                    **extra,
                )
                out_dir = self.tmp_path / f"run-opus-{case_name}"
                args = debate_runner.parse_args(
                    [
                        "--brief",
                        str(self.brief_path),
                        "--no-repo",
                        "--out-dir",
                        str(out_dir),
                    ]
                )
                with (
                    self._patch_which(),
                    mock.patch.object(
                        debate_runner.subprocess, "run", side_effect=fake_run
                    ),
                    self.assertRaises(debate_runner.DebateError) as ctx,
                ):
                    debate_runner.execute_debate(args)

                self.assertIn(expected_text, str(ctx.exception))
                self.assertFalse((out_dir / "report.md").exists())

    def test_rejects_gemini_judge_protocol_violations(self) -> None:
        valid_json = json.dumps(sample_judge())
        for label, extra in (
            ("tool_call", {"judge_tool_call": True}),
            ("print_timeout", {"judge_stderr": "warning: print timeout after 120s\n"}),
            ("wrong_model", {"judge_model": "gemini-4-hydrogen-medium"}),
            ("trailing_prose", {"judge_response_override": f"{valid_json}\nExtra prose"}),
            ("concatenated_json", {"judge_response_override": f"{valid_json}{valid_json}"}),
            ("unclosed_fence", {"judge_response_override": f"```json\n{valid_json}"}),
        ):
            with self.subTest(case=label):
                _, fake_run = self._make_fake_subprocess(
                    r2_astra=sample_critique("alpha", target_claim_id="B-R1-1"),
                    r2_opus=sample_critique("beta", target_claim_id="A-R1-1"),
                    judge_payload=sample_judge(),
                    **extra,
                )
                out_dir = self.tmp_path / f"run-judge-{label}"
                args = debate_runner.parse_args(
                    [
                        "--brief",
                        str(self.brief_path),
                        "--no-repo",
                        "--judge",
                        "gemini",
                        "--out-dir",
                        str(out_dir),
                    ]
                )
                with (
                    self._patch_which(),
                    mock.patch.object(
                        debate_runner.subprocess, "run", side_effect=fake_run
                    ),
                    self._fixed_labels(),
                    self.assertRaises(debate_runner.DebateError),
                ):
                    debate_runner.execute_debate(args)

    def test_schema_files_omit_schema_dialect_key(self) -> None:
        # claude 2.1.358 exits 1 at startup when --json-schema has a draft 2020-12
        # "$schema": 'no schema with key or ref "https://json-schema.org/..."'.
        schema_paths = sorted(debate_runner.ASSETS_DIR.glob("*.schema.json"))
        self.assertEqual(len(schema_paths), 3)
        for schema_path in schema_paths:
            with self.subTest(schema=schema_path.name):
                schema = json.loads(schema_path.read_text(encoding="utf-8"))
                self.assertNotIn("$schema", schema)

    def test_schema_validators_reject_invalid_payloads(self) -> None:
        empty_claims = sample_round1("x")
        empty_claims["claims"] = []
        with self.assertRaises(debate_runner.DebateError):
            debate_runner.validate_round1_payload(empty_claims)

        blank_stance = sample_round1("x")
        blank_stance["stance_summary"] = "   "
        with self.assertRaises(debate_runner.DebateError):
            debate_runner.validate_round1_payload(blank_stance)

        extra_key = sample_round1("x")
        extra_key["unexpected"] = True
        with self.assertRaises(debate_runner.DebateError):
            debate_runner.validate_round1_payload(extra_key)

        bad_act = sample_critique("x")
        bad_act["responses"][0]["act"] = "agree"
        with self.assertRaises(debate_runner.DebateError):
            debate_runner.validate_critique_payload(bad_act)

    def test_preflight_requires_agy_when_judge_enabled(self) -> None:
        args = debate_runner.parse_args(
            [
                "--brief",
                str(self.brief_path),
                "--no-repo",
                "--judge",
                "gemini",
            ]
        )
        with (
            self._patch_which(missing={"agy"}),
            self.assertRaises(debate_runner.DebateError) as ctx,
        ):
            debate_runner.execute_debate(args)
        self.assertIn("agy CLI is required", str(ctx.exception))


if __name__ == "__main__":
    unittest.main()
