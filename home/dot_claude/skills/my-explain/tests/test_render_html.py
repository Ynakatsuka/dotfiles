"""Unit tests for the my-explain JSON -> HTML renderer."""

from __future__ import annotations

import base64
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from typing import Any

SCRIPTS_DIR = Path(__file__).resolve().parent.parent / "scripts"
if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

import render_html

PIXEL_PNG = (
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGMQMgn7Dw"
    "AClAGcHVtGXwAAAABJRU5ErkJggg=="
)


def sample_rationale_doc() -> dict[str, Any]:
    return {
        "title": "ADR-004: 非同期キュー導入の思考経緯",
        "tags": ["設計解説", "checkout"],
        "summary": "在庫引当の遅延が決済全体を止める問題に対し、同期呼び出しを非同期イベントへ切り離した設計です。",
        "baseline": {
            "title": "決済 API から在庫 API を同期呼び出し",
            "description": "最小構成だが、在庫側の応答遅延がそのまま決済タイムアウトへ波及する。",
            "evidence": "thought_experiment",
        },
        "forces": [
            {
                "kind": "technical",
                "label": "セール時のピーク 5,000 req/s",
                "detail": "DB ロック競合で在庫 API の p99 が悪化する。",
                "evidence": "confirmed",
                "sources": ["docs/adr/0004.md"],
            },
            {
                "kind": "historical",
                "label": "既存の在庫 DB は半年以内に刷新できない",
                "detail": "基幹システム連携が残っており、スキーマ変更が凍結されている。",
                "evidence": "confirmed",
                "sources": ["PR #88"],
            },
        ],
        "decisions": [
            {
                "id": "D1",
                "trigger": "素朴案では在庫 API の遅延が決済を道連れにする",
                "question": "決済完了と在庫引当の結合をどう切るか",
                "decision": "決済完了時に `order.paid` イベントを発行し、在庫引当を非同期ワーカーへ移す",
                "rationale": "決済の可用性を在庫 DB の負荷から隔離できる。",
                "consequence": "決済直後に在庫不足が判明する結果整合性の隙間が生まれる",
                "evidence": "confirmed",
                "rejected": [
                    {
                        "option": "同期タイムアウト短縮＋リトライ",
                        "whyNot": "リトライ嵐で在庫 DB の負荷をさらに悪化させる",
                    }
                ],
                "sources": ["docs/adr/0004.md", "src/checkout/pay.go:52"],
            },
            {
                "id": "D2",
                "trigger": "D1 の結果整合性により、決済後の在庫切れが発生し得る",
                "question": "非同期引当が失敗した注文をどう補償するか",
                "decision": "補償トランザクションで自動返金と通知を行う",
                "consequence": "返金冪等キーの管理と監査ログが必要になる",
                "evidence": "inferred",
                "rejected": [
                    {
                        "option": "2相コミット（分散トランザクション）",
                        "whyNot": "外部決済ゲートウェイが対応せず実装・運用負荷も過大",
                    }
                ],
                "sources": ["src/worker/refund.go:18"],
            },
        ],
        "structure": {
            "title": "結果としての処理フロー",
            "kind": "flow",
            "groups": [
                {
                    "label": "同期パス",
                    "nodes": [
                        {
                            "actor": "Checkout API",
                            "tone": 1,
                            "title": "決済確定と `order.paid` 発行",
                            "why": "D1 により在庫 DB を待たない",
                            "edge": "メッセージキュー経由",
                            "sources": ["src/checkout/pay.go:52"],
                        },
                        {
                            "actor": "Inventory Worker",
                            "tone": 2,
                            "title": "在庫引当を実行",
                            "note": "在庫不足なら自動返金ジョブを起動（D2）",
                        },
                    ],
                }
            ],
        },
        "fences": [
            {
                "invariant": "Checkout API から在庫 DB へ直接同期クエリを戻さない",
                "why": "セール時の障害波及を再び引き起こすため（D1）",
                "revisitWhen": "在庫 DB の刷新が完了し p99 10ms 以内で水平スケール可能になった場合",
                "evidence": "confirmed",
            }
        ],
        "unknowns": [
            {
                "item": "自動返金の上限件数アラート閾値が 1% である根拠",
                "ask": "CS チームまたは ADR 作成者に運用許容ラインを確認",
            }
        ],
        "links": [
            {"label": "ADR-0004 原文", "url": "https://example.com/adr/0004"}
        ],
    }


class RenderHtmlTests(unittest.TestCase):
    def test_renders_full_rationale_document(self) -> None:
        html_out = render_html.render_document(sample_rationale_doc())
        self.assertIn("<!doctype html>", html_out)
        self.assertIn("ADR-004: 非同期キュー導入の思考経緯", html_out)
        self.assertIn("技術・要件の制約", html_out)
        self.assertIn("当時の外的制約（経路依存）", html_out)
        self.assertIn("<code>order.paid</code>", html_out)
        self.assertIn("選ばなかった案（1件）", html_out)
        self.assertIn("✓ 確認済み", html_out)
        self.assertIn("≈ 推定", html_out)
        self.assertIn("◆ 思考実験", html_out)
        self.assertIn("触る前に知るべき前提（見直し条件）", html_out)
        self.assertIn("未確認・当事者に確認すべきこと", html_out)
        self.assertNotIn("<script", html_out)

    def test_renders_paper_chapters_with_offline_assets_and_evidence(self) -> None:
        doc = {
            "title": "技術報告書の解説",
            "summary": "選択を実行より先に行う。",
            "chapters": [
                {
                    "title": "選択と評価",
                    "blocks": [
                        {
                            "type": "paragraph",
                            "text": "この式の根拠は `Eq. (1)`。",
                            "evidence": "confirmed",
                            "sources": ["Paper p. 7"],
                        },
                        {
                            "type": "equation",
                            "lines": ["x < y", "B = k × b"],
                            "evidence": "inferred",
                            "calculation": True,
                            "sources": ["Paper p. 8"],
                        },
                        {
                            "type": "table",
                            "title": "比較",
                            "columns": ["設定", "時間"],
                            "rows": [["Baseline", "1 ms\n2 ms"]],
                            "evidence": "confirmed",
                            "sources": ["Paper p. 11"],
                        },
                    ],
                },
                {
                    "title": "実行経路",
                    "blocks": [
                        {
                            "type": "figure",
                            "title": "並行する処理",
                            "alt": 'GPU と "SSD" の間の転送',
                            "pngBase64": PIXEL_PNG,
                            "evidence": "inferred",
                        },
                        {"type": "paragraph", "text": "記載なし", "evidence": "unknown"},
                    ],
                },
            ],
        }
        output = render_html.render_document(doc)
        self.assertIn('href="#chapter-2"', output)
        self.assertIn('id="chapter-2"', output)
        self.assertIn("<code>Eq. (1)</code>", output)
        self.assertIn("原文の記述", output)
        self.assertIn("Paper p. 7", output)
        self.assertIn("<div>x &lt; y</div><div>B = k × b</div>", output)
        self.assertIn("解説者の概算・計算", output)
        self.assertIn("Paper p. 8", output)
        self.assertIn("解説者の推定・評価", output)
        self.assertIn('class="paper-table-scroll" tabindex="0" role="region" aria-label="比較"', output)
        self.assertIn("<caption>比較</caption>", output)
        self.assertIn("<td>1 ms<br>2 ms</td>", output)
        self.assertIn('src="data:image/png;base64,', output)
        self.assertIn('alt="GPU と &quot;SSD&quot; の間の転送"', output)
        self.assertIn("記載なし", output)
        self.assertNotIn("<script", output)
        self.assertNotIn('src="http', output)

    def test_rejects_invalid_paper_data(self) -> None:
        base = {"title": "Paper", "summary": "Summary"}
        invalid = [
            ([], "chapters: non-empty list"),
            ([{"title": "章", "blocks": []}], "blocks: non-empty list"),
        ]
        blocks = [
            ({"type": "paragraph", "text": "Claim", "evidence": "confirmed"}, "require a source"),
            (
                {"type": "equation", "lines": ["x"], "evidence": "unknown", "calculation": True},
                "only inferred",
            ),
            (
                {"type": "equation", "lines": ["x"], "evidence": "inferred", "calculation": True},
                "calculations require a source",
            ),
            (
                {
                    "type": "table", "title": "Table", "columns": ["a", "b"],
                    "rows": [["one"]], "evidence": "inferred",
                },
                "expected 2 cells",
            ),
            (
                {
                    "type": "figure", "title": "Figure", "alt": "Description",
                    "pngBase64": "https://example.com/figure.png", "evidence": "inferred",
                },
                "invalid base64",
            ),
        ]
        invalid.extend(([{"title": "章", "blocks": [block]}], error) for block, error in blocks)
        for chapters, error in invalid:
            with self.subTest(error=error), self.assertRaisesRegex(render_html.ValidationError, error):
                render_html.render_document({**base, "chapters": chapters})
        with self.assertRaisesRegex(render_html.ValidationError, "unknown key.*decisions"):
            render_html.render_document({**base, "chapters": [], "decisions": []})

    def test_rejects_incomplete_or_corrupt_paper_png(self) -> None:
        png = base64.b64decode(PIXEL_PNG)
        invalid = [
            (png[:8], "incomplete PNG image"),
            (png[:-12], "incomplete PNG image"),
            (png[:-1] + bytes([png[-1] ^ 1]), "invalid PNG chunk checksum"),
        ]
        for data, error in invalid:
            with self.subTest(error=error), self.assertRaisesRegex(render_html.ValidationError, error):
                render_html.validate_paper_png(base64.b64encode(data).decode("ascii"), "pngBase64")

    def test_renders_mechanism_only_document(self) -> None:
        doc = {
            "title": "ログイン処理の流れ",
            "summary": "OAuth コールバックでセッションを発行し、HttpOnly Cookie に保存します。",
            "structure": {
                "kind": "flow",
                "nodes": [
                    {"actor": "Browser", "title": "認可コードを受け取る", "edge": "GET /callback"},
                    {"actor": "Auth Server", "title": "トークン交換とセッション作成"},
                ],
            },
        }
        html_out = render_html.render_document(doc)
        self.assertIn("現在の構成と流れ", html_out)
        self.assertIn("Browser", html_out)
        self.assertIn("Auth Server", html_out)
        self.assertNotIn("意思決定の連鎖", html_out)

    def test_escapes_html_and_preserves_inline_code(self) -> None:
        doc = {
            "title": "XSS <script>alert(1)</script> 対策",
            "summary": "入力 `<img src=x onerror=1>` を安全にエスケープします。",
            "decisions": [
                {
                    "question": "エスケープ位置をどこに置くか",
                    "decision": "出力直前に `html.escape` を適用する",
                    "evidence": "confirmed",
                }
            ],
        }
        html_out = render_html.render_document(doc)
        self.assertNotIn("<script>alert(1)</script>", html_out)
        self.assertIn("&lt;script&gt;alert(1)&lt;/script&gt;", html_out)
        self.assertIn("<code>&lt;img src=x onerror=1&gt;</code>", html_out)

    def test_rejects_homeport_forbidden_choice_words(self) -> None:
        doc = sample_rationale_doc()
        doc["decisions"][0]["rationale"] = "複数の選択肢を比較した結果です。"
        with self.assertRaisesRegex(render_html.ValidationError, "選択肢"):
            render_html.render_document(doc)

    def test_rejects_missing_decisions_and_structure(self) -> None:
        with self.assertRaisesRegex(render_html.ValidationError, "decisions"):
            render_html.render_document({"title": "空", "summary": "中身なし"})

    def test_rejects_unknown_top_level_key(self) -> None:
        doc = sample_rationale_doc()
        doc["decision"] = []
        with self.assertRaisesRegex(render_html.ValidationError, "unknown key"):
            render_html.render_document(doc)

    def test_rejects_non_https_or_hostless_links(self) -> None:
        for bad_url in ("javascript:alert(1)", "http://example.com/a", "https://"):
            doc = sample_rationale_doc()
            doc["links"] = [{"label": "bad", "url": bad_url}]
            with self.assertRaisesRegex(render_html.ValidationError, "https://"):
                render_html.render_document(doc)

    def test_rejects_missing_evidence_on_decision(self) -> None:
        doc = sample_rationale_doc()
        del doc["decisions"][0]["evidence"]
        with self.assertRaisesRegex(render_html.ValidationError, "evidence is required"):
            render_html.render_document(doc)

    def test_rejects_nested_unknown_keys_non_bool_state_and_both_groups_and_nodes(self) -> None:
        doc = sample_rationale_doc()
        doc["decisions"][0]["why_not"] = "typo"
        with self.assertRaisesRegex(render_html.ValidationError, "unknown key"):
            render_html.render_document(doc)

        doc2 = {
            "title": "状態",
            "summary": "要約",
            "structure": {"nodes": [{"title": "A", "state": "false"}]},
        }
        with self.assertRaisesRegex(render_html.ValidationError, "boolean is required"):
            render_html.render_document(doc2)

        doc3 = {
            "title": "重複",
            "summary": "要約",
            "structure": {
                "groups": [{"nodes": [{"title": "A"}]}],
                "nodes": [{"title": "B"}],
            },
        }
        with self.assertRaisesRegex(render_html.ValidationError, "either 'groups' or 'nodes'"):
            render_html.render_document(doc3)

    def test_architecture_does_not_add_implicit_connectors(self) -> None:
        doc = {
            "title": "独立コンポーネント",
            "summary": "同期 API とバッチは独立した境界です。",
            "structure": {
                "kind": "architecture",
                "groups": [
                    {"label": "API", "nodes": [{"title": "A"}, {"title": "B"}]},
                    {"label": "Batch", "nodes": [{"title": "C"}]},
                ],
            },
        }
        html_out = render_html.render_document(doc)
        self.assertNotIn('<div class="connector">', html_out)

    def test_cli_rejects_symlinks_and_lone_surrogates_without_truncation(self) -> None:
        script = SCRIPTS_DIR / "render_html.py"
        payload = json.dumps(sample_rationale_doc(), ensure_ascii=False)
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            secret = tmp_path / "secret.txt"
            secret.write_text("KEEP", encoding="utf-8")

            file_link = tmp_path / "out.html"
            file_link.symlink_to(secret)
            res = subprocess.run(
                [sys.executable, "-B", str(script), "-", str(file_link)],
                input=payload,
                text=True,
                capture_output=True,
                check=False,
            )
            self.assertNotEqual(res.returncode, 0)
            self.assertEqual(secret.read_text(encoding="utf-8"), "KEEP")

            real_dir = tmp_path / "real_dir"
            real_dir.mkdir()
            dir_link = tmp_path / "dir_link"
            dir_link.symlink_to(real_dir)
            res_dir = subprocess.run(
                [sys.executable, "-B", str(script), "-", str(dir_link / "out.html")],
                input=payload,
                text=True,
                capture_output=True,
                check=False,
            )
            self.assertNotEqual(res_dir.returncode, 0)
            self.assertFalse((real_dir / "out.html").exists())

            existing = tmp_path / "existing.html"
            existing.write_text("ORIGINAL", encoding="utf-8")
            bad_json = '{"title":"\\ud800","summary":"s","decisions":[{"question":"q","decision":"d","evidence":"confirmed"}]}'
            chk = subprocess.run(
                [sys.executable, "-B", str(script), "--check", "-"],
                input=bad_json,
                text=True,
                capture_output=True,
                check=False,
            )
            self.assertNotEqual(chk.returncode, 0)
            wr = subprocess.run(
                [sys.executable, "-B", str(script), "-", str(existing)],
                input=bad_json,
                text=True,
                capture_output=True,
                check=False,
            )
            self.assertNotEqual(wr.returncode, 0)
            self.assertEqual(existing.read_text(encoding="utf-8"), "ORIGINAL")

    def test_rejects_invalid_evidence_label(self) -> None:
        doc = sample_rationale_doc()
        doc["decisions"][0]["evidence"] = "guessed"
        with self.assertRaisesRegex(render_html.ValidationError, "evidence"):
            render_html.render_document(doc)

    def test_cross_group_edge_renders_between_groups(self) -> None:
        doc = {
            "title": "配備パイプライン",
            "summary": "ソースからホームへ展開します。",
            "structure": {
                "groups": [
                    {
                        "label": "ソース",
                        "nodes": [{"title": "編集", "edge": "chezmoi apply"}],
                    },
                    {
                        "label": "配備先",
                        "nodes": [{"title": "展開"}],
                    },
                ]
            },
        }
        html_out = render_html.render_document(doc)
        group_close = html_out.index("    </div>\n    <div class=\"connector\">")
        self.assertGreater(group_close, 0)
        self.assertIn("chezmoi apply", html_out[group_close : group_close + 120])

    def test_fences_sources_render_and_remain_optional(self) -> None:
        doc_without_sources = sample_rationale_doc()
        html_without = render_html.render_document(doc_without_sources)
        fence_start = html_without.index('<div class="fence-card">')
        fence_end = html_without.index("</div>\n    </div>\n  </section>", fence_start)
        self.assertNotIn('<div class="sources">', html_without[fence_start:fence_end])

        doc_with_sources = sample_rationale_doc()
        doc_with_sources["fences"][0]["sources"] = [
            "docs/adr/0004.md",
            "src/checkout/pay.go:52 <raw>",
        ]
        html_with = render_html.render_document(doc_with_sources)
        fence_start = html_with.index('<div class="fence-card">')
        fence_end = html_with.index("</div>\n    </div>\n  </section>", fence_start)
        fence_block = html_with[fence_start:fence_end]
        self.assertIn(
            '<div class="sources"><span>根拠:</span> '
            "<code>docs/adr/0004.md</code> "
            "<code>src/checkout/pay.go:52 &lt;raw&gt;</code></div>",
            fence_block,
        )

        doc_bad_type = sample_rationale_doc()
        doc_bad_type["fences"][0]["sources"] = "docs/adr/0004.md"
        with self.assertRaisesRegex(render_html.ValidationError, r"fences\[0\]\.sources"):
            render_html.render_document(doc_bad_type)

        doc_empty_item = sample_rationale_doc()
        doc_empty_item["fences"][0]["sources"] = ["  "]
        with self.assertRaisesRegex(render_html.ValidationError, r"fences\[0\]\.sources\[0\]"):
            render_html.render_document(doc_empty_item)

    def test_cli_stdin_to_file_and_check_mode(self) -> None:
        script = SCRIPTS_DIR / "render_html.py"
        payload = json.dumps(sample_rationale_doc(), ensure_ascii=False)
        with tempfile.TemporaryDirectory() as tmp:
            out_file = Path(tmp) / "explain-test.html"
            res = subprocess.run(
                [sys.executable, "-B", str(script), "-", str(out_file)],
                input=payload,
                text=True,
                capture_output=True,
                check=False,
            )
            self.assertEqual(res.returncode, 0, msg=res.stderr)
            self.assertTrue(out_file.exists())
            content = out_file.read_text(encoding="utf-8")
            self.assertIsNone(render_html.PAGE_MAX_WIDTH.search(content))

            chk = subprocess.run(
                [sys.executable, "-B", str(script), "--check", "-"],
                input=payload,
                text=True,
                capture_output=True,
                check=False,
            )
            self.assertEqual(chk.returncode, 0, msg=chk.stderr)

            schema = subprocess.run(
                [sys.executable, "-B", str(script), "--schema"],
                text=True,
                capture_output=True,
                check=False,
            )
            self.assertEqual(schema.returncode, 0, msg=schema.stderr)
            # Schema example itself must render cleanly!
            self.assertIn("<!doctype html>", render_html.render_document(json.loads(schema.stdout)))


if __name__ == "__main__":
    unittest.main()
