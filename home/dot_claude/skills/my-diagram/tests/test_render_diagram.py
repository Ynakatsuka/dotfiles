"""Unit tests for the my-diagram JSON -> HTML/PNG renderer."""

from __future__ import annotations

import json
import re
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

SCRIPTS_DIR = Path(__file__).resolve().parent.parent / "scripts"
if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

import render_diagram


def fake_png_bytes(width: int = 1280, height: int = 900) -> bytes:
    return b"\x89PNG\r\n\x1a\n" + struct.pack(">I", 13) + b"IHDR" + struct.pack(">II", width, height) + b"\x00" * 16


class RenderDiagramTests(unittest.TestCase):
    def test_all_schema_examples_render_cleanly(self) -> None:
        for kind, example in render_diagram.SCHEMA_EXAMPLES.items():
            with self.subTest(kind=kind):
                html_out, width = render_diagram.render_diagram_html(example)
                self.assertIn("<!doctype html>", html_out)
                self.assertIn('<section id="diagram">', html_out)
                self.assertEqual(width, 640)
                self.assertNotIn("<script", html_out)
                # Ensure no font-size rule in CSS drops below 18px.
                font_sizes = [
                    float(m) for m in re.findall(r"font-size:\s*([0-9.]+)px", html_out)
                ]
                self.assertTrue(font_sizes)
                self.assertGreaterEqual(min(font_sizes), 18.0)

    def test_escapes_html_and_formats_inline_code(self) -> None:
        doc = {
            "kind": "flow",
            "title": "XSS <script>alert(1)</script> 検証",
            "steps": [
                {
                    "actor": "API",
                    "title": "`html.escape` で `<img onerror=1>` を無害化",
                }
            ],
        }
        html_out, _ = render_diagram.render_diagram_html(doc)
        self.assertNotIn("<script>alert(1)</script>", html_out)
        self.assertIn("&lt;script&gt;alert(1)&lt;/script&gt;", html_out)
        self.assertIn("<code>html.escape</code>", html_out)
        self.assertIn("<code>&lt;img onerror=1&gt;</code>", html_out)

    def test_validates_width_bounds(self) -> None:
        for bad_width in (599, 701, True, "640"):
            doc = {
                "kind": "flow",
                "title": "幅チェック",
                "width": bad_width,
                "steps": [{"title": "ステップ1"}],
            }
            with self.assertRaisesRegex(render_diagram.ValidationError, "width"):
                render_diagram.render_diagram_html(doc)

        ok_doc = {
            "kind": "flow",
            "title": "幅チェック",
            "width": 700,
            "steps": [{"title": "ステップ1"}],
        }
        html_out, width = render_diagram.render_diagram_html(ok_doc)
        self.assertEqual(width, 700)
        self.assertIn("--fig-w: 700px;", html_out)

    def test_rejects_unknown_kind_and_unknown_keys(self) -> None:
        with self.assertRaisesRegex(render_diagram.ValidationError, "kind"):
            render_diagram.render_diagram_html({"kind": "pie", "title": "NG"})

        doc = dict(render_diagram.SCHEMA_EXAMPLES["architecture"])
        doc["extra_field"] = 123
        with self.assertRaisesRegex(render_diagram.ValidationError, "unknown key"):
            render_diagram.render_diagram_html(doc)

    def test_flow_rejects_more_than_two_branches_and_mixed_groups_steps(self) -> None:
        doc = {
            "kind": "flow",
            "title": "分岐上限",
            "steps": [
                {
                    "title": "判定",
                    "branches": [
                        {"condition": "A", "title": "1"},
                        {"condition": "B", "title": "2"},
                        {"condition": "C", "title": "3"},
                    ],
                }
            ],
        }
        with self.assertRaisesRegex(render_diagram.ValidationError, "1 to 2 branches"):
            render_diagram.render_diagram_html(doc)

        mixed = {
            "kind": "flow",
            "title": "重複",
            "groups": [{"steps": [{"title": "A"}]}],
            "steps": [{"title": "B"}],
        }
        with self.assertRaisesRegex(render_diagram.ValidationError, "either 'groups' or 'steps'"):
            render_diagram.render_diagram_html(mixed)

    def test_compare_requires_2_to_4_items(self) -> None:
        one_item = {
            "kind": "compare",
            "title": "少なすぎる",
            "items": [{"label": "A", "summary": "のみ"}],
        }
        with self.assertRaisesRegex(render_diagram.ValidationError, "2 to 4 items"):
            render_diagram.render_diagram_html(one_item)

    def test_cli_schema_check_and_html_output(self) -> None:
        script = SCRIPTS_DIR / "render_diagram.py"
        schema = subprocess.run(
            [sys.executable, "-B", str(script), "--schema", "cause"],
            text=True,
            capture_output=True,
            check=False,
        )
        self.assertEqual(schema.returncode, 0, msg=schema.stderr)
        payload = schema.stdout

        chk = subprocess.run(
            [sys.executable, "-B", str(script), "--check", "-"],
            input=payload,
            text=True,
            capture_output=True,
            check=False,
        )
        self.assertEqual(chk.returncode, 0, msg=chk.stderr)
        self.assertIn("OK (cause, 640px)", chk.stdout)

        with tempfile.TemporaryDirectory() as tmp:
            out_html = Path(tmp) / "out.html"
            res = subprocess.run(
                [sys.executable, "-B", str(script), "-", str(out_html)],
                input=payload,
                text=True,
                capture_output=True,
                check=False,
            )
            self.assertEqual(res.returncode, 0, msg=res.stderr)
            self.assertTrue(out_html.is_file())
            self.assertIn("夜間バッチ遅延の因果関係", out_html.read_text(encoding="utf-8"))

    def test_cli_rejects_symlinks_and_lone_surrogates(self) -> None:
        script = SCRIPTS_DIR / "render_diagram.py"
        payload = json.dumps(render_diagram.SCHEMA_EXAMPLES["flow"], ensure_ascii=False)
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            secret = tmp_path / "secret.txt"
            secret.write_text("KEEP", encoding="utf-8")
            link = tmp_path / "out.html"
            link.symlink_to(secret)

            res = subprocess.run(
                [sys.executable, "-B", str(script), "-", str(link)],
                input=payload,
                text=True,
                capture_output=True,
                check=False,
            )
            self.assertNotEqual(res.returncode, 0)
            self.assertEqual(secret.read_text(encoding="utf-8"), "KEEP")

            bad_json = '{"kind":"flow","title":"\\ud800","steps":[{"title":"s"}]}'
            bad = subprocess.run(
                [sys.executable, "-B", str(script), "--check", "-"],
                input=bad_json,
                text=True,
                capture_output=True,
                check=False,
            )
            self.assertNotEqual(bad.returncode, 0)

    def test_parse_eval_json_handles_plain_and_double_encoded_json(self) -> None:
        self.assertEqual(
            render_diagram._parse_eval_json('{"ok": true, "minFont": 18}'),
            {"ok": True, "minFont": 18},
        )
        self.assertEqual(
            render_diagram._parse_eval_json('"{\\"ok\\": true, \\"minFont\\": 18}"'),
            {"ok": True, "minFont": 18},
        )
        for bad in ("not json", '"{bad}"', '{"ok": "true"}'):
            with self.assertRaises(render_diagram.RenderError):
                render_diagram._parse_eval_json(bad)

    def test_rejects_trailing_edge_and_omits_invented_factor_edge(self) -> None:
        bad_cause = {
            "kind": "cause",
            "title": "末尾エッジ",
            "chain": [{"title": "現象", "edge": "どこにも行かない"}],
        }
        with self.assertRaisesRegex(render_diagram.ValidationError, "last chain item"):
            render_diagram.render_diagram_html(bad_cause)

        bad_flow = {
            "kind": "flow",
            "title": "末尾エッジ",
            "steps": [{"title": "最後", "edge": "なし"}],
        }
        with self.assertRaisesRegex(render_diagram.ValidationError, "final step"):
            render_diagram.render_diagram_html(bad_flow)

        single_factor = {
            "kind": "cause",
            "title": "単一要因",
            "factors": [{"label": "設定漏れ"}],
            "chain": [{"title": "現象"}],
        }
        html_out, _ = render_diagram.render_diagram_html(single_factor)
        self.assertNotIn("重なって発生", html_out)

    def test_rejects_symlinked_ancestor_directory(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            real_dir = tmp_path / "real"
            real_dir.mkdir()
            link_dir = tmp_path / "link"
            link_dir.symlink_to(real_dir)
            nested_out = link_dir / "nested" / "out.html"
            with self.assertRaisesRegex(render_diagram.ValidationError, "symlinked directory"):
                render_diagram.write_bytes_safely(nested_out, b"<html></html>")
            self.assertFalse((real_dir / "nested").exists())

    def test_readability_error_never_retries_or_falls_back(self) -> None:
        html_doc, width = render_diagram.render_diagram_html(
            render_diagram.SCHEMA_EXAMPLES["compare"]
        )
        with tempfile.TemporaryDirectory() as tmp:
            out_png = Path(tmp) / "out.png"
            out_png.write_bytes(b"ORIGINAL")
            with (
                mock.patch("render_diagram.shutil.which", return_value="/usr/bin/fake"),
                mock.patch(
                    "render_diagram._capture_with_agent_browser",
                    side_effect=render_diagram.ReadabilityError("minFont 12 < 18"),
                ) as mock_ab,
                mock.patch("render_diagram._capture_with_playwright_cli") as mock_pw,
            ):
                with self.assertRaises(render_diagram.ReadabilityError):
                    render_diagram.capture_png(html_doc, width, out_png)
                self.assertEqual(mock_ab.call_count, 1)
                self.assertEqual(mock_pw.call_count, 0)
                self.assertEqual(out_png.read_bytes(), b"ORIGINAL")

    def test_capture_png_falls_back_to_playwright_after_agent_browser_failures(self) -> None:
        html_doc, width = render_diagram.render_diagram_html(
            render_diagram.SCHEMA_EXAMPLES["compare"]
        )
        with tempfile.TemporaryDirectory() as tmp:
            out_png = Path(tmp) / "out.png"

            def fake_playwright(_html: Path, png_path: Path, _width: int) -> dict[str, object]:
                png_path.write_bytes(fake_png_bytes(width * 2, 1000))
                return {"ok": True, "renderer": "playwright-cli"}

            with (
                mock.patch("render_diagram.shutil.which", return_value="/usr/bin/fake"),
                mock.patch(
                    "render_diagram._capture_with_agent_browser",
                    side_effect=render_diagram.RenderError("browser crashed"),
                ) as mock_ab,
                mock.patch(
                    "render_diagram._capture_with_playwright_cli",
                    side_effect=fake_playwright,
                ) as mock_pw,
            ):
                metrics = render_diagram.capture_png(html_doc, width, out_png)
                self.assertEqual(mock_ab.call_count, 2)
                self.assertEqual(mock_pw.call_count, 1)
                self.assertEqual(metrics["renderer"], "playwright-cli")
                self.assertEqual(metrics["pngWidth"], width * 2)
                self.assertIn("browser crashed", metrics["fallback_from"])
                self.assertTrue(out_png.is_file())


if __name__ == "__main__":
    unittest.main()
