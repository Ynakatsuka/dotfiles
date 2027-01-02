"""Unit tests for homeport-writing scripts/check_facts.py."""

from __future__ import annotations

import importlib.util
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
SCRIPT_PATH = (
    REPO_ROOT
    / "home"
    / "dot_local"
    / "share"
    / "homeport-writing"
    / "scripts"
    / "check_facts.py"
)

MODULE_SPEC = importlib.util.spec_from_file_location("check_facts", SCRIPT_PATH)
assert MODULE_SPEC is not None and MODULE_SPEC.loader is not None
check_facts = importlib.util.module_from_spec(MODULE_SPEC)
MODULE_SPEC.loader.exec_module(check_facts)


class CheckFactsTests(unittest.TestCase):
    def exec_cli(
        self,
        job: dict,
        result: dict,
        glossary: object | None = None,
        *,
        include_glossary_file: bool = False,
    ) -> subprocess.CompletedProcess[str]:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            job_path = tmp_dir / "job.json"
            result_path = tmp_dir / "result.json"
            job_path.write_text(json.dumps(job, ensure_ascii=False), encoding="utf-8")
            result_path.write_text(
                json.dumps(result, ensure_ascii=False), encoding="utf-8"
            )
            cmd = [
                sys.executable,
                "-B",
                str(SCRIPT_PATH),
                str(job_path),
                str(result_path),
            ]
            if include_glossary_file or glossary is not None:
                glossary_path = tmp_dir / "glossary.json"
                glossary_path.write_text(
                    json.dumps(glossary, ensure_ascii=False), encoding="utf-8"
                )
                cmd.extend(["--glossary", str(glossary_path)])
            return subprocess.run(cmd, capture_output=True, text=True, check=False)

    def run_cli(
        self,
        job: dict,
        result: dict,
        glossary: object | None = None,
    ) -> tuple[int, dict]:
        proc = self.exec_cli(job, result, glossary=glossary)
        self.assertEqual(proc.stderr, "", msg=proc.stderr)
        return proc.returncode, json.loads(proc.stdout)

    def test_preserves_signed_interval_and_ratio_numbers(self) -> None:
        job = {
            "blocks": [
                {
                    "id": "b1",
                    "original": "応答時間は 120 ± 15 ms、差分は -5%、倍率は 2.10×（×2 換算）です。",
                },
                {
                    "id": "b2",
                    "original": "- 5件の項目を確認し、基準値は −0.12 ± 0.04 です。",
                },
            ]
        }
        result = {
            "blocks": [
                {
                    "id": "b1",
                    "text": "応答時間は120±15msで、差分-5%（倍率2.10×、×2換算）です。",
                },
                {
                    "id": "b2",
                    "text": "- 5件を確認しました。基準値は−0.12±0.04です。",
                },
            ]
        }
        code, payload = self.run_cli(job, result)
        self.assertEqual(code, 0)
        self.assertEqual(payload, {"differences": []})

    def test_catches_sign_interval_swap_and_ratio_changes(self) -> None:
        job = {
            "blocks": [
                {"id": "sign", "original": "前回比は -5% です。"},
                {"id": "interval", "original": "見積りは 120 ± 15 営業日です。"},
                {
                    "id": "swap",
                    "original": "Aは 120 ± 15、Bは 80 ± 5 で、範囲は 1−5 と 2−6 です。",
                },
                {"id": "ratio_suffix", "original": "処理時間は 2.10× に増えました。"},
                {"id": "ratio_prefix", "original": "倍率は ×2 です。"},
            ]
        }
        result = {
            "blocks": [
                {"id": "sign", "text": "前回比は +5% です。"},
                {"id": "interval", "text": "見積りは 120 - 15 営業日です。"},
                {
                    "id": "swap",
                    "text": "Aは 120 ± 5、Bは 80 ± 15 で、範囲は 1−6 と 2−5 です。",
                },
                {"id": "ratio_suffix", "text": "処理時間は 2.10 に増えました。"},
                {"id": "ratio_prefix", "text": "倍率は 2 です。"},
            ]
        }
        code, payload = self.run_cli(job, result)
        self.assertEqual(code, 1)
        by_id = {entry["id"]: entry for entry in payload["differences"]}
        self.assertEqual(by_id["sign"]["dropped"], ["-5%"])
        self.assertEqual(by_id["sign"]["added"], ["+5%"])
        self.assertEqual(by_id["interval"]["dropped"], ["120±15"])
        self.assertEqual(by_id["interval"]["added"], ["120", "15"])
        self.assertEqual(
            by_id["swap"]["dropped"], ["120±15", "1−5", "2−6", "80±5"]
        )
        self.assertEqual(
            by_id["swap"]["added"], ["120±5", "1−6", "2−5", "80±15"]
        )
        self.assertEqual(by_id["ratio_suffix"]["dropped"], ["×"])
        self.assertEqual(by_id["ratio_prefix"]["dropped"], ["×"])

    def test_catches_rewritten_glossary_terms_from_job_and_flag(self) -> None:
        job = {
            "glossary": [
                {"term": "Tier2承認枠", "meaning": "50万円以上の承認経路です。"},
                {"term": "承認ゲート", "meaning": "本番反映前の確認関門です。"},
            ],
            "blocks": [
                {
                    "id": "ok",
                    "original": "50万円以上はTier2承認枠と承認ゲートを通ります。",
                },
                {
                    "id": "broken",
                    "original": "50万円以上はTier2承認枠と承認ゲートを通ります。",
                },
            ],
        }
        result = {
            "blocks": [
                {
                    "id": "ok",
                    "text": "50万円以上ではTier2承認枠および承認ゲートを通過します。",
                },
                {
                    "id": "broken",
                    "text": "50万円以上ではTier2の承認枠および承認関門を通過します。",
                },
            ]
        }
        code, payload = self.run_cli(job, result)
        self.assertEqual(code, 1)
        self.assertEqual(len(payload["differences"]), 1)
        diff = payload["differences"][0]
        self.assertEqual(diff["id"], "broken")
        self.assertEqual(diff["dropped"], ["Tier2承認枠", "承認ゲート"])
        self.assertEqual(diff["added"], ["Tier2"])

        # Also accept a full note payload via --glossary.
        note_payload = {
            "note": {
                "glossary": [
                    {"term": "W-Calib", "meaning": "重み付き較正です。"},
                    {"term": "SLA", "meaning": "サービス水準合意です。"},
                ]
            }
        }
        code2, payload2 = self.run_cli(
            {
                "blocks": [
                    {
                        "id": "boundary",
                        "original": "ISLAND の件と W-Calib と SLA を確認します。",
                    }
                ]
            },
            {
                "blocks": [
                    {
                        "id": "boundary",
                        "text": "ISLAND の件について W-Calib と SLA を確認します。",
                    }
                ]
            },
            glossary=note_payload,
        )
        self.assertEqual(code2, 0)
        self.assertEqual(payload2, {"differences": []})
        pattern = check_facts.compile_glossary_pattern(["SLA", "Tier2承認枠"])
        self.assertEqual(
            check_facts.facts("ISLAND と Tier2承認枠", pattern),
            {"ISLAND": 1, "Tier2承認枠": 1},
        )

    def test_rejects_invalid_glossary_payload(self) -> None:
        base_job = {"blocks": [{"id": "b1", "original": "本文"}]}
        base_result = {"blocks": [{"id": "b1", "text": "本文"}]}

        cases: list[tuple[dict, object | None, bool]] = [
            ({**base_job, "glossary": "not-a-list"}, None, False),
            ({**base_job, "glossary": None}, None, False),
            ({**base_job, "glossary": ["   "]}, None, False),
            (base_job, {"glosssary": ["承認ゲート"]}, True),
            (base_job, None, True),
            (base_job, [{"term": "  "}], True),
        ]
        for job, glossary, include_file in cases:
            proc = self.exec_cli(
                job, base_result, glossary=glossary, include_glossary_file=include_file
            )
            self.assertNotEqual(proc.returncode, 0, msg=(job, glossary))
            self.assertIn("cannot read glossary", proc.stderr, msg=(job, glossary))

    def test_preserves_graph_ids_and_code_spans(self) -> None:
        job = {
            "blocks": [
                {
                    "id": "graph",
                    "original": "境界 `auth_gw-1` から `billing-api` へ送る経路「即時決済」を維持します。",
                }
            ]
        }
        result = {
            "blocks": [
                {
                    "id": "graph",
                    "text": "境界 `auth_gw-1` から `billing-api` への経路「即時決済」を維持します。",
                }
            ]
        }
        code, payload = self.run_cli(job, result)
        self.assertEqual(code, 0)
        self.assertEqual(payload, {"differences": []})

    def test_reports_missing_block(self) -> None:
        job = {"blocks": [{"id": "b1", "original": "テスト 1件"}]}
        result = {"blocks": []}
        code, payload = self.run_cli(job, result)
        self.assertEqual(code, 1)
        self.assertEqual(
            payload, {"differences": [{"id": "b1", "error": "missing in result"}]}
        )


if __name__ == "__main__":
    unittest.main()
