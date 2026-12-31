"""Tests for the my-diagram HTML/SVG and JSON -> PNG renderer."""

from __future__ import annotations

import json
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor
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


SCRIPT = SCRIPTS_DIR / "render_diagram.py"


def run_cli(*args: str, stdin: str | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, "-B", str(SCRIPT), *args],
        input=stdin,
        text=True,
        capture_output=True,
        check=False,
    )


class FreeformInputTests(unittest.TestCase):
    def test_svg_file_is_wrapped_without_its_prolog(self) -> None:
        doc = render_diagram.prepare_freeform_html(
            '\ufeff<?xml version="1.0"?>\n<!-- 図 -->\n<!DOCTYPE svg PUBLIC "a" "b">\n'
            '<svg viewBox="0 0 640 100"><text x="9" y="30">図</text></svg>\n',
            660,
        )
        self.assertIn('<section id="diagram" class="svg-only">\n<svg viewBox', doc)
        self.assertIn("--fig-w: 660px;", doc)
        self.assertNotIn("<?xml", doc)
        self.assertNotIn("DOCTYPE svg", doc)

    def test_fragment_is_framed_once(self) -> None:
        plain = render_diagram.prepare_freeform_html("<h1>題</h1><svg></svg><p>注</p>", 640)
        self.assertIn('<section id="diagram">\n<h1>題</h1>', plain)
        own = render_diagram.prepare_freeform_html(
            "<style>p{color:red}</style><main id='diagram'><p>図</p></main>", 640
        )
        self.assertNotIn("<section", own)
        for doc in (plain, own):
            self.assertIn('<marker id="arrow"', doc)

    def test_svg_file_may_end_with_a_comment(self) -> None:
        svg = "<svg><!-- a --><g></g></svg>"
        self.assertEqual(
            render_diagram.prepare_freeform_html(f"{svg}\n<!-- b -->\n", 640),
            render_diagram.prepare_freeform_html(svg, 640),
        )

    def test_full_document_keeps_its_own_style(self) -> None:
        meta = render_diagram.FREEFORM_META
        for before, after in (
            ("<!-- 図 -->\n<!doctype html>", "<title>t</title><main>図</main>"),
            ("", "<!-- 図 -->\n<html><body><main>図</main></body></html>"),
        ):
            with self.subTest(source=before + after):
                doc = render_diagram.prepare_freeform_html(before + after, 640)
                self.assertEqual(doc, before + meta + after)

    def test_cli_rejects_bad_arguments_before_opening_a_browser(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            out = str(Path(tmp) / "out.png")
            for args, message in (
                (["--html", "--width", "599", "-", out], "between 600 and 700"),
                (["--html", "--width", "701", "-", out], "between 600 and 700"),
                (["--html", "-"], "output PNG path"),
                (["--html", "--check", "-", out], "--check only validates JSON"),
                (["--width", "640", "-", out], "--width needs --html"),
            ):
                with self.subTest(args=args):
                    res = run_cli(*args, stdin="<p>図</p>")
                    self.assertNotEqual(res.returncode, 0)
                    self.assertIn(message, res.stderr)
            res = run_cli("--html", "-", out, stdin=" \n")
            self.assertEqual(res.returncode, 1)
            self.assertIn("empty", res.stderr)
            self.assertFalse(Path(out).exists())

    def test_session_is_closed_when_the_check_fails(self) -> None:
        calls: list[list[str]] = []

        def fake_run(cmd: list[str], **_: object) -> subprocess.CompletedProcess[str]:
            calls.append(cmd)
            stdout = '{"ok": false, "minFont": 12}' if "eval" in cmd else ""
            return subprocess.CompletedProcess(cmd, 0, stdout, "")

        with (
            tempfile.TemporaryDirectory() as tmp,
            mock.patch("render_diagram.shutil.which", return_value="/usr/bin/fake"),
            mock.patch("render_diagram.subprocess.run", side_effect=fake_run),
        ):
            out = Path(tmp) / "out.png"
            with self.assertRaises(render_diagram.ReadabilityError):
                render_diagram.capture_png("<p>図</p>", 640, out)
            self.assertFalse(out.exists())
        self.assertEqual(calls[-1][-1], "close")
        self.assertEqual(calls[-1][:3], calls[0][:3])
        self.assertFalse(any("screenshot" in cmd for cmd in calls))


@unittest.skipUnless(shutil.which("agent-browser"), "agent-browser is not installed")
class FreeformBrowserTests(unittest.TestCase):
    """The checks run inside the browser, so only a real page can show that they work."""

    def render(self, source: str, *args: str) -> tuple[subprocess.CompletedProcess[str], bytes | None]:
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "out.png"
            res = run_cli("--html", *args, "-", str(out), stdin=source)
            return res, out.read_bytes() if out.exists() else None

    def assert_refused(self, source: str, *messages: str) -> None:
        res, png = self.render(source)
        self.assertEqual(res.returncode, 1, msg=res.stdout)
        self.assertIsNone(png)
        for message in messages:
            self.assertIn(message, res.stderr)

    def test_captures_svg_at_double_width(self) -> None:
        svg = '<svg viewBox="0 0 660 120"><text x="20" y="40">十八px<tspan>の文字</tspan></text></svg>'
        res, png = self.render(svg, "--width", "660")
        self.assertEqual(res.returncode, 0, msg=res.stderr)
        self.assertEqual(json.loads(res.stdout)["minFont"], 18)
        self.assertEqual(render_diagram.validate_png_bytes(png or b"", 660), (1320, 240))

    def test_captures_the_only_element_of_a_full_document(self) -> None:
        res, png = self.render(
            "<!doctype html><body><main style='width:640px;height:120px;font-size:18px'>図"
            "<div hidden><p style='font-size:8px'>隠れた文字</p></div></main>"
        )
        self.assertEqual(res.returncode, 0, msg=res.stderr)
        self.assertIsNotNone(png)

    def test_refuses_text_that_scaling_makes_small(self) -> None:
        self.assert_refused(
            '<svg viewBox="0 0 1280 400"><text x="20" y="40" font-size="20">縮小</text></svg>',
            '"px": 10,',
        )
        self.assert_refused(
            '<p>本文</p><svg viewBox="0 0 590 80" width="590"><g transform="scale(.8)">'
            '<text x="9" y="30">縮小<tspan font-size="30">大</tspan></text></g></svg>'
            '<p style="font-size:20px;transform:scale(.5)">変形</p>',
            '"px": 14.4,',
            '"px": 10,',
        )

    def test_refuses_cut_text_wrong_width_and_missing_images(self) -> None:
        self.assert_refused(
            '<svg viewBox="0 0 640 100"><text x="600" y="40">はみ出す長い文字列</text></svg>',
            "cut off",
        )
        self.assert_refused(
            "<!doctype html><body><main style='width:680px;font-size:18px'>図"
            "<img src='none.png'></main>",
            "frame is 680px wide, expected 640px",
            "data: URIs",
        )
        self.assert_refused(
            '<div style="width:900px;height:120px">広すぎる図</div>', "overflows the frame"
        )
        self.assert_refused(
            '<svg viewBox="0 0 640 100"><path d="M-40 60H90" stroke="red"/>'
            '<text x="20" y="40">図</text><image href="data:image/png;base64,AAAA"/></svg>',
            "shapes run outside the frame",
            "images did not load",
        )

    def test_refuses_small_text_outside_ordinary_text_nodes(self) -> None:
        self.assert_refused(
            "<style>.note::after{content:'注記';font-size:8px}</style><p class='note'>図</p>"
            "<div style='font-size:9px'><p style='display:contents'>小さい</p></div>"
            "<p style='scale:100% 50%'>縮小</p>",
            '"P::after", "px": 8,',
            '"text": "小さい"',
            '"text": "縮小"',
        )

    def test_scripts_do_not_run_and_only_the_checked_element_is_captured(self) -> None:
        res, png = self.render(
            "<!doctype html><body><div data-diagram-root style='width:640px;height:300px'></div>"
            "<main id='diagram' style='width:640px;height:120px;font-size:18px'>図</main>"
            "<script>document.getElementById('diagram').style.fontSize = '8px'</script>"
        )
        self.assertEqual(res.returncode, 0, msg=res.stderr)
        self.assertEqual(render_diagram.validate_png_bytes(png or b"", 640), (1280, 240))

    @unittest.skipUnless(shutil.which("playwright-cli"), "playwright-cli is not installed")
    def test_fallback_browser_applies_the_same_checks(self) -> None:
        svg = '<svg viewBox="0 0 {0} 200"><text x="20" y="40">図</text></svg>'
        res, png = self.render(svg.format(640), "--renderer", "playwright-cli")
        self.assertEqual(res.returncode, 0, msg=res.stderr)
        self.assertEqual(render_diagram.validate_png_bytes(png or b"", 640), (1280, 400))
        res, png = self.render(svg.format(1280), "--renderer", "playwright-cli")
        self.assertIn('"px": 9,', res.stderr)
        self.assertIsNone(png)

    def test_every_documented_pattern_passes(self) -> None:
        patterns = SCRIPTS_DIR.parent / "references" / "patterns.md"
        blocks = re.findall(r"```html\n(.*?)```", patterns.read_text(encoding="utf-8"), re.DOTALL)
        self.assertGreaterEqual(len(blocks), 5)
        with ThreadPoolExecutor(len(blocks)) as pool:
            for block, (res, png) in zip(blocks, pool.map(self.render, blocks)):
                with self.subTest(pattern=block.splitlines()[0]):
                    self.assertEqual(res.returncode, 0, msg=res.stderr)
                    self.assertIsNotNone(png)


if __name__ == "__main__":
    unittest.main()
