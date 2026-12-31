"""Deterministic JSON -> self-contained HTML renderer for my-explain.

Design goals:
- Zero third-party dependencies (Python 3 standard library only).
- Stable, low-token workflow: the model writes compact JSON; this script owns
  all CSS, layout, escaping, light/dark contrast, responsive 390px/900px rules,
  and Homeport artifact guard checks.
- No JavaScript and no network resources: interactive folding uses native
  <details>/<summary> elements.
"""

from __future__ import annotations

import argparse
import base64
import html
import json
import os
import re
import sys
from binascii import crc32
from pathlib import Path
from struct import unpack_from
from typing import Any
from urllib.parse import urlsplit

VALID_EVIDENCE = ("confirmed", "inferred", "thought_experiment", "unknown")
EVIDENCE_META: dict[str, tuple[str, str, str]] = {
    "confirmed": ("ok", "✓", "確認済み"),
    "inferred": ("warn", "≈", "推定"),
    "thought_experiment": ("info", "◆", "思考実験"),
    "unknown": ("muted", "?", "不明"),
}

VALID_FORCE_KINDS = ("technical", "historical")
VALID_STRUCTURE_KINDS = ("flow", "architecture", "state")

ALLOWED_TOP_KEYS = frozenset(
    {
        "title",
        "tags",
        "summary",
        "baseline",
        "forces",
        "decisions",
        "structure",
        "structures",
        "fences",
        "unknowns",
        "links",
        "chapters",
    }
)
ALLOWED_BASELINE_KEYS = frozenset({"title", "description", "evidence", "sources"})
ALLOWED_FORCE_KEYS = frozenset({"kind", "label", "detail", "evidence", "sources"})
ALLOWED_DECISION_KEYS = frozenset(
    {
        "id",
        "trigger",
        "question",
        "decision",
        "rationale",
        "consequence",
        "evidence",
        "rejected",
        "sources",
    }
)
ALLOWED_REJECTED_KEYS = frozenset({"option", "whyNot"})
ALLOWED_STRUCTURE_KEYS = frozenset({"title", "kind", "groups", "nodes"})
ALLOWED_GROUP_KEYS = frozenset({"label", "nodes"})
ALLOWED_NODE_KEYS = frozenset(
    {
        "id",
        "actor",
        "tone",
        "title",
        "detail",
        "why",
        "note",
        "edge",
        "state",
        "evidence",
        "sources",
    }
)
ALLOWED_FENCE_KEYS = frozenset({"invariant", "why", "revisitWhen", "evidence", "sources"})
ALLOWED_UNKNOWN_KEYS = frozenset({"item", "ask"})
ALLOWED_LINK_KEYS = frozenset({"label", "url"})
PAPER_ROOT_KEYS = frozenset({"title", "tags", "summary", "chapters", "links"})
PAPER_BLOCK_FIELDS = {
    "paragraph": frozenset({"text"}),
    "equation": frozenset({"lines"}),
    "table": frozenset({"columns", "rows"}),
    "figure": frozenset({"pngBase64", "alt"}),
}

# Mirrors Homeport's inbox_dedup_guard.py artifact checks so validation catches
# issues deterministically before register_artifact is ever called.
PAGE_MAX_WIDTH = re.compile(
    r"(?:^|[\s{};,>])(?:html|body|main|\.container|\.wrap|article)\s*\{[^}]*max-width\s*:"
)
HTML_CHOICES = re.compile(
    r"決めていただきたい|決めてほしい|選んでください|どれにしますか|どちらにしますか|ご判断ください|選択肢"
)
INLINE_CODE_RE = re.compile(r"`([^`\n]+)`")

SCHEMA_EXAMPLE: dict[str, Any] = {
    "title": "対象と焦点が分かる1行の見出し",
    "tags": ["設計解説", "対象名"],
    "summary": "どの課題を、どの軸のトレードオフで解いた設計かを2〜3文で。",
    "baseline": {
        "title": "素朴な出発点",
        "description": "制約がなければ採る最小構成と破綻点。",
        "evidence": "thought_experiment",
    },
    "forces": [
        {
            "kind": "technical",
            "label": "技術・要件の制約",
            "detail": "補足説明",
            "evidence": "confirmed",
            "sources": ["docs/adr/0001.md"],
        },
        {
            "kind": "historical",
            "label": "当時の外的制約（経路依存）",
            "detail": "既存資産・体制・移行都合など",
            "evidence": "confirmed",
            "sources": ["PR #123"],
        },
    ],
    "decisions": [
        {
            "id": "D1",
            "trigger": "この問いが生まれた引き金（前の段の副作用や壁）",
            "question": "ここで解くべき問い",
            "decision": "採用した判断",
            "rationale": "この判断が制約をどう解くか",
            "consequence": "引き受けた副作用・新たに生じた課題",
            "evidence": "confirmed",
            "rejected": [{"option": "選ばなかった案", "whyNot": "却下した理由"}],
            "sources": ["docs/adr/0001.md", "src/service.go:42"],
        }
    ],
    "structure": {
        "title": "結果としての構成・流れ",
        "kind": "flow",
        "groups": [
            {
                "label": "同期パス",
                "nodes": [
                    {
                        "id": "1",
                        "actor": "API",
                        "tone": 1,
                        "title": "事前計算済みストアを参照",
                        "detail": "キー引きのみで返却",
                        "why": "D1 によりリクエスト時の集計を排除",
                        "note": "欠損時はフォールバックを返す",
                        "edge": "キャッシュミス時のみ同期補完",
                        "state": False,
                        "evidence": "confirmed",
                        "sources": ["src/service.go:42"],
                    }
                ],
            }
        ],
    },
    "fences": [
        {
            "invariant": "壊してはいけない前提",
            "why": "守る理由（D1）",
            "revisitWhen": "見直せる条件",
            "evidence": "confirmed",
            "sources": ["docs/adr/0001.md"],
        }
    ],
    "unknowns": [{"item": "記録がなく未確認の前提", "ask": "確認先と確認事項"}],
    "links": [{"label": "ADR-0001", "url": "https://example.com/adr/1"}],
}

CSS = """\
  :root {
    --text: #1a1a1c;
    --muted: #4d4d55;
    --bg: #ffffff;
    --surface: #ffffff;
    --soft: #f3f4f7;
    --border: #c5c7d0;
    --divider: #8e8e96;
    --link: #0031d8;
    --visited: #5c10be;
    --accent: #0031d8;
    --accent-bg: #e8f0fe;
    --ok: #1a6b3c;
    --ok-bg: #e6f5ec;
    --warn: #7a5c00;
    --warn-bg: #fdf6d8;
    --ng: #c0262d;
    --ng-bg: #fdeceb;
    --hist: #5c10be;
    --hist-bg: #f3ebff;
    --focus: #ffd43d;
    /* Actor tones (contrast >= 4.5:1 for text on bg in light and dark). */
    --t1: #0031d8; --t1-bg: #e8f0fe;
    --t2: #1a6b3c; --t2-bg: #e6f5ec;
    --t3: #7a5c00; --t3-bg: #fdf6d8;
    --t4: #5c10be; --t4-bg: #f3ebff;
    --t5: #c0262d; --t5-bg: #fdeceb;
    --s1: 0.5rem;
    --s2: 1rem;
    --s3: 1.5rem;
    --s4: 2rem;
    color-scheme: light dark;
  }
  @media (prefers-color-scheme: dark) {
    :root {
      --text: #f2f2f5;
      --muted: #b4b4bd;
      --bg: #16161a;
      --surface: #1d1e24;
      --soft: #252630;
      --border: #4b4c58;
      --divider: #6e6e78;
      --link: #8ab4ff;
      --visited: #c9a6ff;
      --accent: #8ab4ff;
      --accent-bg: #14254a;
      --ok: #6fd99a;
      --ok-bg: #123222;
      --warn: #f2cc4d;
      --warn-bg: #352a08;
      --ng: #ff9a94;
      --ng-bg: #3d1517;
      --hist: #c9a6ff;
      --hist-bg: #2a1a45;
      --t1: #8ab4ff; --t1-bg: #14254a;
      --t2: #6fd99a; --t2-bg: #123222;
      --t3: #f2cc4d; --t3-bg: #352a08;
      --t4: #c9a6ff; --t4-bg: #2a1a45;
      --t5: #ff9a94; --t5-bg: #3d1517;
    }
  }
  * { box-sizing: border-box; }
  html { -webkit-text-size-adjust: 100%; }
  body {
    margin: 0;
    padding: var(--s2) clamp(var(--s2), 3vw, var(--s4)) var(--s4);
    background: var(--bg);
    color: var(--text);
    font-family: "Noto Sans JP", "Hiragino Sans", "Hiragino Kaku Gothic ProN", system-ui, sans-serif;
    font-size: 1rem;
    line-height: 1.7;
    letter-spacing: 0.02em;
    overflow-wrap: anywhere;
    word-break: auto-phrase;
  }
  p, ul, ol, h1, h2, h3, figure { margin: 0; }
  code {
    padding: 0.05em 0.3em;
    border-radius: 0.25rem;
    background: var(--soft);
    font-family: ui-monospace, "SFMono-Regular", Menlo, Consolas, monospace;
    font-size: 0.9375em;
  }
  .summary-box code,
  .decision-box code,
  .consequence-box code,
  .node-why code,
  .node-note code,
  .revisit code {
    background: rgba(0, 0, 0, 0.07);
  }
  @media (prefers-color-scheme: dark) {
    .summary-box code,
    .decision-box code,
    .consequence-box code,
    .node-why code,
    .node-note code,
    .revisit code {
      background: rgba(255, 255, 255, 0.12);
    }
  }

  .tags { display: flex; flex-wrap: wrap; gap: var(--s1); margin-bottom: var(--s1); padding: 0; list-style: none; }
  .tags li {
    padding: 0 0.625rem;
    border: 1px solid var(--divider);
    border-radius: 999px;
    color: var(--muted);
    font-size: 0.875rem;
    line-height: 1.75rem;
  }
  .tags li.kind {
    border-color: var(--accent);
    background: var(--accent-bg);
    color: var(--accent);
    font-weight: 700;
  }

  h1 { margin-bottom: var(--s2); font-size: 1.25rem; line-height: 1.5; }
  h2 {
    margin-bottom: var(--s2);
    padding-bottom: 0.375rem;
    border-bottom: 1px solid var(--border);
    font-size: 1.0625rem;
    line-height: 1.6;
  }
  h3 { font-size: 1rem; line-height: 1.55; }

  .summary-box {
    margin-bottom: var(--s4);
    padding: var(--s2);
    border-left: 0.375rem solid var(--accent);
    border-radius: 0.5rem;
    background: var(--accent-bg);
    font-size: 1.0625rem;
    font-weight: 700;
    line-height: 1.65;
  }

  section { margin-bottom: var(--s4); }
  section > :not(h2) + * { margin-top: var(--s2); }
  section > .struct-group + .connector,
  section > .connector + .struct-group { margin-top: 0; }

  /* Evidence badge: always icon + text + color. */
  .badge {
    display: inline-flex;
    align-items: center;
    gap: 0.25rem;
    padding: 0 0.55rem;
    border: 1px solid currentColor;
    border-radius: 999px;
    font-size: 0.875rem;
    font-weight: 700;
    line-height: 1.625rem;
    white-space: nowrap;
  }
  .badge-ok { color: var(--ok); background: var(--ok-bg); }
  .badge-warn { color: var(--warn); background: var(--warn-bg); }
  .badge-info { color: var(--accent); background: var(--accent-bg); }
  .badge-muted { color: var(--muted); background: var(--soft); }

  /* Baseline & Forces */
  .baseline-card {
    padding: var(--s2);
    border: 1px dashed var(--divider);
    border-radius: 0.625rem;
    background: var(--soft);
  }
  .card-meta {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: var(--s1);
    margin-bottom: var(--s1);
  }
  .eyebrow {
    font-size: 0.875rem;
    font-weight: 700;
    color: var(--muted);
  }
  .forces-grid {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(min(100%, 22rem), 1fr));
    gap: var(--s2);
  }
  .force-col {
    padding: var(--s2);
    border: 1px solid var(--border);
    border-radius: 0.625rem;
    background: var(--surface);
  }
  .force-col.technical { border-top: 0.25rem solid var(--accent); }
  .force-col.historical { border-top: 0.25rem solid var(--hist); }
  .force-col-title {
    margin-bottom: var(--s2);
    font-size: 0.9375rem;
    font-weight: 700;
  }
  .force-col.technical .force-col-title { color: var(--accent); }
  .force-col.historical .force-col-title { color: var(--hist); }
  .force-list { list-style: none; padding: 0; display: flex; flex-direction: column; gap: var(--s2); }
  .force-item { padding-top: var(--s1); border-top: 1px solid var(--border); }
  .force-item:first-child { padding-top: 0; border-top: 0; }
  .force-head {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: var(--s1);
  }
  .force-detail { margin-top: 0.25rem; color: var(--muted); font-size: 0.9375rem; }

  /* Quick spine index */
  .spine-nav {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 0.375rem;
    padding: var(--s1) var(--s2);
    border: 1px solid var(--border);
    border-radius: 0.5rem;
    background: var(--soft);
    font-size: 0.875rem;
  }
  .spine-nav a {
    display: inline-flex;
    align-items: center;
    min-height: 2.25rem;
    padding: 0 0.5rem;
    border-radius: 0.375rem;
    color: var(--link);
    font-weight: 700;
    text-decoration: underline;
    text-underline-offset: 0.2em;
  }
  .spine-sep { color: var(--muted); font-weight: 700; }

  /* Causal Decision Chain */
  .chain { display: flex; flex-direction: column; }
  .chain-spaced > .flow-node + .flow-node { margin-top: var(--s2); }
  .connector {
    position: relative;
    margin: 0 0 0 1.25rem;
    padding: 0.5rem 0 0.75rem 1.5rem;
    border-left: 3px solid var(--divider);
    color: var(--muted);
    font-size: 0.9375rem;
    min-height: 2.25rem;
  }
  .connector::after {
    content: "";
    position: absolute;
    left: -0.5rem;
    bottom: -0.125rem;
    border: 0.4375rem solid transparent;
    border-top: 0.625rem solid var(--divider);
    border-bottom: 0;
  }
  .connector-label {
    display: inline-block;
    padding: 0.125rem 0.625rem;
    border-radius: 0.375rem;
    background: var(--soft);
    color: var(--text);
    font-size: 0.875rem;
  }
  .decision-card {
    padding: var(--s2);
    border: 1px solid var(--border);
    border-radius: 0.75rem;
    background: var(--surface);
  }
  .decision-card > * + * { margin-top: var(--s2); }
  .step-id {
    display: inline-flex;
    align-items: center;
    justify-content: center;
    min-width: 2.25rem;
    padding: 0 0.625rem;
    border-radius: 999px;
    background: var(--text);
    color: var(--bg);
    font-size: 0.875rem;
    font-weight: 700;
    line-height: 1.75rem;
  }
  .decision-box {
    padding: 0.75rem var(--s2);
    border-left: 0.3125rem solid var(--accent);
    border-radius: 0.375rem;
    background: var(--accent-bg);
  }
  .box-label {
    display: block;
    margin-bottom: 0.125rem;
    font-size: 0.875rem;
    font-weight: 700;
    color: var(--muted);
  }
  .decision-box .box-label { color: var(--accent); }
  .decision-text { font-weight: 700; }
  .consequence-box {
    padding: 0.75rem var(--s2);
    border-left: 0.3125rem solid var(--warn);
    border-radius: 0.375rem;
    background: var(--warn-bg);
  }
  .consequence-box .box-label { color: var(--warn); }

  details.fold {
    border: 1px solid var(--border);
    border-radius: 0.5rem;
    background: var(--soft);
  }
  details.fold summary {
    cursor: pointer;
    padding: 0.625rem var(--s2);
    min-height: 2.75rem;
    display: flex;
    align-items: center;
    font-size: 0.9375rem;
    font-weight: 700;
    list-style: none;
  }
  details.fold summary::-webkit-details-marker { display: none; }
  details.fold summary::before {
    content: "▸";
    display: inline-block;
    width: 1.25rem;
    color: var(--muted);
    transition: transform 0.15s ease;
  }
  details.fold[open] summary::before { transform: rotate(90deg); }
  .rejected-list {
    list-style: none;
    padding: 0 var(--s2) var(--s2);
    display: flex;
    flex-direction: column;
    gap: var(--s1);
  }
  .rejected-item {
    padding: 0.625rem 0.75rem;
    border: 1px solid var(--border);
    border-radius: 0.375rem;
    background: var(--surface);
  }
  .rejected-option { font-weight: 700; }
  .rejected-why { margin-top: 0.25rem; color: var(--muted); font-size: 0.9375rem; }

  .sources {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 0.375rem;
    padding-top: var(--s1);
    border-top: 1px solid var(--border);
    color: var(--muted);
    font-size: 0.875rem;
  }

  /* Structure / Mechanism flow */
  .struct-group {
    padding: var(--s2);
    border: 1px dashed var(--divider);
    border-radius: 0.75rem;
    background: var(--soft);
  }
  .struct-group-label {
    margin-bottom: var(--s2);
    font-size: 0.9375rem;
    font-weight: 700;
    color: var(--muted);
  }
  .flow-node {
    padding: var(--s2);
    border: 2px solid var(--border);
    border-radius: 0.625rem;
    background: var(--surface);
  }
  .flow-node.is-state { border-radius: 1.75rem; }
  .flow-node > * + * { margin-top: var(--s1); }
  .node-head {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--s1);
  }
  .num {
    display: inline-grid;
    place-items: center;
    min-width: 1.75rem;
    height: 1.75rem;
    padding: 0 0.375rem;
    border-radius: 999px;
    background: var(--text);
    color: var(--bg);
    font-size: 0.875rem;
    font-weight: 700;
  }
  .actor-chip {
    display: inline-block;
    padding: 0 0.55rem;
    border-radius: 0.375rem;
    font-size: 0.875rem;
    font-weight: 700;
    line-height: 1.625rem;
  }
  .tone-1 { border-color: var(--t1); } .actor-chip.tone-1 { background: var(--t1-bg); color: var(--t1); }
  .tone-2 { border-color: var(--t2); } .actor-chip.tone-2 { background: var(--t2-bg); color: var(--t2); }
  .tone-3 { border-color: var(--t3); } .actor-chip.tone-3 { background: var(--t3-bg); color: var(--t3); }
  .tone-4 { border-color: var(--t4); } .actor-chip.tone-4 { background: var(--t4-bg); color: var(--t4); }
  .tone-5 { border-color: var(--t5); } .actor-chip.tone-5 { background: var(--t5-bg); color: var(--t5); }
  .node-why {
    padding: 0.5rem 0.75rem;
    border-left: 3px solid var(--accent);
    background: var(--accent-bg);
    border-radius: 0.25rem;
    font-size: 0.9375rem;
  }
  .node-note {
    padding: 0.5rem 0.75rem;
    border-left: 3px solid var(--warn);
    background: var(--warn-bg);
    border-radius: 0.25rem;
    font-size: 0.9375rem;
  }

  /* Chesterton's Fence */
  .fence-list { display: flex; flex-direction: column; gap: var(--s2); }
  .fence-card {
    padding: var(--s2);
    border: 1px solid var(--border);
    border-left: 0.3125rem solid var(--ng);
    border-radius: 0.625rem;
    background: var(--surface);
  }
  .fence-card > * + * { margin-top: var(--s1); }
  .revisit {
    padding: 0.5rem 0.75rem;
    border-radius: 0.375rem;
    background: var(--ok-bg);
    color: var(--text);
    font-size: 0.9375rem;
  }
  .revisit strong { color: var(--ok); }

  /* Unknowns */
  .unknown-list { list-style: none; padding: 0; display: flex; flex-direction: column; gap: var(--s1); }
  .unknown-item {
    padding: 0.75rem var(--s2);
    border: 1px solid var(--border);
    border-radius: 0.5rem;
    background: var(--soft);
  }
  .unknown-ask { margin-top: 0.25rem; color: var(--muted); font-size: 0.9375rem; }

  /* Links */
  .links {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(min(100%, 20rem), 1fr));
    gap: var(--s1);
    padding: 0;
    list-style: none;
  }
  .links a {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: var(--s1);
    min-height: 3rem;
    padding: 0.5rem var(--s2);
    border: 1px solid var(--divider);
    border-radius: 0.5rem;
    background: var(--soft);
    color: var(--link);
    font-weight: 700;
    text-decoration: underline;
    text-underline-offset: 0.2em;
  }
  .links a:visited { color: var(--visited); }
  .links a::after { content: "↗"; display: inline-block; }
  a:focus-visible, summary:focus-visible {
    outline: 2px solid #000;
    outline-offset: 2px;
    box-shadow: 0 0 0 6px var(--focus);
  }
"""


PAPER_CSS = """\
  .paper-toc ol { padding-inline-start: 1.6em; }
  .paper-toc li { margin-block: 0.4rem; }
  .paper-chapter { scroll-margin-block-start: 1rem; }
  .paper-chapter > h2 { font-size: 1.25rem; }
  .paper-block { font-size: 1.0625rem; line-height: 1.75; }
  .paper-block > * + * { margin-block-start: 0.45rem; }
  .paper-block + .paper-block { margin-block-start: 1.5rem; }
  .paper-evidence { display: flex; flex-wrap: wrap; align-items: baseline; gap: 0.3rem 0.55rem; }
  .paper-evidence .sources { margin: 0; }
  .paper-equation {
    padding: 0.65rem 0.8rem;
    background: var(--soft);
    border-inline-start: 3px solid var(--accent);
    font-family: "Cambria Math", "STIX Two Math", "DejaVu Sans", system-ui, sans-serif;
    white-space: pre-wrap;
    word-break: normal;
    overflow-wrap: anywhere;
    letter-spacing: 0;
  }
  .paper-equation > div + div { margin-block-start: 0.25rem; }
  .paper-table-scroll { max-inline-size: 100%; overflow-x: auto; }
  .paper-table {
    inline-size: 100%;
    table-layout: auto;
    border-collapse: collapse;
    font-size: 1rem;
    word-break: normal;
  }
  .paper-table caption, .paper-figure figcaption {
    text-align: start;
    font-weight: 700;
    margin-block-end: 0.45rem;
  }
  .paper-table :is(th, td) {
    padding: 0.35rem 0.5rem;
    border: 1px solid var(--border);
    text-align: start;
    vertical-align: top;
  }
  .paper-table th { background: var(--soft); }
  .paper-figure img { display: block; max-inline-size: 100%; block-size: auto; }
  .paper-figure figcaption { margin-block: 0.45rem 0; }
  @media (max-width: 480px) {
    .paper-table :is(th, td) { padding-inline: 0.3rem; }
  }
"""


class ValidationError(ValueError):
    """Raised when input JSON or rendered HTML violates the skill contract."""


def format_inline(text: str) -> str:
    """Escape text and render inline backtick spans as <code>."""
    escaped = html.escape(text, quote=True)
    return INLINE_CODE_RE.sub(r"<code>\1</code>", escaped)


def require_non_empty_str(value: Any, path: str) -> str:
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


def check_allowed_keys(obj: dict[str, Any], allowed: frozenset[str], path: str) -> None:
    unknown_keys = sorted(set(obj.keys()) - allowed)
    if unknown_keys:
        raise ValidationError(
            f"{path}: unknown key(s): {', '.join(unknown_keys)} "
            f"(allowed: {', '.join(sorted(allowed))})"
        )


def normalize_evidence(value: Any, path: str, *, required: bool = True) -> str | None:
    if value is None:
        if required:
            raise ValidationError(
                f"{path}: evidence is required and must be one of {', '.join(VALID_EVIDENCE)}"
            )
        return None
    if not isinstance(value, str) or value not in VALID_EVIDENCE:
        raise ValidationError(
            f"{path}: evidence must be one of {', '.join(VALID_EVIDENCE)} (got {value!r})"
        )
    return value


def normalize_sources(value: Any, path: str) -> list[str]:
    if value is None:
        return []
    if not isinstance(value, list):
        raise ValidationError(f"{path}: expected list of source strings")
    result: list[str] = []
    for index, item in enumerate(value):
        result.append(require_non_empty_str(item, f"{path}[{index}]"))
    return result


def badge_html(evidence: str, *, label_override: str | None = None) -> str:
    cls, icon, label = EVIDENCE_META[evidence]
    return f'<span class="badge badge-{cls}">{icon} {label_override or label}</span>'


def sources_html(sources: list[str]) -> str:
    if not sources:
        return ""
    chips = " ".join(f"<code>{html.escape(src, quote=True)}</code>" for src in sources)
    return f'<div class="sources"><span>根拠:</span> {chips}</div>'


def paper_list(value: Any, path: str) -> list[Any]:
    if not isinstance(value, list) or not value:
        raise ValidationError(f"{path}: non-empty list is required")
    return value


def paper_texts(value: Any, path: str) -> list[str]:
    return [
        require_non_empty_str(item, f"{path}[{index}]")
        for index, item in enumerate(paper_list(value, path))
    ]


def validate_paper_png(image: str, path: str) -> None:
    try:
        png = base64.b64decode(image, validate=True)
    except ValueError as error:
        raise ValidationError(f"{path}: invalid base64") from error
    if not png.startswith(b"\x89PNG\r\n\x1a\n"):
        raise ValidationError(f"{path}: expected PNG data")

    data = memoryview(png)
    offset = 8
    image_bytes = 0
    while offset + 12 <= len(data):
        length, kind = unpack_from(">I4s", data, offset)
        end = offset + 8 + length
        if end + 4 > len(data):
            break
        if crc32(data[offset + 4 : end]) != unpack_from(">I", data, end)[0]:
            raise ValidationError(f"{path}: invalid PNG chunk checksum")
        if offset == 8 and (
            kind != b"IHDR" or length != 13 or not all(unpack_from(">II", data, offset + 8))
        ):
            raise ValidationError(f"{path}: invalid PNG header")
        if kind == b"IDAT":
            image_bytes += length
        offset = end + 4
        if kind == b"IEND":
            if length == 0 and image_bytes and offset == len(data):
                return
            break
    raise ValidationError(f"{path}: incomplete PNG image")


def normalize_paper_block(block: Any, path: str) -> dict[str, Any]:
    if not isinstance(block, dict):
        raise ValidationError(f"{path}: expected object")
    kind = require_non_empty_str(block.get("type"), f"{path}.type")
    if kind not in PAPER_BLOCK_FIELDS:
        raise ValidationError(f"{path}.type: expected one of {', '.join(PAPER_BLOCK_FIELDS)}")
    keys = frozenset({"type", "title", "evidence", "sources", "calculation"})
    check_allowed_keys(block, keys | PAPER_BLOCK_FIELDS[kind], path)
    evidence = normalize_evidence(block.get("evidence"), f"{path}.evidence")
    sources = normalize_sources(block.get("sources"), f"{path}.sources")
    if evidence == "confirmed" and not sources:
        raise ValidationError(f"{path}.sources: confirmed blocks require a source")
    calculation = block.get("calculation", False)
    if not isinstance(calculation, bool) or (calculation and evidence != "inferred"):
        raise ValidationError(f"{path}.calculation: only inferred blocks may set this to true")
    if calculation and not sources:
        raise ValidationError(f"{path}.sources: calculations require a source")
    title = (
        require_non_empty_str(block.get("title"), f"{path}.title")
        if kind in {"table", "figure"}
        else optional_str(block.get("title"), f"{path}.title")
    )
    result = {
        "type": kind,
        "title": title,
        "evidence": evidence,
        "sources": sources,
        "calculation": calculation,
    }
    if kind == "paragraph":
        result["text"] = require_non_empty_str(block.get("text"), f"{path}.text")
    elif kind == "equation":
        result["lines"] = paper_texts(block.get("lines"), f"{path}.lines")
    elif kind == "table":
        columns = paper_texts(block.get("columns"), f"{path}.columns")
        rows = []
        for index, row in enumerate(paper_list(block.get("rows"), f"{path}.rows")):
            row_path = f"{path}.rows[{index}]"
            cells = paper_texts(row, row_path)
            if len(cells) != len(columns):
                raise ValidationError(f"{row_path}: expected {len(columns)} cells")
            rows.append(cells)
        result.update(columns=columns, rows=rows)
    else:
        image = require_non_empty_str(block.get("pngBase64"), f"{path}.pngBase64")
        validate_paper_png(image, f"{path}.pngBase64")
        result.update(
            pngBase64=image,
            alt=require_non_empty_str(block.get("alt"), f"{path}.alt"),
        )
    return result


def normalize_chapters(value: Any) -> list[dict[str, Any]]:
    chapters = []
    for index, chapter in enumerate(paper_list(value, "chapters")):
        path = f"chapters[{index}]"
        if not isinstance(chapter, dict):
            raise ValidationError(f"{path}: expected object")
        check_allowed_keys(chapter, frozenset({"title", "blocks"}), path)
        title = require_non_empty_str(chapter.get("title"), f"{path}.title")
        blocks = [
            normalize_paper_block(block, f"{path}.blocks[{offset}]")
            for offset, block in enumerate(paper_list(chapter.get("blocks"), f"{path}.blocks"))
        ]
        chapters.append({"title": title, "blocks": blocks})
    return chapters


def normalize_structures(data: dict[str, Any]) -> list[dict[str, Any]]:
    raw_list: list[Any] = []
    if "structure" in data and data["structure"] is not None:
        if isinstance(data["structure"], list):
            raw_list.extend(data["structure"])
        else:
            raw_list.append(data["structure"])
    if "structures" in data and data["structures"] is not None:
        if not isinstance(data["structures"], list):
            raise ValidationError("structures: expected list")
        raw_list.extend(data["structures"])

    normalized: list[dict[str, Any]] = []
    for s_idx, raw in enumerate(raw_list):
        prefix = f"structure[{s_idx}]"
        if not isinstance(raw, dict):
            raise ValidationError(f"{prefix}: expected object")
        check_allowed_keys(raw, ALLOWED_STRUCTURE_KEYS, prefix)
        title = optional_str(raw.get("title"), f"{prefix}.title") or "現在の構成と流れ"
        kind = optional_str(raw.get("kind"), f"{prefix}.kind") or "flow"
        if kind not in VALID_STRUCTURE_KINDS:
            raise ValidationError(
                f"{prefix}.kind: must be one of {', '.join(VALID_STRUCTURE_KINDS)}"
            )
        groups_raw = raw.get("groups")
        nodes_raw = raw.get("nodes")
        if groups_raw is not None and nodes_raw is not None:
            raise ValidationError(f"{prefix}: specify either 'groups' or 'nodes', not both")
        if groups_raw is None and nodes_raw is not None:
            groups_raw = [{"label": None, "nodes": nodes_raw}]
        if not isinstance(groups_raw, list) or not groups_raw:
            raise ValidationError(f"{prefix}: non-empty 'groups' or 'nodes' is required")

        groups: list[dict[str, Any]] = []
        step_counter = 1
        for g_idx, group in enumerate(groups_raw):
            g_prefix = f"{prefix}.groups[{g_idx}]"
            if not isinstance(group, dict):
                raise ValidationError(f"{g_prefix}: expected object")
            check_allowed_keys(group, ALLOWED_GROUP_KEYS, g_prefix)
            g_nodes_raw = group.get("nodes")
            if not isinstance(g_nodes_raw, list) or not g_nodes_raw:
                raise ValidationError(f"{g_prefix}.nodes: non-empty list is required")
            nodes: list[dict[str, Any]] = []
            for n_idx, node in enumerate(g_nodes_raw):
                n_prefix = f"{g_prefix}.nodes[{n_idx}]"
                if not isinstance(node, dict):
                    raise ValidationError(f"{n_prefix}: expected object")
                check_allowed_keys(node, ALLOWED_NODE_KEYS, n_prefix)
                tone = node.get("tone")
                if tone is not None and (
                    isinstance(tone, bool) or not isinstance(tone, int) or not 1 <= tone <= 5
                ):
                    raise ValidationError(f"{n_prefix}.tone: integer 1..5 is required")
                raw_state = node.get("state")
                if raw_state is not None and not isinstance(raw_state, bool):
                    raise ValidationError(f"{n_prefix}.state: boolean is required")
                node_id = optional_str(node.get("id"), f"{n_prefix}.id")
                if node_id is None:
                    node_id = str(step_counter)
                step_counter += 1
                nodes.append(
                    {
                        "id": node_id,
                        "actor": optional_str(node.get("actor"), f"{n_prefix}.actor"),
                        "tone": tone,
                        "title": require_non_empty_str(node.get("title"), f"{n_prefix}.title"),
                        "detail": optional_str(node.get("detail"), f"{n_prefix}.detail"),
                        "why": optional_str(node.get("why"), f"{n_prefix}.why"),
                        "note": optional_str(node.get("note"), f"{n_prefix}.note"),
                        "edge": optional_str(node.get("edge"), f"{n_prefix}.edge"),
                        "state": (raw_state is True) or kind == "state",
                        "evidence": normalize_evidence(
                            node.get("evidence"), f"{n_prefix}.evidence", required=False
                        ),
                        "sources": normalize_sources(node.get("sources"), f"{n_prefix}.sources"),
                    }
                )
            groups.append(
                {
                    "label": optional_str(group.get("label"), f"{g_prefix}.label"),
                    "nodes": nodes,
                }
            )
        normalized.append({"title": title, "kind": kind, "groups": groups})
    return normalized


def validate_and_normalize(data: Any) -> dict[str, Any]:
    if not isinstance(data, dict):
        raise ValidationError("root: JSON object is required")
    check_allowed_keys(data, ALLOWED_TOP_KEYS, "root")
    chapters = None
    if "chapters" in data:
        check_allowed_keys(data, PAPER_ROOT_KEYS, "root (chapters)")
        chapters = normalize_chapters(data["chapters"])

    title = require_non_empty_str(data.get("title"), "title")
    summary = require_non_empty_str(data.get("summary"), "summary")

    tags_raw = data.get("tags")
    if tags_raw is None:
        tags = ["解説"]
    else:
        if not isinstance(tags_raw, list) or not tags_raw:
            raise ValidationError("tags: non-empty list of strings is required")
        tags = [require_non_empty_str(t, f"tags[{i}]") for i, t in enumerate(tags_raw)]

    baseline = None
    if data.get("baseline") is not None:
        b = data["baseline"]
        if not isinstance(b, dict):
            raise ValidationError("baseline: expected object")
        check_allowed_keys(b, ALLOWED_BASELINE_KEYS, "baseline")
        baseline = {
            "title": require_non_empty_str(b.get("title"), "baseline.title"),
            "description": require_non_empty_str(b.get("description"), "baseline.description"),
            "evidence": normalize_evidence(b.get("evidence"), "baseline.evidence", required=True),
            "sources": normalize_sources(b.get("sources"), "baseline.sources"),
        }

    forces: list[dict[str, Any]] = []
    if data.get("forces") is not None:
        if not isinstance(data["forces"], list):
            raise ValidationError("forces: expected list")
        for idx, item in enumerate(data["forces"]):
            p = f"forces[{idx}]"
            if not isinstance(item, dict):
                raise ValidationError(f"{p}: expected object")
            check_allowed_keys(item, ALLOWED_FORCE_KEYS, p)
            kind = require_non_empty_str(item.get("kind"), f"{p}.kind")
            if kind not in VALID_FORCE_KINDS:
                raise ValidationError(
                    f"{p}.kind: must be one of {', '.join(VALID_FORCE_KINDS)}"
                )
            forces.append(
                {
                    "kind": kind,
                    "label": require_non_empty_str(item.get("label"), f"{p}.label"),
                    "detail": optional_str(item.get("detail"), f"{p}.detail"),
                    "evidence": normalize_evidence(
                        item.get("evidence"), f"{p}.evidence", required=True
                    ),
                    "sources": normalize_sources(item.get("sources"), f"{p}.sources"),
                }
            )

    decisions: list[dict[str, Any]] = []
    if data.get("decisions") is not None:
        if not isinstance(data["decisions"], list):
            raise ValidationError("decisions: expected list")
        seen_ids: set[str] = set()
        for idx, item in enumerate(data["decisions"]):
            p = f"decisions[{idx}]"
            if not isinstance(item, dict):
                raise ValidationError(f"{p}: expected object")
            check_allowed_keys(item, ALLOWED_DECISION_KEYS, p)
            step_id = optional_str(item.get("id"), f"{p}.id") or f"D{idx + 1}"
            if step_id in seen_ids:
                raise ValidationError(f"{p}.id: duplicate decision id {step_id!r}")
            seen_ids.add(step_id)

            rejected: list[dict[str, str]] = []
            if item.get("rejected") is not None:
                if not isinstance(item["rejected"], list):
                    raise ValidationError(f"{p}.rejected: expected list")
                for r_idx, rej in enumerate(item["rejected"]):
                    rp = f"{p}.rejected[{r_idx}]"
                    if not isinstance(rej, dict):
                        raise ValidationError(f"{rp}: expected object")
                    check_allowed_keys(rej, ALLOWED_REJECTED_KEYS, rp)
                    rejected.append(
                        {
                            "option": require_non_empty_str(rej.get("option"), f"{rp}.option"),
                            "whyNot": require_non_empty_str(rej.get("whyNot"), f"{rp}.whyNot"),
                        }
                    )
            decisions.append(
                {
                    "id": step_id,
                    "trigger": optional_str(item.get("trigger"), f"{p}.trigger"),
                    "question": require_non_empty_str(item.get("question"), f"{p}.question"),
                    "decision": require_non_empty_str(item.get("decision"), f"{p}.decision"),
                    "rationale": optional_str(item.get("rationale"), f"{p}.rationale"),
                    "consequence": optional_str(item.get("consequence"), f"{p}.consequence"),
                    "evidence": normalize_evidence(
                        item.get("evidence"), f"{p}.evidence", required=True
                    ),
                    "rejected": rejected,
                    "sources": normalize_sources(item.get("sources"), f"{p}.sources"),
                }
            )

    structures = normalize_structures(data)

    if chapters is None and not decisions and not structures:
        raise ValidationError("root: at least one of non-empty 'decisions' or 'structure' is required")

    fences: list[dict[str, Any]] = []
    if data.get("fences") is not None:
        if not isinstance(data["fences"], list):
            raise ValidationError("fences: expected list")
        for idx, item in enumerate(data["fences"]):
            p = f"fences[{idx}]"
            if not isinstance(item, dict):
                raise ValidationError(f"{p}: expected object")
            check_allowed_keys(item, ALLOWED_FENCE_KEYS, p)
            fences.append(
                {
                    "invariant": require_non_empty_str(item.get("invariant"), f"{p}.invariant"),
                    "why": require_non_empty_str(item.get("why"), f"{p}.why"),
                    "revisitWhen": optional_str(item.get("revisitWhen"), f"{p}.revisitWhen"),
                    "evidence": normalize_evidence(
                        item.get("evidence"), f"{p}.evidence", required=True
                    ),
                    "sources": normalize_sources(item.get("sources"), f"{p}.sources"),
                }
            )

    unknowns: list[dict[str, str | None]] = []
    if data.get("unknowns") is not None:
        if not isinstance(data["unknowns"], list):
            raise ValidationError("unknowns: expected list")
        for idx, item in enumerate(data["unknowns"]):
            p = f"unknowns[{idx}]"
            if isinstance(item, str):
                unknowns.append({"item": require_non_empty_str(item, p), "ask": None})
            elif isinstance(item, dict):
                check_allowed_keys(item, ALLOWED_UNKNOWN_KEYS, p)
                unknowns.append(
                    {
                        "item": require_non_empty_str(item.get("item"), f"{p}.item"),
                        "ask": optional_str(item.get("ask"), f"{p}.ask"),
                    }
                )
            else:
                raise ValidationError(f"{p}: expected string or object")

    links: list[dict[str, str]] = []
    if data.get("links") is not None:
        if not isinstance(data["links"], list):
            raise ValidationError("links: expected list")
        for idx, item in enumerate(data["links"]):
            p = f"links[{idx}]"
            if not isinstance(item, dict):
                raise ValidationError(f"{p}: expected object")
            check_allowed_keys(item, ALLOWED_LINK_KEYS, p)
            label = require_non_empty_str(item.get("label"), f"{p}.label")
            url = require_non_empty_str(item.get("url"), f"{p}.url")
            parsed = urlsplit(url)
            if parsed.scheme != "https" or not parsed.netloc or not parsed.hostname:
                raise ValidationError(
                    f"{p}.url: valid https:// URL with host is required (got {url!r})"
                )
            links.append({"label": label, "url": url})

    result = {
        "title": title,
        "tags": tags,
        "summary": summary,
        "baseline": baseline,
        "forces": forces,
        "decisions": decisions,
        "structures": structures,
        "fences": fences,
        "unknowns": unknowns,
        "links": links,
    }
    if chapters is not None:
        result["chapters"] = chapters
    return result


def render_baseline_and_forces(
    baseline: dict[str, Any] | None, forces: list[dict[str, Any]]
) -> str:
    if not baseline and not forces:
        return ""
    parts: list[str] = ["  <section>", "    <h2>出発点と制約</h2>"]

    if baseline:
        parts.append('    <div class="baseline-card">')
        parts.append('      <div class="card-meta">')
        parts.append('        <span class="eyebrow">素朴な出発点</span>')
        parts.append(f'        {badge_html(baseline["evidence"])}')
        parts.append("      </div>")
        parts.append(f'      <h3>{format_inline(baseline["title"])}</h3>')
        parts.append(f'      <p>{format_inline(baseline["description"])}</p>')
        src = sources_html(baseline["sources"])
        if src:
            parts.append(f"      {src}")
        parts.append("    </div>")

    if forces:
        tech = [f for f in forces if f["kind"] == "technical"]
        hist = [f for f in forces if f["kind"] == "historical"]
        parts.append('    <div class="forces-grid">')
        for kind, heading, items in (
            ("technical", "技術・要件の制約", tech),
            ("historical", "当時の外的制約（経路依存）", hist),
        ):
            if not items:
                continue
            parts.append(f'      <div class="force-col {kind}">')
            parts.append(f'        <p class="force-col-title">{heading}</p>')
            parts.append('        <ul class="force-list">')
            for item in items:
                parts.append('          <li class="force-item">')
                parts.append('            <div class="force-head">')
                parts.append(f'              <strong>{format_inline(item["label"])}</strong>')
                parts.append(f'              {badge_html(item["evidence"])}')
                parts.append("            </div>")
                if item["detail"]:
                    parts.append(
                        f'            <p class="force-detail">{format_inline(item["detail"])}</p>'
                    )
                src = sources_html(item["sources"])
                if src:
                    parts.append(f"            {src}")
                parts.append("          </li>")
            parts.append("        </ul>")
            parts.append("      </div>")
        parts.append("    </div>")

    parts.append("  </section>")
    return "\n".join(parts)


def render_decisions(decisions: list[dict[str, Any]]) -> str:
    if not decisions:
        return ""
    parts: list[str] = ["  <section>", "    <h2>意思決定の連鎖</h2>"]

    if len(decisions) >= 2:
        nav_items: list[str] = []
        for idx, d in enumerate(decisions):
            anchor = f"decision-{idx + 1}"
            if idx > 0:
                nav_items.append('<span class="spine-sep" aria-hidden="true">→</span>')
            nav_items.append(
                f'<a href="#{anchor}">{html.escape(d["id"], quote=True)}</a>'
            )
        parts.append(f'    <nav class="spine-nav" aria-label="意思決定の順序">{"".join(nav_items)}</nav>')

    parts.append('    <div class="chain">')
    for idx, d in enumerate(decisions):
        anchor = f"decision-{idx + 1}"
        if idx > 0 or d["trigger"]:
            trigger_html = (
                f'<span class="connector-label">{format_inline(d["trigger"])}</span>'
                if d["trigger"]
                else ""
            )
            parts.append(f'      <div class="connector">{trigger_html}</div>')

        parts.append(f'      <div class="decision-card" id="{anchor}">')
        parts.append('        <div class="card-meta">')
        parts.append(f'          <span class="step-id">{html.escape(d["id"], quote=True)}</span>')
        parts.append(f'          {badge_html(d["evidence"])}')
        parts.append("        </div>")
        parts.append(f'        <h3>{format_inline(d["question"])}</h3>')

        parts.append('        <div class="decision-box">')
        parts.append('          <span class="box-label">選んだ手</span>')
        parts.append(f'          <p class="decision-text">{format_inline(d["decision"])}</p>')
        parts.append("        </div>")

        if d["rationale"]:
            parts.append(f'        <p>{format_inline(d["rationale"])}</p>')

        if d["consequence"]:
            parts.append('        <div class="consequence-box">')
            parts.append('          <span class="box-label">引き受けた副作用・次の壁</span>')
            parts.append(f'          <p>{format_inline(d["consequence"])}</p>')
            parts.append("        </div>")

        if d["rejected"]:
            count = len(d["rejected"])
            parts.append('        <details class="fold">')
            parts.append(f"          <summary>選ばなかった案（{count}件）</summary>")
            parts.append('          <ul class="rejected-list">')
            for rej in d["rejected"]:
                parts.append('            <li class="rejected-item">')
                parts.append(
                    f'              <p class="rejected-option">{format_inline(rej["option"])}</p>'
                )
                parts.append(
                    f'              <p class="rejected-why">{format_inline(rej["whyNot"])}</p>'
                )
                parts.append("            </li>")
            parts.append("          </ul>")
            parts.append("        </details>")

        src = sources_html(d["sources"])
        if src:
            parts.append(f"        {src}")
        parts.append("      </div>")

    parts.append("    </div>")
    parts.append("  </section>")
    return "\n".join(parts)


def render_structures(structures: list[dict[str, Any]]) -> str:
    if not structures:
        return ""
    sections: list[str] = []
    for struct in structures:
        parts: list[str] = ["  <section>", f'    <h2>{format_inline(struct["title"])}</h2>']
        is_sequential = struct["kind"] == "flow"
        groups = struct["groups"]
        for g_idx, group in enumerate(groups):
            in_group = bool(group["label"])
            if in_group:
                parts.append('    <div class="struct-group">')
                parts.append(
                    f'      <p class="struct-group-label">{format_inline(group["label"])}</p>'
                )
            chain_cls = "chain" if is_sequential else "chain chain-spaced"
            parts.append(f'      <div class="{chain_cls}">')
            nodes = group["nodes"]
            trailing_edge: str | None = None
            for idx, node in enumerate(nodes):
                classes = ["flow-node"]
                if node["state"]:
                    classes.append("is-state")
                if node["tone"] is not None:
                    classes.append(f'tone-{node["tone"]}')
                parts.append(f'        <div class="{" ".join(classes)}">')
                parts.append('          <div class="node-head">')
                parts.append(f'            <span class="num">{html.escape(node["id"], quote=True)}</span>')
                if node["actor"]:
                    tone_cls = f' tone-{node["tone"]}' if node["tone"] is not None else " tone-1"
                    parts.append(
                        f'            <span class="actor-chip{tone_cls}">{format_inline(node["actor"])}</span>'
                    )
                if node["evidence"]:
                    parts.append(f'            {badge_html(node["evidence"])}')
                parts.append("          </div>")
                parts.append(f'          <h3>{format_inline(node["title"])}</h3>')
                if node["detail"]:
                    parts.append(f'          <p>{format_inline(node["detail"])}</p>')
                if node["why"]:
                    parts.append(
                        f'          <p class="node-why"><strong>設計理由:</strong> {format_inline(node["why"])}</p>'
                    )
                if node["note"]:
                    parts.append(
                        f'          <p class="node-note"><strong>例外・補足:</strong> {format_inline(node["note"])}</p>'
                    )
                src = sources_html(node["sources"])
                if src:
                    parts.append(f"          {src}")
                parts.append("        </div>")
                is_last_in_group = idx == len(nodes) - 1
                if not is_last_in_group:
                    if is_sequential or node["edge"]:
                        edge_html = (
                            f'<span class="connector-label">{format_inline(node["edge"])}</span>'
                            if node["edge"]
                            else ""
                        )
                        parts.append(f'        <div class="connector">{edge_html}</div>')
                elif node["edge"]:
                    trailing_edge = node["edge"]
            parts.append("      </div>")
            if in_group:
                parts.append("    </div>")
            if trailing_edge or (is_sequential and g_idx < len(groups) - 1):
                edge_html = (
                    f'<span class="connector-label">{format_inline(trailing_edge)}</span>'
                    if trailing_edge
                    else ""
                )
                parts.append(f'    <div class="connector">{edge_html}</div>')
        parts.append("  </section>")
        sections.append("\n".join(parts))
    return "\n\n".join(sections)


def render_fences(fences: list[dict[str, Any]]) -> str:
    if not fences:
        return ""
    parts: list[str] = [
        "  <section>",
        "    <h2>触る前に知るべき前提（見直し条件）</h2>",
        '    <div class="fence-list">',
    ]
    for fence in fences:
        parts.append('      <div class="fence-card">')
        parts.append('        <div class="card-meta">')
        parts.append(f'          <h3>{format_inline(fence["invariant"])}</h3>')
        parts.append(f'          {badge_html(fence["evidence"])}')
        parts.append("        </div>")
        parts.append(f'        <p>{format_inline(fence["why"])}</p>')
        if fence["revisitWhen"]:
            parts.append(
                f'        <p class="revisit"><strong>見直せる条件:</strong> {format_inline(fence["revisitWhen"])}</p>'
            )
        src = sources_html(fence["sources"])
        if src:
            parts.append(f"        {src}")
        parts.append("      </div>")
    parts.append("    </div>")
    parts.append("  </section>")
    return "\n".join(parts)


def render_unknowns(unknowns: list[dict[str, str | None]]) -> str:
    if not unknowns:
        return ""
    parts: list[str] = [
        "  <section>",
        "    <h2>未確認・当事者に確認すべきこと</h2>",
        '    <ul class="unknown-list">',
    ]
    for u in unknowns:
        parts.append('      <li class="unknown-item">')
        parts.append(f'        <p>{format_inline(u["item"] or "")}</p>')
        if u["ask"]:
            parts.append(f'        <p class="unknown-ask">確認先: {format_inline(u["ask"])}</p>')
        parts.append("      </li>")
    parts.append("    </ul>")
    parts.append("  </section>")
    return "\n".join(parts)


def render_links(links: list[dict[str, str]]) -> str:
    if not links:
        return ""
    parts: list[str] = ["  <section>", "    <h2>参照リンク</h2>", '    <ul class="links">']
    for link in links:
        url = html.escape(link["url"], quote=True)
        label = html.escape(link["label"], quote=True)
        parts.append(
            f'      <li><a href="{url}" target="_blank" rel="noopener noreferrer">{label}</a></li>'
        )
    parts.append("    </ul>")
    parts.append("  </section>")
    return "\n".join(parts)


def render_paper_block(block: dict[str, Any]) -> str:
    kind = block["type"]
    title = format_inline(block["title"]) if block["title"] else ""
    heading = f"<h3>{title}</h3>" if title and kind in {"paragraph", "equation"} else ""
    if kind == "paragraph":
        content = f'<p>{format_inline(block["text"])}</p>'
    elif kind == "equation":
        lines = "".join(f"<div>{html.escape(line)}</div>" for line in block["lines"])
        content = f'<div class="paper-equation">{lines}</div>'
    elif kind == "table":
        headers = "".join(f'<th scope="col">{format_inline(cell)}</th>' for cell in block["columns"])
        rows = "".join(
            "<tr>"
            + "".join(f"<td>{'<br>'.join(map(format_inline, cell.splitlines()))}</td>" for cell in row)
            + "</tr>"
            for row in block["rows"]
        )
        region_label = html.escape(block["title"], quote=True)
        content = (
            f'<div class="paper-table-scroll" tabindex="0" role="region" aria-label="{region_label}">'
            f'<table class="paper-table"><caption>{title}</caption>'
            f"<thead><tr>{headers}</tr></thead><tbody>{rows}</tbody></table></div>"
        )
    else:
        alt = html.escape(block["alt"], quote=True)
        content = (
            f'<figure class="paper-figure"><img src="data:image/png;base64,{block["pngBase64"]}" '
            f'alt="{alt}"><figcaption>{title}</figcaption></figure>'
        )
    label = "解説者の概算・計算" if block["calculation"] else {
        "confirmed": "原文の記述",
        "inferred": "解説者の推定・評価",
    }.get(block["evidence"])
    evidence = badge_html(block["evidence"], label_override=label)
    sources = sources_html(block["sources"])
    return (
        f'<div class="paper-block">{heading}{content}'
        f'<div class="paper-evidence">{evidence}{sources}</div></div>'
    )


def render_chapters(chapters: list[dict[str, Any]]) -> list[str]:
    toc = []
    sections = []
    for index, chapter in enumerate(chapters, start=1):
        anchor = f"chapter-{index}"
        title = format_inline(chapter["title"])
        toc.append(f'<li><a href="#{anchor}">{title}</a></li>')
        blocks = "\n".join(render_paper_block(block) for block in chapter["blocks"])
        sections.append(
            f'<section id="{anchor}" class="paper-chapter">'
            f"<h2>{title}</h2>\n{blocks}\n</section>"
        )
    navigation = '<nav class="paper-toc" aria-label="章の目次"><h2>目次</h2><ol>'
    return [navigation + "\n".join(toc) + "</ol></nav>", *sections]


def check_homeport_guards(rendered_html: str) -> None:
    if PAGE_MAX_WIDTH.search(rendered_html):
        raise ValidationError(
            "Homeport HTML guard failed: page-level max-width detected in CSS"
        )
    visible_text = re.sub(
        r"<style.*?</style>|<script.*?</script>", "", rendered_html, flags=re.DOTALL
    )
    match = HTML_CHOICES.search(visible_text)
    if match:
        word = match.group(0)
        raise ValidationError(
            f"Homeport HTML guard failed: forbidden choice wording {word!r} found in text. "
            "Replace '選択肢' with '候補' or '検討案', and keep user questions out of HTML artifacts."
        )


def render_document(data: Any) -> str:
    doc = validate_and_normalize(data)

    tag_items: list[str] = []
    for idx, tag in enumerate(doc["tags"]):
        cls = ' class="kind"' if idx == 0 else ""
        tag_items.append(f"    <li{cls}>{html.escape(tag, quote=True)}</li>")

    body_sections = [
        render_baseline_and_forces(doc["baseline"], doc["forces"]),
        render_decisions(doc["decisions"]),
        render_structures(doc["structures"]),
        render_fences(doc["fences"]),
        render_unknowns(doc["unknowns"]),
        render_links(doc["links"]),
    ]
    css = CSS
    if "chapters" in doc:
        body_sections = [*render_chapters(doc["chapters"]), render_links(doc["links"])]
        css += PAPER_CSS
    joined_sections = "\n\n".join(s for s in body_sections if s)

    rendered = "\n".join(
        [
            "<!doctype html>",
            '<html lang="ja">',
            "<head>",
            '<meta charset="utf-8">',
            '<meta name="viewport" content="width=device-width, initial-scale=1">',
            f'<title>{html.escape(doc["title"], quote=True)}</title>',
            "<style>",
            css,
            "</style>",
            "</head>",
            "<body>",
            "<main>",
            '  <ul class="tags">',
            *tag_items,
            "  </ul>",
            f'  <h1>{format_inline(doc["title"])}</h1>',
            f'  <p class="summary-box">{format_inline(doc["summary"])}</p>',
            "",
            joined_sections,
            "</main>",
            "</body>",
            "</html>",
            "",
        ]
    )
    check_homeport_guards(rendered)
    return rendered


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Render a my-explain JSON specification into a Homeport-compliant HTML artifact."
    )
    parser.add_argument(
        "input",
        nargs="?",
        help="Input JSON path, or '-' to read from stdin.",
    )
    parser.add_argument(
        "output",
        nargs="?",
        help="Output HTML file path (omit when using --check or --schema).",
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="Validate JSON and Homeport HTML guards without writing output.",
    )
    parser.add_argument(
        "--schema",
        action="store_true",
        help="Print a compact JSON schema example and exit.",
    )
    return parser.parse_args(argv)


def encode_utf8(rendered: str) -> bytes:
    try:
        return rendered.encode("utf-8")
    except UnicodeEncodeError as error:
        raise ValidationError(f"rendered HTML contains non-UTF-8 characters: {error}") from error


def write_html_safely(out_path: Path, payload: bytes) -> None:
    if out_path.is_symlink():
        raise OSError(f"refusing to write through symlink: {out_path}")
    parent = out_path.parent
    if parent.is_symlink():
        raise OSError(f"refusing to write into symlink directory: {parent}")
    parent.mkdir(parents=True, exist_ok=True)
    if parent.is_symlink():
        raise OSError(f"refusing to write into symlink directory: {parent}")
    flags = os.O_WRONLY | os.O_CREAT | os.O_TRUNC | getattr(os, "O_NOFOLLOW", 0)
    fd = os.open(out_path, flags, 0o644)
    try:
        handle = os.fdopen(fd, "wb")
    except BaseException:
        os.close(fd)
        raise
    with handle:
        handle.write(payload)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv if argv is not None else sys.argv[1:])

    if args.schema:
        print(json.dumps(SCHEMA_EXAMPLE, ensure_ascii=False, indent=2))
        return 0

    if not args.input:
        print("render_html.py: input JSON path (or '-') is required", file=sys.stderr)
        return 2

    if not args.check and not args.output:
        print("render_html.py: output HTML path is required unless --check is set", file=sys.stderr)
        return 2

    try:
        raw_text = (
            sys.stdin.read()
            if args.input == "-"
            else Path(args.input).read_text(encoding="utf-8")
        )
        data = json.loads(raw_text)
        rendered = render_document(data)
        encoded = encode_utf8(rendered)
    except OSError as error:
        print(f"render_html.py: failed to read {args.input}: {error}", file=sys.stderr)
        return 1
    except json.JSONDecodeError as error:
        print(f"render_html.py: invalid JSON: {error}", file=sys.stderr)
        return 1
    except ValidationError as error:
        print(f"render_html.py: validation error: {error}", file=sys.stderr)
        return 1

    if args.check:
        print("render_html.py: OK")
        return 0

    out_path = Path(args.output)
    try:
        write_html_safely(out_path, encoded)
    except OSError as error:
        print(f"render_html.py: failed to write {out_path}: {error}", file=sys.stderr)
        return 1
    print(f"render_html.py: wrote {out_path} ({len(encoded)} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
