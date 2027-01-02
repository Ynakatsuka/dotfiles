"""List facts that differ between the original blocks and the Gemini rewrite.

Usage: python3 check_facts.py [--glossary path.json] job.json result.json

job.json is the rewrite input ({"blocks": [{"id", "original"}], optional "glossary": [...]}) and
result.json the rewrite output ({"blocks": [{"id", "text"}]}). For each block, the script compares
code spans, URLs, quoted UI text, optional glossary terms, ASCII identifiers, and signed/interval/
ratio numbers, and prints the ones that were dropped or added. It exits 1 when any block differs so
a changed fact cannot pass unnoticed; the caller decides whether a dropped item was history that may
go.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from collections import Counter
from pathlib import Path
from typing import Any

ASCII_WORD_RE = re.compile(r"[A-Za-z0-9_]")

PROTECTED_PATTERNS = (
    re.compile(r"`[^`\n]+`"),
    re.compile(r"https?://[^\s)>」]+"),
    re.compile(r"「[^」\n]+」"),
)

INTERVAL_PATTERN = re.compile(
    r"(?:[+−＋－-](?=[0-9０-９]))?[0-9０-９][0-9０-９,.:/%％−-]*\s*±\s*[0-9０-９][0-9０-９,.:/%％−-]*"
)
INTERVAL_SEP_RE = re.compile(r"\s*±\s*")

TOKEN_PATTERNS = (
    re.compile(r"[A-Za-z_][A-Za-z0-9_./:#@+-]*[A-Za-z0-9_]|[A-Za-z]"),
    re.compile(r"[±×]"),
    re.compile(r"(?:[+−＋－-](?=[0-9０-９]))?[0-9０-９][0-9０-９,.:/%％−-]*"),
)


def parse_glossary_terms(
    raw: Any, source: Path, *, required: bool = False
) -> list[str]:
    if isinstance(raw, dict):
        if "glossary" in raw:
            raw = raw["glossary"]
            required = True
        elif isinstance(raw.get("note"), dict) and "glossary" in raw["note"]:
            raw = raw["note"]["glossary"]
            required = True
        elif required:
            raise SystemExit(
                f"cannot read glossary from {source}: missing 'glossary' key"
            )
        else:
            return []
    if raw is None:
        if required:
            raise SystemExit(f"cannot read glossary from {source}: expected a list")
        return []
    if not isinstance(raw, list):
        raise SystemExit(f"cannot read glossary from {source}: expected a list")

    terms: list[str] = []
    for index, entry in enumerate(raw):
        if isinstance(entry, str):
            term = entry.strip()
        elif isinstance(entry, dict) and isinstance(entry.get("term"), str):
            term = entry["term"].strip()
        else:
            raise SystemExit(
                f"cannot read glossary[{index}] from {source}: expected string or {{term}}"
            )
        if not term:
            raise SystemExit(
                f"cannot read glossary[{index}] from {source}: term must not be empty"
            )
        terms.append(term)
    return terms


def compile_glossary_pattern(terms: list[str]) -> re.Pattern[str] | None:
    unique = sorted(set(terms), key=lambda item: (-len(item), item))
    if not unique:
        return None
    parts: list[str] = []
    for term in unique:
        escaped = re.escape(term)
        prefix = r"(?<![A-Za-z0-9_])" if ASCII_WORD_RE.match(term[0]) else ""
        suffix = r"(?![A-Za-z0-9_])" if ASCII_WORD_RE.match(term[-1]) else ""
        parts.append(f"{prefix}{escaped}{suffix}")
    return re.compile("|".join(parts))


def facts(text: str, glossary_pattern: re.Pattern[str] | None = None) -> Counter[str]:
    found: Counter[str] = Counter()
    rest = text
    prefix_patterns: tuple[re.Pattern[str], ...] = (
        (*PROTECTED_PATTERNS, glossary_pattern)
        if glossary_pattern is not None
        else PROTECTED_PATTERNS
    )
    for pattern in prefix_patterns:
        found.update(pattern.findall(rest))
        # Remove matches so a code span or glossary term is not split again.
        rest = pattern.sub(" ", rest)
    # Match paired value ± margin expressions as one canonical token so swapped
    # margins across two intervals in the same block are still caught.
    for match in INTERVAL_PATTERN.findall(rest):
        found[INTERVAL_SEP_RE.sub("±", match)] += 1
    rest = INTERVAL_PATTERN.sub(" ", rest)
    for pattern in TOKEN_PATTERNS:
        found.update(pattern.findall(rest))
        rest = pattern.sub(" ", rest)
    return found


def load_json(path: Path) -> Any:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        raise SystemExit(f"cannot read JSON from {path}: {error}") from error


def load_blocks(data: Any, path: Path, key: str) -> dict[str, str]:
    try:
        return {block["id"]: block[key] for block in data["blocks"]}
    except (KeyError, TypeError) as error:
        raise SystemExit(f"cannot read blocks[].{key} from {path}: {error}") from error


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Compare preserved facts between job.json and result.json."
    )
    parser.add_argument("job", type=Path, help="Rewrite input JSON with blocks[].original")
    parser.add_argument("result", type=Path, help="Rewrite output JSON with blocks[].text")
    parser.add_argument(
        "--glossary",
        type=Path,
        default=None,
        help="Optional JSON file containing glossary terms (list, {glossary}, or {note: {glossary}})",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    job_data = load_json(args.job)
    result_data = load_json(args.result)
    originals = load_blocks(job_data, args.job, "original")
    rewrites = load_blocks(result_data, args.result, "text")

    terms = parse_glossary_terms(job_data, args.job, required=False)
    if args.glossary is not None:
        terms.extend(
            parse_glossary_terms(load_json(args.glossary), args.glossary, required=True)
        )
    glossary_pattern = compile_glossary_pattern(terms)

    report = []
    for block_id, original in originals.items():
        if block_id not in rewrites:
            report.append({"id": block_id, "error": "missing in result"})
            continue
        before = facts(original, glossary_pattern)
        after = facts(rewrites[block_id], glossary_pattern)
        dropped = sorted((before - after).elements())
        added = sorted((after - before).elements())
        if dropped or added:
            report.append({"id": block_id, "dropped": dropped, "added": added})

    print(json.dumps({"differences": report}, ensure_ascii=False, indent=2))
    return 1 if report else 0


if __name__ == "__main__":
    sys.exit(main())
