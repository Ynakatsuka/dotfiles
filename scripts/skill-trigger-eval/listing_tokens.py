#!/usr/bin/env python3
"""Measure how many input tokens the skill list adds to the first request of each CLI.

Usage: listing_tokens.py --skills DIR [--provider claude agy codex] [--drafts draft.json ...] [--codex-names-only]
Compares a repository without skills, with the skills as they are, and with each draft.
"""

import argparse
import json
import subprocess
import tempfile
from pathlib import Path

from run import MODELS, command, prepare


def input_tokens(provider: str, skills: Path | None, descriptions: dict, codex_names_only: bool) -> int:
    with tempfile.TemporaryDirectory(prefix="skill-trigger-") as tmp:
        repo = Path(tmp) / "app"
        repo.mkdir()
        subprocess.run(["git", "init", "-q"], cwd=repo, check=True)
        env = prepare(provider, Path(tmp), repo, skills, descriptions)
        done = subprocess.run(command(provider, "OK とだけ答えてください。", codex_names_only), cwd=repo, env=env,
                              check=True, capture_output=True, text=True, stdin=subprocess.DEVNULL)  # fmt: skip
    last = json.loads(done.stdout.strip().splitlines()[-1])
    if provider == "claude":
        keys = ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens")
        return sum(last["usage"][k] for k in keys)
    return (last["result"] if provider == "agy" else last)["usage"]["input_tokens"]


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--skills", type=Path, required=True)
    parser.add_argument("--provider", nargs="+", choices=MODELS, default=["claude"])
    parser.add_argument("--drafts", type=Path, nargs="*", default=[])
    parser.add_argument("--codex-names-only", action="store_true", help="hide the descriptions from Codex, its default")
    args = parser.parse_args()
    drafts = [("as they are", {}), *((p.stem, json.loads(p.read_text())) for p in args.drafts)]
    for provider in args.provider:
        base = input_tokens(provider, None, {}, args.codex_names_only)
        print(json.dumps({"provider": provider, "without skills": base}), flush=True)
        for name, draft in drafts:
            added = input_tokens(provider, args.skills, draft, args.codex_names_only) - base
            print(json.dumps({"provider": provider, name: added}, ensure_ascii=False), flush=True)


if __name__ == "__main__":
    main()
