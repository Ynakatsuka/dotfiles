"""Check free-form HTML/SVG or JSON diagrams for phone readability and capture 2x ONGs.

Design goals:
- Zero third-party dependencies (Python 3 standard library only).
- `--html` takes any self-contained HTML/SVG drawing. SVG files and HTML fragments get the shared
  palette, fonts, and arrow marker; full HTML documents are captured as they are.
- JSON input supports four simple diagram types:
  - architecture: grouped components / boundaries and key relations
  - flow: ordered top-to-bottom process / sequence steps (with optional 2-way branches)
  - cause: root cause -> trigger -> propagation -> symptom causal chain + countermeasure
  - compare: vertical stacked before/after or option comparison cards + trade-off verdict
- Enforces phone readability by construction:
  - Frame width 600..700 CSS px (default 640)
  - Minimum font size 18 CSS px across all body text, labels, chips, badges, and notes
  - 2x scale PNG capture via agent-browser (playwright-cli fallback) with in-browser checks of
    the rendered text size (SVG and CSS scaling included), frame width, and overflow before
    saving the screenshot.
"""

from __future__ import annotations

import argparse
import html
import json
import os
import re
import secrets
import shutil
import struct
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any

MIN_WIDTH = 600
MAX_WIDTH = 700
DEFAULT_WIDTH = 640
MIN_FONT_PX = 18
CMD_TIMEOUT_SEC = 45
CLOSE_TIMEOUT_SEC = 10
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"

VALID_KINDS = ("architecture", "flow", "cause", "compare")
VALID_TONES = (1, 2, 3, 4, 5)
VALID_ARCH_LAYOUTS = ("stack", "grid")
VALID_RELATION_STYLES = ("solid", "dashed")
VALID_POINT_KINDS = ("pro", "con", "neutral")

ALLOWED_COMMON_KEYS = frozenset({"kind", "title", "subtitle", "width", "caption"})
ALLOWED_ARCH_TOP = ALLOWED_COMMON_KEYS | frozenset({"groups", "relations"})
ALLOWED_ARCH_GROUP = frozenset({"label", "tone", "layout", "nodes", "edge"})
ALLOWED_ARCH_NODE = frozenset({"id", "actor", "title", "detail", "badge", "tone"})
ALLOWED_ARCH_REL = frozenset({"from", "to", "label", "style", "tone"})

ALLOWED_FLOW_TOP = ALLOWED_COMMON_KEYS | frozenset({"groups", "steps"})
ALLOWED_FLOW_GROUP = frozenset({"label", "tone", "steps", "edge"})
ALLOWED_FLOW_STEP = frozenset(
    {"id", "actor", "tone", "title", "detail", "note", "edge", "dashed", "state", "branches"}
)
ALLOWED_FLOW_BRANCH = frozenset({"condition", "title", "detail", "tone"})

ALLOWED_CAUSE_TOP = ALLOWED_COMMON_KEYS | frozenset(
    {"factors", "factorsEdge", "chain", "countermeasure"}
)
ALLOWED_CAUSE_FACTOR = frozenset({"label", "detail", "tone"})
ALLOWED_CAUSE_STAGE = frozenset({"stage", "tag", "tone", "title", "detail", "impact", "edge"})
ALLOWED_CAUSE_FIX = frozenset({"target", "title", "detail"})

ALLOWED_COMPARE_TOP = ALLOWED_COMMON_KEYS | frozenset({"items", "verdict"})
ALLOWED_COMPARE_ITEM = frozenset({"label", "badge", "tone", "summary", "steps", "points"})
ALLOWED_COMPARE_POINT = frozenset({"kind", "text"})
ALLOWED_COMPARE_VERDICT = frozenset({"title", "detail"})

INLINE_CODE_RE = re.compile(r"`([^`\n]+)`")

POINT_META: dict[str, tuple[str, str]] = {
    "pro": ("pro", "＋"),
    "con": ("con", "−"),
    "neutral": ("neutral", "・"),
}

SCHEMA_EXAMPLES: dict[str, dict[str, Any]] = {
    "architecture": {
        "kind": "architecture",
        "title": "通知配信パイプラインの構成",
        "subtitle": "API とワーカーをキューで分離し、外部送信の遅延を隔離する",
        "width": 640,
        "groups": [
            {
                "label": "受付レイヤー",
                "tone": 1,
                "layout": "stack",
                "nodes": [
                    {
                        "actor": "Notification API",
                        "tone": 1,
                        "title": "送信依頼を検証してキューへ投入",
                        "detail": "リクエスト内では外部 API を呼ばない",
                        "badge": "同期",
                    }
                ],
                "edge": "ジョブ JSON を投入",
            },
            {
                "label": "配信レイヤー",
                "tone": 2,
                "layout": "grid",
                "nodes": [
                    {
                        "actor": "Queue",
                        "tone": 3,
                        "title": "再試行キュー",
                        "detail": "指数バックオフで再送",
                    },
                    {
                        "actor": "Worker",
                        "tone": 2,
                        "title": "配信ワーカー",
                        "detail": "外部ゲートウェイへ送信",
                    },
                ],
            },
        ],
        "relations": [
            {
                "from": "Worker",
                "to": "Audit Log",
                "label": "成功・失敗の送信結果を記録",
                "style": "dashed",
                "tone": 4,
            }
        ],
        "caption": "障害時も受付 API の応答時間に影響しない構成",
    },
    "flow": {
        "kind": "flow",
        "title": "トークン更新の処理フロー",
        "subtitle": "期限切れ検知から再発行・再実行までの流れ",
        "width": 640,
        "steps": [
            {
                "actor": "Client",
                "tone": 1,
                "title": "API リクエストを送信",
                "edge": "401 Unauthorized（期限切れ）",
            },
            {
                "actor": "Auth Client",
                "tone": 4,
                "title": "リフレッシュ要求を1回だけ実行",
                "detail": "並列リクエストは同じ更新 Promise を待つ",
                "branches": [
                    {
                        "condition": "更新成功",
                        "title": "元のリクエストを再送",
                        "tone": 2,
                    },
                    {
                        "condition": "更新失敗",
                        "title": "再ログイン画面へ遷移",
                        "tone": 5,
                    },
                ],
            },
        ],
    },
    "cause": {
        "kind": "cause",
        "title": "夜間バッチ遅延の因果関係",
        "subtitle": "索引欠落による全件走査がロック待ちを連鎖させた",
        "width": 640,
        "factors": [
            {"label": "データ量 3.2 倍増", "detail": "過去6か月で履歴行が急増", "tone": 3},
            {"label": "複合索引の欠落", "detail": "対象カラムに索引なし", "tone": 5},
        ],
        "chain": [
            {
                "stage": "直接原因",
                "tone": 5,
                "title": "集計クエリが全件走査へフォールバック",
                "detail": "1回あたりの実行時間が 0.4 秒 → 18 秒へ悪化",
                "edge": "長時間ロックを保持",
            },
            {
                "stage": "波及",
                "tone": 3,
                "title": "後続の更新ジョブがロック待ちで滞留",
                "impact": "接続プール枯渇",
                "edge": "タイムアウト連鎖",
            },
            {
                "stage": "表面化した現象",
                "tone": 5,
                "title": "朝のレポート配信が 45 分遅延",
            },
        ],
        "countermeasure": {
            "target": "直接原因で遮断",
            "title": "複合索引 `(tenant_id, created_at)` を追加",
            "detail": "全件走査を解消し、実行時間を 0.3 秒へ短縮",
        },
    },
    "compare": {
        "kind": "compare",
        "title": "キャッシュ戦略の構造比較",
        "subtitle": "応答速度とデータ鮮度のトレードオフを比較する",
        "width": 640,
        "items": [
            {
                "label": "現行: リクエスト毎の都度集計",
                "badge": "現行",
                "tone": 3,
                "steps": ["API 受信", "DB で毎回集計クエリ実行", "結果を返却"],
                "points": [
                    {"kind": "pro", "text": "常に最新データを返せる"},
                    {"kind": "con", "text": "ピーク時に p99 が 2.4 秒まで悪化"},
                ],
            },
            {
                "label": "提案: 事前集計キャッシュ＋非同期更新",
                "badge": "推奨",
                "tone": 2,
                "steps": ["API 受信", "キャッシュから O(1) 取得", "更新イベントで非同期再計算"],
                "points": [
                    {"kind": "pro", "text": "p99 を 0.12 秒へ短縮"},
                    {"kind": "con", "text": "反映まで最大 30 秒の遅延が生じる"},
                ],
            },
        ],
        "verdict": {
            "title": "判断ポイント",
            "detail": "30 秒の反映遅延を許容できる画面では提案構成が有利。即時一致が必要な決済画面は現行を維持する。",
        },
    },
}

BASE_CSS = """\
  :root {
    --fig-w: __WIDTH__px;
    --ink: #1f2328;
    --muted: #4d5560;
    --line: #7a838e;
    --border: #c5ccd4;
    --surface: #ffffff;
    --canvas: #f6f8fa;
    --stage: #eef1f5;
    /* High-contrast tones (>= 4.5:1 text on bg). Color always pairs with text/icon. */
    --t1: #0550ae; --t1-border: #0969da; --t1-bg: #e8f3ff;
    --t2: #116329; --t2-border: #1a7f37; --t2-bg: #e6f7ec;
    --t3: #744c00; --t3-border: #9a6700; --t3-bg: #fff5cc;
    --t4: #6639ba; --t4-border: #8250df; --t4-bg: #f3ebff;
    --t5: #a40e26; --t5-border: #cf222e; --t5-bg: #ffebe9;
    font-family: "Noto Sans JP", "Hiragino Sans", "Hiragino Kaku Gothic ProN", system-ui, sans-serif;
    font-size: 18px;
    line-height: 1.5;
    color: var(--ink);
  }
  * { box-sizing: border-box; }
  html, body { margin: 0; padding: 0; }
  body {
    padding: 20px;
    background: var(--stage);
    font-size: 18px;
    line-height: 1.5;
    overflow-wrap: anywhere;
    word-break: auto-phrase;
  }
  p, ul, ol, h1, h2, h3 { margin: 0; }
  code {
    padding: 1px 6px;
    border-radius: 5px;
    background: rgba(31, 35, 40, 0.08);
    font-family: ui-monospace, "SFMono-Regular", Menlo, Consolas, monospace;
    font-size: 18px;
  }

  #diagram {
    width: var(--fig-w);
    padding: 24px 24px 28px;
    background: var(--surface);
    border: 1px solid var(--border);
    border-radius: 14px;
  }

  .diag-head {
    margin-bottom: 20px;
    padding-bottom: 14px;
    border-bottom: 2px solid var(--border);
  }
  .diag-title {
    font-size: 26px;
    font-weight: 800;
    line-height: 1.32;
    color: var(--ink);
  }
  .diag-subtitle {
    margin-top: 8px;
    font-size: 19px;
    line-height: 1.48;
    color: var(--muted);
  }
  .diag-caption {
    margin-top: 18px;
    padding-top: 12px;
    border-top: 1px solid var(--border);
    font-size: 18px;
    line-height: 1.45;
    color: var(--muted);
  }
"""

KIND_CSS = """\
  /* Chips & badges: >= 18px always */
  .chip {
    display: inline-block;
    padding: 2px 10px;
    border-radius: 6px;
    font-size: 18px;
    font-weight: 700;
    line-height: 1.4;
    background: var(--canvas);
    color: var(--ink);
    border: 1px solid var(--border);
  }
  .badge {
    display: inline-block;
    padding: 2px 10px;
    border-radius: 999px;
    font-size: 18px;
    font-weight: 700;
    line-height: 1.4;
    border: 1.5px solid var(--line);
    background: var(--canvas);
    color: var(--ink);
    white-space: nowrap;
  }
  .num {
    display: inline-grid;
    place-items: center;
    flex-shrink: 0;
    min-width: 30px;
    height: 30px;
    padding: 0 7px;
    border-radius: 999px;
    background: var(--ink);
    color: #ffffff;
    font-size: 18px;
    font-weight: 700;
    font-variant-numeric: tabular-nums;
  }

  /* Tone colors for chips/badges (card border tones are applied below after card base rules) */
  .chip.tone-1, .badge.tone-1 { background: var(--t1-bg); color: var(--t1); border-color: var(--t1-border); }
  .chip.tone-2, .badge.tone-2 { background: var(--t2-bg); color: var(--t2); border-color: var(--t2-border); }
  .chip.tone-3, .badge.tone-3 { background: var(--t3-bg); color: var(--t3); border-color: var(--t3-border); }
  .chip.tone-4, .badge.tone-4 { background: var(--t4-bg); color: var(--t4); border-color: var(--t4-border); }
  .chip.tone-5, .badge.tone-5 { background: var(--t5-bg); color: var(--t5); border-color: var(--t5-border); }

  /* Group container */
  .group {
    padding: 16px;
    border: 2px dashed var(--border);
    border-radius: 12px;
    background: var(--canvas);
  }
  .group.tone-1 { border-color: var(--t1-border); background: #f4f9ff; }
  .group.tone-2 { border-color: var(--t2-border); background: #f3fbf6; }
  .group.tone-3 { border-color: var(--t3-border); background: #fffdf0; }
  .group.tone-4 { border-color: var(--t4-border); background: #faf6ff; }
  .group.tone-5 { border-color: var(--t5-border); background: #fff6f5; }
  .group-label {
    margin-bottom: 12px;
    font-size: 20px;
    font-weight: 800;
    line-height: 1.35;
    color: var(--ink);
  }
  .group.tone-1 > .group-label { color: var(--t1); }
  .group.tone-2 > .group-label { color: var(--t2); }
  .group.tone-3 > .group-label { color: var(--t3); }
  .group.tone-4 > .group-label { color: var(--t4); }
  .group.tone-5 > .group-label { color: var(--t5); }

  .stack { display: flex; flex-direction: column; gap: 14px; }
  .grid-2 { display: grid; grid-template-columns: 1fr 1fr; gap: 14px; }

  /* Cards / Nodes */
  .node {
    padding: 14px 16px;
    border: 2px solid var(--border);
    border-radius: 10px;
    background: var(--surface);
  }
  .node.is-state {
    border-radius: 999px;
    text-align: center;
    padding: 14px 22px;
  }
  .node-head {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
    margin-bottom: 6px;
  }
  .node-head-left {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 8px;
  }
  .node.is-state .node-head { justify-content: center; }
  .node-title {
    font-size: 20px;
    font-weight: 700;
    line-height: 1.4;
    color: var(--ink);
  }
  .node-detail {
    margin-top: 6px;
    font-size: 18px;
    line-height: 1.48;
    color: var(--muted);
  }
  .node-note {
    margin-top: 10px;
    padding: 10px 12px;
    border-left: 4px solid var(--t3-border);
    border-radius: 6px;
    background: var(--t3-bg);
    font-size: 18px;
    line-height: 1.45;
    color: var(--ink);
  }
  .node-impact {
    margin-top: 10px;
    padding: 8px 12px;
    border-left: 4px solid var(--t5-border);
    border-radius: 6px;
    background: var(--t5-bg);
    font-size: 18px;
    font-weight: 700;
    line-height: 1.45;
    color: var(--t5);
  }

  /* Downward arrow connector */
  .arrow {
    position: relative;
    margin: 0 0 0 32px;
    padding: 8px 0 12px 24px;
    border-left: 3px solid var(--line);
    min-height: 34px;
    font-size: 18px;
    line-height: 1.45;
    color: var(--ink);
  }
  .arrow::after {
    content: "";
    position: absolute;
    left: -10.5px;
    bottom: -2px;
    border: 9px solid transparent;
    border-top: 12px solid var(--line);
    border-bottom: 0;
  }
  .arrow.is-back { border-left-style: dashed; }
  .arrow-label {
    display: inline-block;
    padding: 2px 10px;
    border-radius: 6px;
    background: var(--canvas);
    border: 1px solid var(--border);
    font-size: 18px;
    font-weight: 600;
    color: var(--ink);
  }

  /* Flow branches (max 2) */
  .branches {
    margin-top: 12px;
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 12px;
  }
  .branch-card {
    padding: 12px 14px;
    border: 2px solid var(--border);
    border-radius: 10px;
    background: var(--canvas);
  }
  .branch-card.tone-1 { border-color: var(--t1-border); background: var(--t1-bg); }
  .branch-card.tone-2 { border-color: var(--t2-border); background: var(--t2-bg); }
  .branch-card.tone-3 { border-color: var(--t3-border); background: var(--t3-bg); }
  .branch-card.tone-4 { border-color: var(--t4-border); background: var(--t4-bg); }
  .branch-card.tone-5 { border-color: var(--t5-border); background: var(--t5-bg); }
  .branch-cond {
    font-size: 18px;
    font-weight: 800;
    color: var(--ink);
    margin-bottom: 4px;
  }
  .branch-title {
    font-size: 19px;
    font-weight: 700;
    line-height: 1.38;
    color: var(--ink);
  }
  .branch-detail {
    margin-top: 4px;
    font-size: 18px;
    color: var(--muted);
  }

  /* Architecture relations */
  .relations {
    margin-top: 16px;
    padding: 14px 16px;
    border: 1.5px solid var(--border);
    border-radius: 10px;
    background: var(--canvas);
  }
  .relations-title {
    margin-bottom: 10px;
    font-size: 19px;
    font-weight: 800;
    color: var(--ink);
  }
  .rel-list {
    list-style: none;
    padding: 0;
    display: flex;
    flex-direction: column;
    gap: 10px;
  }
  .rel-item {
    padding: 10px 12px;
    border-left: 4px solid var(--line);
    border-radius: 6px;
    background: var(--surface);
    font-size: 18px;
  }
  .rel-item.is-dashed { border-left-style: dashed; }
  .rel-item.tone-1 { border-left-color: var(--t1-border); }
  .rel-item.tone-2 { border-left-color: var(--t2-border); }
  .rel-item.tone-3 { border-left-color: var(--t3-border); }
  .rel-item.tone-4 { border-left-color: var(--t4-border); }
  .rel-item.tone-5 { border-left-color: var(--t5-border); }
  .rel-route {
    font-weight: 700;
    color: var(--ink);
  }
  .rel-label {
    margin-top: 2px;
    color: var(--muted);
  }

  /* Cause factors & countermeasure */
  .factors-box {
    margin-bottom: 4px;
  }
  .section-eyebrow {
    margin-bottom: 8px;
    font-size: 19px;
    font-weight: 800;
    color: var(--muted);
  }
  .countermeasure {
    margin-top: 16px;
    padding: 14px 16px;
    border: 2px solid var(--t2-border);
    border-left-width: 6px;
    border-radius: 10px;
    background: var(--t2-bg);
  }
  .countermeasure-head {
    font-size: 18px;
    font-weight: 800;
    color: var(--t2);
    margin-bottom: 4px;
  }
  .countermeasure-title {
    font-size: 20px;
    font-weight: 700;
    color: var(--ink);
  }
  .countermeasure-detail {
    margin-top: 6px;
    font-size: 18px;
    color: var(--ink);
  }

  /* Compare items */
  .compare-card {
    padding: 16px;
    border: 2px solid var(--border);
    border-top-width: 5px;
    border-radius: 12px;
    background: var(--surface);
  }
  .compare-head {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
    margin-bottom: 10px;
  }
  .compare-label {
    font-size: 20px;
    font-weight: 800;
    color: var(--ink);
  }
  .compare-summary {
    margin-bottom: 10px;
    font-size: 18px;
    color: var(--muted);
  }
  .mini-steps {
    list-style: none;
    padding: 0;
    margin-bottom: 12px;
    display: flex;
    flex-direction: column;
    gap: 6px;
  }
  .mini-step {
    padding: 8px 12px;
    border: 1.5px solid var(--border);
    border-radius: 8px;
    background: var(--canvas);
    font-size: 18px;
    font-weight: 600;
    color: var(--ink);
  }
  .mini-step-arrow {
    padding-left: 16px;
    font-size: 18px;
    font-weight: 700;
    color: var(--line);
    line-height: 1.1;
  }
  .point-list {
    list-style: none;
    padding: 0;
    display: flex;
    flex-direction: column;
    gap: 8px;
  }
  .point-item {
    display: flex;
    align-items: flex-start;
    gap: 8px;
    padding: 8px 10px;
    border-radius: 8px;
    font-size: 18px;
    line-height: 1.45;
  }
  .point-item.pro { background: var(--t2-bg); color: var(--ink); }
  .point-item.con { background: var(--t5-bg); color: var(--ink); }
  .point-item.neutral { background: var(--canvas); color: var(--ink); }
  .point-icon {
    flex-shrink: 0;
    font-weight: 800;
    font-size: 18px;
  }
  .point-item.pro .point-icon { color: var(--t2); }
  .point-item.con .point-icon { color: var(--t5); }
  .point-item.neutral .point-icon { color: var(--muted); }

  .verdict-box {
    margin-top: 16px;
    padding: 14px 16px;
    border: 2px solid var(--t1-border);
    border-left-width: 6px;
    border-radius: 10px;
    background: var(--t1-bg);
  }
  .verdict-title {
    font-size: 19px;
    font-weight: 800;
    color: var(--t1);
    margin-bottom: 4px;
  }
  .verdict-detail {
    font-size: 18px;
    color: var(--ink);
  }

  /* Card border tone overrides (must follow base .node and .compare-card rules) */
  .node.tone-1, .compare-card.tone-1 { border-color: var(--t1-border); }
  .node.tone-2, .compare-card.tone-2 { border-color: var(--t2-border); }
  .node.tone-3, .compare-card.tone-3 { border-color: var(--t3-border); }
  .node.tone-4, .compare-card.tone-4 { border-color: var(--t4-border); }
  .node.tone-5, .compare-card.tone-5 { border-color: var(--t5-border); }
"""


FREEFORM_CSS = """\
  /* Shapes and labels for free-form SVG. `t1`..`t5` set the tone of any of them. */
  #diagram svg { display: block; overflow: visible; }
  #diagram.svg-only { padding: 0; border: 0; border-radius: 0; }
  #diagram.svg-only > svg[viewBox] { width: 100%; height: auto; }
  .diag-head, #diagram > h1 { margin-bottom: 20px; }
  #diagram > h1 { font-size: 26px; font-weight: 800; line-height: 1.32; }
  .t1 { --c: var(--t1); --b: var(--t1-border); --f: var(--t1-bg); }
  .t2 { --c: var(--t2); --b: var(--t2-border); --f: var(--t2-bg); }
  .t3 { --c: var(--t3); --b: var(--t3-border); --f: var(--t3-bg); }
  .t4 { --c: var(--t4); --b: var(--t4-border); --f: var(--t4-bg); }
  .t5 { --c: var(--t5); --b: var(--t5-border); --f: var(--t5-bg); }
  .box { fill: var(--f, var(--canvas)); stroke: var(--b, var(--line)); stroke-width: 2; }
  .zone { fill: none; stroke: var(--b, var(--line)); stroke-width: 2; stroke-dasharray: 8 6; }
  .edge { fill: none; stroke: var(--b, var(--muted)); stroke-width: 2.5; marker-end: url(#arrow); }
  .link { fill: none; stroke: var(--b, var(--muted)); stroke-width: 2.5; }
  .line { fill: none; stroke: var(--b, var(--border)); stroke-width: 2; }
  .dash { stroke-dasharray: 7 6; }
  .txt { fill: var(--c, var(--ink)); font-size: 18px; }
  .strong { font-weight: 700; }
  .mid { text-anchor: middle; }
  .end { text-anchor: end; }
  /* A label that sits on a line keeps a white outline so the line does not cut through it. */
  .halo { paint-order: stroke; stroke: var(--surface); stroke-width: 8px; stroke-linejoin: round; }
"""

# A drawing is static and self-contained: no scripts run and nothing is fetched.
FREEFORM_META = (
    '<meta charset="utf-8"><meta http-equiv="Content-Security-Policy" '
    "content=\"default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:\">"
)

# The arrowhead takes the color of the line it ends.
ARROW_DEFS = (
    '<svg width="0" height="0" style="position:absolute" aria-hidden="true"><defs>'
    '<marker id="arrow" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="14" markerHeight="14" '
    'markerUnits="userSpaceOnUse" orient="auto-start-reverse">'
    '<path d="M0 0 10 5 0 10z" fill="context-stroke"/></marker></defs></svg>'
)


class ValidationError(ValueError):
    """Raised when the input violates the diagram contract."""


class ReadabilityError(ValidationError):
    """Raised when the rendered diagram fails the in-browser readability checks."""


class RenderError(RuntimeError):
    """Raised when browser PNG rendering fails."""


def format_inline(text: str) -> str:
    escaped = html.escape(text, quote=True)
    return INLINE_CODE_RE.sub(r"<code>\1</code>", escaped)


def require_str(value: Any, path: str) -> str:
    if not isinstance(value, str) or not value.strip():
        raise ValidationError(f"{path}: non-empty string is required")
    return value.strip()


def optional_str(value: Any, path: str) -> str | None:
    if value is None:
        return None
    if not isinstance(value, str):
        raise ValidationError(f"{path}: expected string")
    stripped = value.strip()
    return stripped or None


def optional_tone(value: Any, path: str) -> int | None:
    if value is None:
        return None
    if isinstance(value, bool) or not isinstance(value, int) or value not in VALID_TONES:
        raise ValidationError(f"{path}: integer 1..5 is required")
    return value


def optional_bool(value: Any, path: str, default: bool = False) -> bool:
    if value is None:
        return default
    if not isinstance(value, bool):
        raise ValidationError(f"{path}: boolean is required")
    return value


def check_keys(obj: dict[str, Any], allowed: frozenset[str], path: str) -> None:
    unknown = sorted(set(obj.keys()) - allowed)
    if unknown:
        raise ValidationError(
            f"{path}: unknown key(s): {', '.join(unknown)} (allowed: {', '.join(sorted(allowed))})"
        )


def tone_class(tone: int | None) -> str:
    return f" tone-{tone}" if tone is not None else ""


def render_arrow(label: str | None = None, *, dashed: bool = False) -> str:
    cls = "arrow is-back" if dashed else "arrow"
    if label:
        return f'<div class="{cls}"><span class="arrow-label">{format_inline(label)}</span></div>'
    return f'<div class="{cls}"></div>'


def render_architecture(data: dict[str, Any]) -> str:
    check_keys(data, ALLOWED_ARCH_TOP, "root")
    groups_raw = data.get("groups")
    if not isinstance(groups_raw, list) or not groups_raw:
        raise ValidationError("groups: non-empty list is required for architecture")

    parts: list[str] = []
    for g_idx, grp in enumerate(groups_raw):
        g_path = f"groups[{g_idx}]"
        if not isinstance(grp, dict):
            raise ValidationError(f"{g_path}: expected object")
        check_keys(grp, ALLOWED_ARCH_GROUP, g_path)
        g_label = optional_str(grp.get("label"), f"{g_path}.label")
        g_tone = optional_tone(grp.get("tone"), f"{g_path}.tone")
        layout = optional_str(grp.get("layout"), f"{g_path}.layout") or "stack"
        if layout not in VALID_ARCH_LAYOUTS:
            raise ValidationError(
                f"{g_path}.layout: must be one of {', '.join(VALID_ARCH_LAYOUTS)}"
            )
        nodes_raw = grp.get("nodes")
        if not isinstance(nodes_raw, list) or not nodes_raw:
            raise ValidationError(f"{g_path}.nodes: non-empty list is required")

        node_htmls: list[str] = []
        for n_idx, node in enumerate(nodes_raw):
            n_path = f"{g_path}.nodes[{n_idx}]"
            if not isinstance(node, dict):
                raise ValidationError(f"{n_path}: expected object")
            check_keys(node, ALLOWED_ARCH_NODE, n_path)
            n_id = optional_str(node.get("id"), f"{n_path}.id")
            actor = optional_str(node.get("actor"), f"{n_path}.actor")
            title = require_str(node.get("title"), f"{n_path}.title")
            detail = optional_str(node.get("detail"), f"{n_path}.detail")
            badge = optional_str(node.get("badge"), f"{n_path}.badge")
            n_tone = optional_tone(node.get("tone"), f"{n_path}.tone")

            head_left: list[str] = []
            if n_id:
                head_left.append(f'<span class="num">{html.escape(n_id, quote=True)}</span>')
            if actor:
                head_left.append(f'<span class="chip{tone_class(n_tone)}">{format_inline(actor)}</span>')
            head_html = ""
            if head_left or badge:
                left_block = f'<div class="node-head-left">{"".join(head_left)}</div>' if head_left else "<div></div>"
                right_block = (
                    f'<span class="badge{tone_class(n_tone)}">{format_inline(badge)}</span>'
                    if badge
                    else ""
                )
                head_html = f'<div class="node-head">{left_block}{right_block}</div>'

            detail_html = f'<p class="node-detail">{format_inline(detail)}</p>' if detail else ""
            node_htmls.append(
                f'<div class="node{tone_class(n_tone)}">'
                f'{head_html}'
                f'<div class="node-title">{format_inline(title)}</div>'
                f'{detail_html}'
                f'</div>'
            )

        container_cls = "grid-2" if layout == "grid" else "stack"
        label_html = f'<div class="group-label">{format_inline(g_label)}</div>' if g_label else ""
        parts.append(
            f'<div class="group{tone_class(g_tone)}">'
            f'{label_html}'
            f'<div class="{container_cls}">{"".join(node_htmls)}</div>'
            f'</div>'
        )
        edge = optional_str(grp.get("edge"), f"{g_path}.edge")
        if g_idx < len(groups_raw) - 1:
            if edge:
                parts.append(render_arrow(edge))
            else:
                parts.append('<div style="height:14px"></div>')
        elif edge is not None:
            raise ValidationError(f"{g_path}.edge: cannot set edge on the last group")

    relations_raw = data.get("relations")
    if relations_raw is not None:
        if not isinstance(relations_raw, list):
            raise ValidationError("relations: expected list")
        if relations_raw:
            rel_items: list[str] = []
            for r_idx, rel in enumerate(relations_raw):
                r_path = f"relations[{r_idx}]"
                if not isinstance(rel, dict):
                    raise ValidationError(f"{r_path}: expected object")
                check_keys(rel, ALLOWED_ARCH_REL, r_path)
                src = require_str(rel.get("from"), f"{r_path}.from")
                dst = require_str(rel.get("to"), f"{r_path}.to")
                label = require_str(rel.get("label"), f"{r_path}.label")
                style = optional_str(rel.get("style"), f"{r_path}.style") or "solid"
                if style not in VALID_RELATION_STYLES:
                    raise ValidationError(
                        f"{r_path}.style: must be one of {', '.join(VALID_RELATION_STYLES)}"
                    )
                r_tone = optional_tone(rel.get("tone"), f"{r_path}.tone")
                dashed_cls = " is-dashed" if style == "dashed" else ""
                arrow_sym = "⇢" if style == "dashed" else "→"
                rel_items.append(
                    f'<li class="rel-item{dashed_cls}{tone_class(r_tone)}">'
                    f'<div class="rel-route">{format_inline(src)} {arrow_sym} {format_inline(dst)}</div>'
                    f'<div class="rel-label">{format_inline(label)}</div>'
                    f'</li>'
                )
            parts.append(
                '<div class="relations">'
                '<div class="relations-title">主な関係・データ経路</div>'
                f'<ul class="rel-list">{"".join(rel_items)}</ul>'
                '</div>'
            )
    return "".join(parts)


def render_flow(data: dict[str, Any]) -> str:
    check_keys(data, ALLOWED_FLOW_TOP, "root")
    groups_raw = data.get("groups")
    steps_raw = data.get("steps")
    if groups_raw is not None and steps_raw is not None:
        raise ValidationError("flow: specify either 'groups' or 'steps', not both")
    if groups_raw is None:
        if not isinstance(steps_raw, list) or not steps_raw:
            raise ValidationError("steps: non-empty list is required for flow")
        groups_raw = [{"label": None, "steps": steps_raw}]
    elif not isinstance(groups_raw, list) or not groups_raw:
        raise ValidationError("groups: non-empty list is required for flow")

    parts: list[str] = []
    counter = 1
    for g_idx, grp in enumerate(groups_raw):
        g_path = f"groups[{g_idx}]"
        if not isinstance(grp, dict):
            raise ValidationError(f"{g_path}: expected object")
        check_keys(grp, ALLOWED_FLOW_GROUP, g_path)
        g_label = optional_str(grp.get("label"), f"{g_path}.label")
        g_tone = optional_tone(grp.get("tone"), f"{g_path}.tone")
        g_steps = grp.get("steps")
        if not isinstance(g_steps, list) or not g_steps:
            raise ValidationError(f"{g_path}.steps: non-empty list is required")

        step_htmls: list[str] = []
        last_step_edge: tuple[str | None, bool] = (None, False)
        for s_idx, step in enumerate(g_steps):
            s_path = f"{g_path}.steps[{s_idx}]"
            if not isinstance(step, dict):
                raise ValidationError(f"{s_path}: expected object")
            check_keys(step, ALLOWED_FLOW_STEP, s_path)
            s_id = optional_str(step.get("id"), f"{s_path}.id") or str(counter)
            counter += 1
            actor = optional_str(step.get("actor"), f"{s_path}.actor")
            s_tone = optional_tone(step.get("tone"), f"{s_path}.tone")
            title = require_str(step.get("title"), f"{s_path}.title")
            detail = optional_str(step.get("detail"), f"{s_path}.detail")
            note = optional_str(step.get("note"), f"{s_path}.note")
            edge = optional_str(step.get("edge"), f"{s_path}.edge")
            dashed = optional_bool(step.get("dashed"), f"{s_path}.dashed", False)
            is_state = optional_bool(step.get("state"), f"{s_path}.state", False)

            head_bits = [f'<span class="num">{html.escape(s_id, quote=True)}</span>']
            if actor:
                head_bits.append(f'<span class="chip{tone_class(s_tone)}">{format_inline(actor)}</span>')
            head_html = f'<div class="node-head"><div class="node-head-left">{"".join(head_bits)}</div></div>'
            detail_html = f'<p class="node-detail">{format_inline(detail)}</p>' if detail else ""
            note_html = f'<div class="node-note">{format_inline(note)}</div>' if note else ""

            branches_html = ""
            branches_raw = step.get("branches")
            if branches_raw is not None:
                if not isinstance(branches_raw, list) or not 1 <= len(branches_raw) <= 2:
                    raise ValidationError(
                        f"{s_path}.branches: must be a list of 1 to 2 branches for phone readability"
                    )
                b_cards: list[str] = []
                for b_idx, br in enumerate(branches_raw):
                    b_path = f"{s_path}.branches[{b_idx}]"
                    if not isinstance(br, dict):
                        raise ValidationError(f"{b_path}: expected object")
                    check_keys(br, ALLOWED_FLOW_BRANCH, b_path)
                    cond = require_str(br.get("condition"), f"{b_path}.condition")
                    b_title = require_str(br.get("title"), f"{b_path}.title")
                    b_detail = optional_str(br.get("detail"), f"{b_path}.detail")
                    b_tone = optional_tone(br.get("tone"), f"{b_path}.tone")
                    b_detail_html = (
                        f'<div class="branch-detail">{format_inline(b_detail)}</div>'
                        if b_detail
                        else ""
                    )
                    b_cards.append(
                        f'<div class="branch-card{tone_class(b_tone)}">'
                        f'<div class="branch-cond">{format_inline(cond)}</div>'
                        f'<div class="branch-title">{format_inline(b_title)}</div>'
                        f'{b_detail_html}'
                        f'</div>'
                    )
                branches_html = f'<div class="branches">{"".join(b_cards)}</div>'

            state_cls = " is-state" if is_state else ""
            step_htmls.append(
                f'<div class="node{state_cls}{tone_class(s_tone)}">'
                f'{head_html}'
                f'<div class="node-title">{format_inline(title)}</div>'
                f'{detail_html}{note_html}{branches_html}'
                f'</div>'
            )
            if s_idx < len(g_steps) - 1:
                step_htmls.append(render_arrow(edge, dashed=dashed))
            else:
                if g_idx == len(groups_raw) - 1 and (edge is not None or dashed):
                    raise ValidationError(
                        f"{s_path}: cannot set 'edge' or 'dashed' on the final step"
                    )
                last_step_edge = (edge, dashed)

        if g_label:
            parts.append(
                f'<div class="group{tone_class(g_tone)}">'
                f'<div class="group-label">{format_inline(g_label)}</div>'
                f'{"".join(step_htmls)}'
                f'</div>'
            )
        else:
            parts.append("".join(step_htmls))

        g_edge = optional_str(grp.get("edge"), f"{g_path}.edge")
        if g_idx < len(groups_raw) - 1:
            edge_label = g_edge if g_edge is not None else last_step_edge[0]
            parts.append(
                render_arrow(edge_label, dashed=last_step_edge[1] if g_edge is None else False)
            )
        elif g_edge is not None:
            raise ValidationError(f"{g_path}.edge: cannot set edge on the last group")

    return "".join(parts)


def render_cause(data: dict[str, Any]) -> str:
    check_keys(data, ALLOWED_CAUSE_TOP, "root")
    chain_raw = data.get("chain")
    if not isinstance(chain_raw, list) or not chain_raw:
        raise ValidationError("chain: non-empty list is required for cause")

    parts: list[str] = []
    factors_raw = data.get("factors")
    factors_edge = optional_str(data.get("factorsEdge"), "factorsEdge")
    if factors_raw is not None:
        if not isinstance(factors_raw, list):
            raise ValidationError("factors: expected list")
        if factors_raw:
            f_cards: list[str] = []
            for f_idx, fac in enumerate(factors_raw):
                f_path = f"factors[{f_idx}]"
                if not isinstance(fac, dict):
                    raise ValidationError(f"{f_path}: expected object")
                check_keys(fac, ALLOWED_CAUSE_FACTOR, f_path)
                f_label = require_str(fac.get("label"), f"{f_path}.label")
                f_detail = optional_str(fac.get("detail"), f"{f_path}.detail")
                f_tone = optional_tone(fac.get("tone"), f"{f_path}.tone")
                f_detail_html = (
                    f'<p class="node-detail">{format_inline(f_detail)}</p>' if f_detail else ""
                )
                f_cards.append(
                    f'<div class="node{tone_class(f_tone)}">'
                    f'<div class="node-title">{format_inline(f_label)}</div>'
                    f'{f_detail_html}'
                    f'</div>'
                )
            grid_cls = "grid-2" if len(f_cards) >= 2 else "stack"
            parts.append(
                '<div class="factors-box">'
                '<div class="section-eyebrow">背景・誘因</div>'
                f'<div class="{grid_cls}">{"".join(f_cards)}</div>'
                '</div>'
            )
            parts.append(render_arrow(factors_edge))
    elif factors_edge is not None:
        raise ValidationError("factorsEdge: requires non-empty 'factors'")

    for c_idx, item in enumerate(chain_raw):
        c_path = f"chain[{c_idx}]"
        if not isinstance(item, dict):
            raise ValidationError(f"{c_path}: expected object")
        check_keys(item, ALLOWED_CAUSE_STAGE, c_path)
        stage = optional_str(item.get("stage"), f"{c_path}.stage")
        tag = optional_str(item.get("tag"), f"{c_path}.tag")
        tone = optional_tone(item.get("tone"), f"{c_path}.tone")
        title = require_str(item.get("title"), f"{c_path}.title")
        detail = optional_str(item.get("detail"), f"{c_path}.detail")
        impact = optional_str(item.get("impact"), f"{c_path}.impact")
        edge = optional_str(item.get("edge"), f"{c_path}.edge")

        head_left = [f'<span class="num">{c_idx + 1}</span>']
        if stage:
            head_left.append(f'<span class="chip{tone_class(tone)}">{format_inline(stage)}</span>')
        right_block = (
            f'<span class="badge{tone_class(tone)}">{format_inline(tag)}</span>' if tag else ""
        )
        head_html = (
            f'<div class="node-head">'
            f'<div class="node-head-left">{"".join(head_left)}</div>'
            f'{right_block}'
            f'</div>'
        )
        detail_html = f'<p class="node-detail">{format_inline(detail)}</p>' if detail else ""
        impact_html = (
            f'<div class="node-impact">影響: {format_inline(impact)}</div>' if impact else ""
        )
        parts.append(
            f'<div class="node{tone_class(tone)}">'
            f'{head_html}'
            f'<div class="node-title">{format_inline(title)}</div>'
            f'{detail_html}{impact_html}'
            f'</div>'
        )
        if c_idx < len(chain_raw) - 1:
            parts.append(render_arrow(edge))
        elif edge is not None:
            raise ValidationError(f"{c_path}.edge: cannot set edge on the last chain item")

    fix_raw = data.get("countermeasure")
    if fix_raw is not None:
        if not isinstance(fix_raw, dict):
            raise ValidationError("countermeasure: expected object")
        check_keys(fix_raw, ALLOWED_CAUSE_FIX, "countermeasure")
        target = optional_str(fix_raw.get("target"), "countermeasure.target") or "対策"
        f_title = require_str(fix_raw.get("title"), "countermeasure.title")
        f_detail = optional_str(fix_raw.get("detail"), "countermeasure.detail")
        f_detail_html = (
            f'<div class="countermeasure-detail">{format_inline(f_detail)}</div>'
            if f_detail
            else ""
        )
        parts.append(
            '<div class="countermeasure">'
            f'<div class="countermeasure-head">✓ {format_inline(target)}</div>'
            f'<div class="countermeasure-title">{format_inline(f_title)}</div>'
            f'{f_detail_html}'
            '</div>'
        )

    return "".join(parts)


def render_compare(data: dict[str, Any]) -> str:
    check_keys(data, ALLOWED_COMPARE_TOP, "root")
    items_raw = data.get("items")
    if not isinstance(items_raw, list) or not 2 <= len(items_raw) <= 4:
        raise ValidationError("items: list of 2 to 4 items is required for compare")

    cards: list[str] = []
    for i_idx, item in enumerate(items_raw):
        i_path = f"items[{i_idx}]"
        if not isinstance(item, dict):
            raise ValidationError(f"{i_path}: expected object")
        check_keys(item, ALLOWED_COMPARE_ITEM, i_path)
        label = require_str(item.get("label"), f"{i_path}.label")
        badge = optional_str(item.get("badge"), f"{i_path}.badge")
        tone = optional_tone(item.get("tone"), f"{i_path}.tone")
        summary = optional_str(item.get("summary"), f"{i_path}.summary")
        steps_raw = item.get("steps")
        points_raw = item.get("points")
        if steps_raw is None and points_raw is None and summary is None:
            raise ValidationError(
                f"{i_path}: at least one of 'summary', 'steps', or 'points' is required"
            )

        badge_html = (
            f'<span class="badge{tone_class(tone)}">{format_inline(badge)}</span>' if badge else ""
        )
        summary_html = (
            f'<p class="compare-summary">{format_inline(summary)}</p>' if summary else ""
        )

        steps_html = ""
        if steps_raw is not None:
            if not isinstance(steps_raw, list) or not steps_raw:
                raise ValidationError(f"{i_path}.steps: non-empty list of strings is required")
            step_lis: list[str] = []
            for s_idx, step_text in enumerate(steps_raw):
                s_val = require_str(step_text, f"{i_path}.steps[{s_idx}]")
                step_lis.append(f'<li class="mini-step">{format_inline(s_val)}</li>')
                if s_idx < len(steps_raw) - 1:
                    step_lis.append('<li class="mini-step-arrow" aria-hidden="true">↓</li>')
            steps_html = f'<ol class="mini-steps">{"".join(step_lis)}</ol>'

        points_html = ""
        if points_raw is not None:
            if not isinstance(points_raw, list) or not points_raw:
                raise ValidationError(f"{i_path}.points: non-empty list is required")
            pt_lis: list[str] = []
            for p_idx, pt in enumerate(points_raw):
                p_path = f"{i_path}.points[{p_idx}]"
                if not isinstance(pt, dict):
                    raise ValidationError(f"{p_path}: expected object")
                check_keys(pt, ALLOWED_COMPARE_POINT, p_path)
                p_kind = optional_str(pt.get("kind"), f"{p_path}.kind") or "neutral"
                if p_kind not in VALID_POINT_KINDS:
                    raise ValidationError(
                        f"{p_path}.kind: must be one of {', '.join(VALID_POINT_KINDS)}"
                    )
                p_text = require_str(pt.get("text"), f"{p_path}.text")
                cls, icon = POINT_META[p_kind]
                pt_lis.append(
                    f'<li class="point-item {cls}">'
                    f'<span class="point-icon">{icon}</span>'
                    f'<span>{format_inline(p_text)}</span>'
                    f'</li>'
                )
            points_html = f'<ul class="point-list">{"".join(pt_lis)}</ul>'

        cards.append(
            f'<div class="compare-card{tone_class(tone)}">'
            f'<div class="compare-head">'
            f'<div class="compare-label">{format_inline(label)}</div>'
            f'{badge_html}'
            f'</div>'
            f'{summary_html}{steps_html}{points_html}'
            f'</div>'
        )

    out = f'<div class="stack">{"".join(cards)}</div>'

    verdict_raw = data.get("verdict")
    if verdict_raw is not None:
        if not isinstance(verdict_raw, dict):
            raise ValidationError("verdict: expected object")
        check_keys(verdict_raw, ALLOWED_COMPARE_VERDICT, "verdict")
        v_title = optional_str(verdict_raw.get("title"), "verdict.title") or "比較の要点"
        v_detail = require_str(verdict_raw.get("detail"), "verdict.detail")
        out += (
            '<div class="verdict-box">'
            f'<div class="verdict-title">{format_inline(v_title)}</div>'
            f'<div class="verdict-detail">{format_inline(v_detail)}</div>'
            '</div>'
        )
    return out


def render_diagram_html(data: Any) -> tuple[str, int]:
    """Validate diagram JSON and return (html_string, frame_width_px)."""
    if not isinstance(data, dict):
        raise ValidationError("root: JSON object is required")

    kind = require_str(data.get("kind"), "kind")
    if kind not in VALID_KINDS:
        raise ValidationError(f"kind: must be one of {', '.join(VALID_KINDS)} (got {kind!r})")

    title = require_str(data.get("title"), "title")
    subtitle = optional_str(data.get("subtitle"), "subtitle")
    caption = optional_str(data.get("caption"), "caption")

    width = data.get("width", DEFAULT_WIDTH)
    if isinstance(width, bool) or not isinstance(width, int) or not MIN_WIDTH <= width <= MAX_WIDTH:
        raise ValidationError(f"width: integer between {MIN_WIDTH} and {MAX_WIDTH} is required")

    if kind == "architecture":
        body = render_architecture(data)
    elif kind == "flow":
        body = render_flow(data)
    elif kind == "cause":
        body = render_cause(data)
    else:
        body = render_compare(data)

    subtitle_html = f'<p class="diag-subtitle">{format_inline(subtitle)}</p>' if subtitle else ""
    caption_html = f'<p class="diag-caption">{format_inline(caption)}</p>' if caption else ""
    css = (BASE_CSS + "\n" + KIND_CSS).replace("__WIDTH__", str(width))

    doc = (
        "<!doctype html>\n"
        '<html lang="ja">\n'
        "<head>\n"
        '<meta charset="utf-8">\n'
        f"<title>{html.escape(title, quote=True)}</title>\n"
        f"<style>\n{css}</style>\n"
        "</head>\n"
        "<body>\n"
        '<section id="diagram">\n'
        '  <header class="diag-head">\n'
        f'    <h1 class="diag-title">{format_inline(title)}</h1>\n'
        f'    {subtitle_html}\n'
        "  </header>\n"
        f"  {body}\n"
        f"  {caption_html}\n"
        "</section>\n"
        "</body>\n"
        "</html>\n"
    )
    try:
        doc.encode("utf-8")
    except UnicodeEncodeError as exc:
        raise ValidationError(f"output contains invalid Unicode character: {exc}") from exc
    return doc, width


SVG_PROLOG_RE = re.compile(r"\A(?:\s+|<\?xml.*?\?>|<!--.*?-->|<!doctype\s+svg[^>]*>)+", re.IGNORECASE | re.DOTALL)
SVG_TRAILER_RE = re.compile(r"(?:\s|<!--(?:(?!-->).)*-->)+\Z", re.DOTALL)
FULL_DOCUMENT_RE = re.compile(r"\A(?:\s+|<!--.*?-->)*<(?:!doctype\s+html|html|head|body)\b", re.IGNORECASE | re.DOTALL)
DOCTYPE_RE = re.compile(r"\A(?:\s+|<!--.*?-->)*<!doctype[^>]*>", re.IGNORECASE | re.DOTALL)
DIAGRAM_ID_RE = re.compile(r"""<[a-z][^>]*\sid\s*=\s*(?:"diagram"|'diagram'|diagram[\s>])""", re.IGNORECASE)


def prepare_freeform_html(source: str, width: int) -> str:
    """Return a full HTML document for a free-form drawing.

    A full document keeps its own style. An SVG file fills the frame edge to edge; an HTML
    fragment sits in the padded frame. Both get the shared style.
    """
    source = source.removeprefix("\ufeff")
    if not source.strip():
        raise ValidationError("HTML/SVG input is empty")
    try:
        source.encode("utf-8")
    except UnicodeEncodeError as exc:
        raise ValidationError(f"input contains invalid Unicode character: {exc}") from exc
    if FULL_DOCUMENT_RE.match(source):
        # The parser moves these tags into the document's own <head>.
        doctype = DOCTYPE_RE.match(source)
        start = doctype.end() if doctype else 0
        return f"{source[:start]}{FREEFORM_META}{source[start:]}"

    css = (BASE_CSS + "\n" + FREEFORM_CSS).replace("__WIDTH__", str(width))
    svg = SVG_TRAILER_RE.sub("", SVG_PROLOG_RE.sub("", source))
    if re.match(r"<svg\b", svg, re.IGNORECASE) and svg.lower().endswith("</svg>"):
        body = f'<section id="diagram" class="svg-only">\n{svg}\n</section>'
    elif DIAGRAM_ID_RE.search(source):
        body = source
    else:
        body = f'<section id="diagram">\n{source}\n</section>'
    return (
        "<!doctype html>\n"
        '<html lang="ja">\n'
        f"<head>\n{FREEFORM_META}\n<style>\n{css}</style>\n</head>\n"
        f"<body>\n{ARROW_DEFS}\n{body}\n</body>\n"
        "</html>\n"
    )


def reject_symlinks(target: Path) -> None:
    """Refuse to write through a symlinked file or symlinked ancestor directory."""
    if target.is_symlink():
        raise ValidationError(f"refusing to write through symlink: {target}")
    # Check relative path components from cwd when relative, or every non-system ancestor.
    system_links = {Path("/var"), Path("/tmp"), Path("/etc")}
    probe = Path(target.parts[0]) if target.is_absolute() else Path(".")
    for part in (target.parts[1:-1] if target.is_absolute() else target.parts[:-1]):
        probe = probe / part
        if probe in system_links:
            continue
        if probe.is_symlink():
            raise ValidationError(f"refusing to write through symlinked directory: {probe}")


def write_bytes_safely(target: Path, data: bytes) -> None:
    reject_symlinks(target)
    target.parent.mkdir(parents=True, exist_ok=True)
    reject_symlinks(target)
    fd, tmp_name = tempfile.mkstemp(prefix=".diagram-", suffix=".tmp", dir=str(target.parent))
    tmp_path = Path(tmp_name)
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(data)
        os.replace(tmp_path, target)
    except BaseException:
        tmp_path.unlink(missing_ok=True)
        raise


def validate_png_bytes(data: bytes, expected_css_width: int) -> tuple[int, int]:
    """Verify PNG signature and IHDR dimensions for a 2x capture."""
    if len(data) < 24 or not data.startswith(PNG_SIGNATURE) or data[12:16] != b"IHDR":
        raise RenderError("captured file is not a valid PNG image")
    px_w, px_h = struct.unpack(">II", data[16:24])
    expected_px_w = expected_css_width * 2
    if abs(px_w - expected_px_w) > 4 or px_h < 100:
        raise RenderError(
            f"captured PNG dimensions ({px_w}x{px_h}) do not match expected 2x width ({expected_px_w}px)"
        )
    return px_w, px_h


def _run_cmd(
    cmd: list[str], *, desc: str, timeout: int = CMD_TIMEOUT_SEC
) -> subprocess.CompletedProcess[str]:
    try:
        proc = subprocess.run(cmd, text=True, capture_output=True, check=False, timeout=timeout)
    except subprocess.TimeoutExpired as exc:
        raise RenderError(f"{desc} timed out after {timeout}s") from exc
    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout or "").strip()
        raise RenderError(f"{desc} failed (exit {proc.returncode}): {detail}")
    return proc


def _close_cmd(cmd: list[str]) -> None:
    try:
        subprocess.run(cmd, text=True, capture_output=True, check=False, timeout=CLOSE_TIMEOUT_SEC)
    except subprocess.TimeoutExpired:
        pass


READABILITY_JS = """(async () => {
  const FRAME = __WIDTH__, MIN = __MIN_FONT__;
  const fail = (error) => JSON.stringify({ ok: false, error });
  let root = document.getElementById('diagram');
  if (!root) {
    const shown = [...document.body.children].filter((el) => el.getClientRects().length > 0);
    if (shown.length !== 1)
      return fail(`add id="diagram" to the element to capture (body shows ${shown.length} elements)`);
    root = shown[0];
  }
  for (const el of document.querySelectorAll('[data-diagram-root]')) el.removeAttribute('data-diagram-root');
  root.setAttribute('data-diagram-root', '');
  const frame = root.getBoundingClientRect();
  const round = (n) => Math.round(n * 100) / 100;

  // On-screen size of 1px of text: SVG viewBox scaling and CSS transforms can shrink a font whose
  // computed size still reads 18px.
  const textScale = (el) => {
    let scale = 1;
    for (let node = el; node; node = node.parentElement) {
      if (node instanceof SVGGraphicsElement) {
        // Covers everything above it, HTML ancestors included.
        const m = node.getScreenCTM();
        return m ? scale * Math.min(Math.hypot(m.a, m.b), Math.hypot(m.c, m.d)) : scale;
      }
      const style = getComputedStyle(node);
      if (style.transform !== 'none') {
        const m = new DOMMatrix(style.transform);
        scale *= Math.min(Math.hypot(m.a, m.b), Math.hypot(m.c, m.d));
      }
      if (style.scale && style.scale !== 'none')
        scale *= Math.min(...style.scale.split(' ').slice(0, 2)
          .map((n) => Math.abs(parseFloat(n)) / (n.endsWith('%') ? 100 : 1)));
      scale *= parseFloat(style.zoom) || 1;
    }
    return scale;
  };

  // Boxes that cut off whatever leaves them: the frame, and any element that hides its overflow.
  const clipBoxes = (el) => {
    const boxes = [frame];
    for (let node = el; node && node !== root; node = node.parentElement)
      if (getComputedStyle(node).overflow !== 'visible') boxes.push(node.getBoundingClientRect());
    return boxes;
  };
  // A text rect has empty space above and below its glyphs, so allow some of it to stick out.
  const holds = (box, r) => r.left >= box.left - 1 && r.right <= box.right + 1
    && r.top >= box.top - r.height / 4 && r.bottom <= box.bottom + r.height / 4;

  let minFont = Infinity;
  const smallText = [];
  const cutText = [];
  const visible = (el) => {
    // An element with `display: contents` has no box of its own, but its text shows.
    while (getComputedStyle(el).display === 'contents') el = el.parentElement;
    return el.checkVisibility({ visibilityProperty: true, opacityProperty: true });
  };
  const measure = (el, fontSize, tag, text) => {
    const px = parseFloat(fontSize) * textScale(el);
    minFont = Math.min(minFont, px);
    if (px < MIN - 0.01) smallText.push({ tag, px: round(px), text });
  };
  const range = document.createRange();
  const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    const el = node.parentElement;
    if (!node.nodeValue.trim() || !visible(el)) continue;
    range.selectNodeContents(node);
    const rects = [...range.getClientRects()].filter((r) => r.width > 0 && r.height > 0);
    if (rects.length === 0) continue;
    const text = node.nodeValue.trim().slice(0, 40);
    measure(el, getComputedStyle(el).fontSize, el.tagName, text);
    if (!rects.every((r) => clipBoxes(el).every((box) => holds(box, r)))) cutText.push(text);
  }
  for (const el of [root, ...root.querySelectorAll('*')]) {
    for (const pseudo of ['::before', '::after']) {
      const style = getComputedStyle(el, pseudo);
      const text = style.content.match(/"(.*)"/)?.[1].trim();
      if (text && style.display !== 'none' && visible(el))
        measure(el, style.fontSize, el.tagName + pseudo, text.slice(0, 40));
    }
  }

  const cutShapes = [...root.querySelectorAll('path, rect, circle, ellipse, line, polyline, polygon, image')]
    .filter((el) => !el.closest('defs, marker, clipPath, mask, pattern, symbol') && visible(el))
    .filter((el) => {
      const r = el.getBoundingClientRect();
      return r.left < frame.left - 1 || r.right > frame.right + 1
        || r.top < frame.top - 1 || r.bottom > frame.bottom + 1;
    })
    .map((el) => el.outerHTML.slice(0, 80));

  const missingImages = [];
  for (const el of root.querySelectorAll('img, image')) {
    const src = el instanceof SVGElement ? el.href.baseVal : el.getAttribute('src') ?? '';
    const image = new Image();
    image.src = src;
    await image.decode().catch(() => missingImages.push(src.slice(0, 80)));
  }

  const width = round(frame.width);
  const overflow = root.scrollWidth > Math.ceil(root.clientWidth || frame.width) + 1;
  const problems = [];
  if (Math.abs(width - FRAME) > 1) problems.push(`frame is ${width}px wide, expected ${FRAME}px`);
  if (overflow) problems.push('content overflows the frame horizontally');
  if (minFont === Infinity) problems.push('no visible text');
  if (smallText.length) problems.push(`text renders below ${MIN}px`);
  if (cutText.length) problems.push('text is cut off at the frame or a clipping box');
  if (cutShapes.length) problems.push('shapes run outside the frame');
  if (missingImages.length) problems.push('images did not load; embed them as data: URIs');
  return JSON.stringify({
    ok: problems.length === 0,
    width: Math.round(width),
    height: Math.round(frame.height),
    overflow,
    minFont: minFont === Infinity ? null : round(minFont),
    ...(problems.length && {
      problems, smallText: smallText.slice(0, 5), cutText: cutText.slice(0, 5),
      cutShapes: cutShapes.slice(0, 5), missingImages
    })
  });
})()"""
ROOT_SELECTOR = "[data-diagram-root]"


def readability_js(width: int) -> str:
    return READABILITY_JS.replace("__WIDTH__", str(width)).replace("__MIN_FONT__", str(MIN_FONT_PX))


def _parse_eval_json(raw: str) -> dict[str, Any]:
    text = raw.strip()
    if not text:
        raise RenderError("browser readability check returned empty output")
    try:
        parsed = json.loads(text)
        if isinstance(parsed, str):
            parsed = json.loads(parsed)
    except json.JSONDecodeError as exc:
        raise RenderError(f"browser readability check returned invalid JSON: {exc}") from exc
    if not isinstance(parsed, dict) or not isinstance(parsed.get("ok"), bool):
        raise RenderError(f"unexpected readability check payload: {parsed!r}")
    return parsed


def _capture_with_agent_browser(html_path: Path, png_path: Path, width: int) -> dict[str, Any]:
    session = f"diagram-{os.getpid()}-{secrets.token_hex(4)}"
    viewport_w = width + 100
    file_url = html_path.resolve().as_uri()
    try:
        _run_cmd(
            ["agent-browser", "--session", session, "set", "viewport", str(viewport_w), "1200", "2"],
            desc="agent-browser set viewport",
        )
        _run_cmd(
            ["agent-browser", "--session", session, "open", file_url],
            desc="agent-browser open",
        )
        eval_res = _run_cmd(
            ["agent-browser", "--session", session, "eval", readability_js(width)],
            desc="agent-browser readability check",
        )
        metrics = _parse_eval_json(eval_res.stdout)
        if metrics["ok"] is not True:
            raise ReadabilityError(
                f"readability check failed: {json.dumps(metrics, ensure_ascii=False)}"
            )
        _run_cmd(
            ["agent-browser", "--session", session, "screenshot", ROOT_SELECTOR, str(png_path)],
            desc="agent-browser screenshot",
        )
        return metrics
    finally:
        _close_cmd(["agent-browser", "--session", session, "close"])


def _capture_with_playwright_cli(html_path: Path, png_path: Path, width: int) -> dict[str, Any]:
    session = f"diagram-{os.getpid()}-{secrets.token_hex(4)}"
    viewport_w = width + 100
    file_url = html_path.resolve().as_uri()
    js_code = (
        "async (page) => {"
        "  const browser = page.context().browser();"
        f"  const ctx = await browser.newContext({{ viewport: {{ width: {viewport_w}, height: 1200 }}, deviceScaleFactor: 2 }});"
        "  try {"
        "    const p = await ctx.newPage();"
        f"    await p.goto({json.dumps(file_url)});"
        f"    const raw = await p.evaluate(() => {readability_js(width)});"
        "    const metrics = JSON.parse(raw);"
        "    if (metrics.ok === true) {"
        f"      await p.locator('{ROOT_SELECTOR}').screenshot({{ path: {json.dumps(str(png_path))} }});"
        "    }"
        "    return raw;"
        "  } finally { await ctx.close(); }"
        "}"
    )
    try:
        _run_cmd(
            ["playwright-cli", f"-s={session}", "open", "about:blank"],
            desc="playwright-cli open",
        )
        res = _run_cmd(
            ["playwright-cli", f"-s={session}", "run-code", js_code],
            desc="playwright-cli run-code",
        )
        # playwright-cli prints a header line followed by the JSON result on stdout; extract last JSON object.
        json_line = ""
        for line in reversed(res.stdout.splitlines()):
            stripped = line.strip()
            if stripped.startswith(("{", '"{')):
                json_line = stripped
                break
        metrics = _parse_eval_json(json_line or res.stdout)
        if metrics["ok"] is not True:
            raise ReadabilityError(
                f"readability check failed: {json.dumps(metrics, ensure_ascii=False)}"
            )
        metrics["renderer"] = "playwright-cli"
        return metrics
    finally:
        _close_cmd(["playwright-cli", f"-s={session}", "close"])


def capture_png(
    html_doc: str, width: int, output_png: Path, *, renderer: str = "auto"
) -> dict[str, Any]:
    reject_symlinks(output_png)
    with tempfile.TemporaryDirectory(prefix="my-diagram-") as tmp:
        tmp_dir = Path(tmp)
        html_path = tmp_dir / "diagram.html"
        html_path.write_text(html_doc, encoding="utf-8")

        attempt_idx = 0

        def next_png_path() -> Path:
            nonlocal attempt_idx
            attempt_idx += 1
            return tmp_dir / f"diagram-attempt-{attempt_idx}.png"

        if renderer == "agent-browser":
            if not shutil.which("agent-browser"):
                raise RenderError("agent-browser is not found on PATH")
            tmp_png = next_png_path()
            metrics = _capture_with_agent_browser(html_path, tmp_png, width)
        elif renderer == "playwright-cli":
            if not shutil.which("playwright-cli"):
                raise RenderError("playwright-cli is not found on PATH")
            tmp_png = next_png_path()
            metrics = _capture_with_playwright_cli(html_path, tmp_png, width)
        else:
            if shutil.which("agent-browser"):
                try:
                    tmp_png = next_png_path()
                    metrics = _capture_with_agent_browser(html_path, tmp_png, width)
                except RenderError as first_err:
                    # Retry agent-browser once on runtime error; never retry ReadabilityError.
                    try:
                        tmp_png = next_png_path()
                        metrics = _capture_with_agent_browser(html_path, tmp_png, width)
                    except RenderError as second_err:
                        if shutil.which("playwright-cli"):
                            tmp_png = next_png_path()
                            metrics = _capture_with_playwright_cli(html_path, tmp_png, width)
                            metrics["fallback_from"] = str(second_err)
                        else:
                            raise RenderError(
                                f"agent-browser failed twice ({first_err}; {second_err}) "
                                "and playwright-cli is not available"
                            ) from second_err
            elif shutil.which("playwright-cli"):
                tmp_png = next_png_path()
                metrics = _capture_with_playwright_cli(html_path, tmp_png, width)
            else:
                raise RenderError("neither agent-browser nor playwright-cli is available on PATH")

        if not tmp_png.is_file():
            raise RenderError(f"browser capture produced no PNG file: {tmp_png}")
        png_bytes = tmp_png.read_bytes()
        px_w, px_h = validate_png_bytes(png_bytes, width)
        metrics["pngWidth"] = px_w
        metrics["pngHeight"] = px_h
        write_bytes_safely(output_png, png_bytes)
        return metrics


def read_source(source: str) -> str:
    return sys.stdin.read() if source == "-" else Path(source).read_text(encoding="utf-8")


def load_json(source: str) -> Any:
    raw = read_source(source)
    try:
        return json.loads(raw)
    except json.JSONDecodeError as exc:
        raise ValidationError(f"invalid JSON: {exc}") from exc


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Capture a free-form HTML/SVG drawing (--html) or a JSON spec as a phone-readable 2x PNG."
    )
    parser.add_argument(
        "--schema",
        nargs="?",
        const="all",
        choices=("all", *VALID_KINDS),
        help="Print example JSON schema for all kinds or a specific kind and exit.",
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="Validate the input JSON without writing any output file.",
    )
    parser.add_argument(
        "--png",
        action="store_true",
        help="Render to a 2x scale PNG via agent-browser (playwright-cli fallback).",
    )
    parser.add_argument(
        "--html",
        action="store_true",
        help="Read a self-contained HTML/SVG drawing, check its readability, and save a 2x PNG.",
    )
    parser.add_argument(
        "--width",
        type=int,
        help=f"Frame width in CSS px for --html, {MIN_WIDTH}..{MAX_WIDTH} (default: {DEFAULT_WIDTH}).",
    )
    parser.add_argument(
        "--renderer",
        choices=("auto", "agent-browser", "playwright-cli"),
        default="auto",
        help="Browser backend for PNG capture (default: auto).",
    )
    parser.add_argument("input", nargs="?", help="Input JSON or HTML/SVG file path, or '-' for stdin.")
    parser.add_argument("output", nargs="?", help="Output HTML or PNG file path.")
    args = parser.parse_args(argv)

    if args.schema is not None:
        payload = SCHEMA_EXAMPLES if args.schema == "all" else SCHEMA_EXAMPLES[args.schema]
        print(json.dumps(payload, ensure_ascii=False, indent=2))
        return 0

    if not args.input:
        parser.error("input path (or '-') is required")
    if args.width is not None and not args.html:
        parser.error("--width needs --html; JSON input sets its own 'width'")
    if args.html and args.check:
        parser.error("--check only validates JSON; --html always checks before it saves the PNG")
    if args.html and not args.output:
        parser.error("--html needs an output PNG path")

    try:
        if args.html:
            width = DEFAULT_WIDTH if args.width is None else args.width
            if not MIN_WIDTH <= width <= MAX_WIDTH:
                raise ValidationError(f"--width: must be between {MIN_WIDTH} and {MAX_WIDTH}")
            out_path = Path(args.output)
            html_doc = prepare_freeform_html(read_source(args.input), width)
            metrics = capture_png(html_doc, width, out_path, renderer=args.renderer)
            print(json.dumps({"output": str(out_path), **metrics}, ensure_ascii=False))
            return 0
        data = load_json(args.input)
        html_doc, width = render_diagram_html(data)
        if args.check:
            print(f"OK ({data['kind']}, {width}px)")
            return 0
        if not args.output:
            parser.error("output path is required unless --check is set")
        out_path = Path(args.output)
        if args.png:
            metrics = capture_png(html_doc, width, out_path, renderer=args.renderer)
            print(json.dumps({"output": str(out_path), **metrics}, ensure_ascii=False))
        else:
            write_bytes_safely(out_path, html_doc.encode("utf-8"))
        return 0
    except (ValidationError, RenderError, OSError, UnicodeDecodeError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
