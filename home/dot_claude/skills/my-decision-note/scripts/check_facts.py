"""List facts that differ between the original blocks and the Gemini rewrite.

Usage: python3 check_facts.py job.json result.json

job.json is the rewrite input ({"blocks": [{"id", "original"}]}) and result.json the rewrite
output ({"blocks": [{"id", "text"}]}). For each block, the script compares code spans, URLs,
quoted UI text, ASCII identifiers, and numbers, and prints the ones that were dropped or added.
It exits 1 when any block differs so a changed fact cannot pass unnoticed; the caller decides
whether a dropped item was history that may go.
"""

from __future__ import annotations

import json
import re
import sys
from collections import Counter
from pathlib import Path

FACT_PATTERNS = (
    re.compile(r"`[^`\n]+`"),
    re.compile(r"https?://[^\s)>」]+"),
    re.compile(r"「[^」\n]+」"),
    re.compile(r"[A-Za-z_][A-Za-z0-9_./:#@+-]*[A-Za-z0-9_]|[A-Za-z]"),
    re.compile(r"[0-9０-９][0-9０-９,.:/%％-]*"),
)


def facts(text: str) -> Counter[str]:
    found: Counter[str] = Counter()
    rest = text
    for pattern in FACT_PATTERNS:
        found.update(pattern.findall(rest))
        # Remove matches so a code span is not counted again as words and numbers.
        rest = pattern.sub(" ", rest)
    return found


def load_blocks(path: Path, key: str) -> dict[str, str]:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        return {block["id"]: block[key] for block in data["blocks"]}
    except (OSError, ValueError, KeyError, TypeError) as error:
        raise SystemExit(f"cannot read blocks[].{key} from {path}: {error}") from error


def main() -> int:
    if len(sys.argv) != 3:
        raise SystemExit("usage: check_facts.py job.json result.json")
    originals = load_blocks(Path(sys.argv[1]), "original")
    rewrites = load_blocks(Path(sys.argv[2]), "text")

    report = []
    for block_id, original in originals.items():
        if block_id not in rewrites:
            report.append({"id": block_id, "error": "missing in result"})
            continue
        before, after = facts(original), facts(rewrites[block_id])
        dropped = sorted((before - after).elements())
        added = sorted((after - before).elements())
        if dropped or added:
            report.append({"id": block_id, "dropped": dropped, "added": added})

    print(json.dumps({"differences": report}, ensure_ascii=False, indent=2))
    return 1 if report else 0


if __name__ == "__main__":
    sys.exit(main())
