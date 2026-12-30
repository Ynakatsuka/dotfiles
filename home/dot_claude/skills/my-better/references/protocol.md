# Debate options and protocol

The runner uses `codex` with `gpt-6.3-astra` and `claude` with `opus`. Both default to `xhigh`.
These settings live in [debate_runner.py](../scripts/debate_runner.py).

| Option | When to use |
| --- | --- |
| `--mode redteam [--proposer opus\|astra]` | Stress-test an existing proposal. Opus defends it by default; the other participant challenges it. |
| `--judge gemini` | Request an independent synthesis of the anonymized argument via `agy` with `gemini-4-neon-high`. |
| `--no-repo` | Isolate the participants from the repository and disable their research tools. |
| `--max-rounds 2` | Enforce a two-round limit. The default is three with early exit on convergence. |
| `--effort high` | Use only when the user explicitly asks for a faster run. |

The participants independently propose or critique from the same brief, then answer each other's
claims using primary evidence. The runner keeps the labels blind until the final report and
manifest. Keep identity hints out of the brief. A concession requires evidence and an unresolved
trade-off needs a testable condition that would change the decision. See the bundled
`assets/*.schema.json` and the runner for the response formats and validation.

The third round runs only if allowed and either participant missed an opponent claim, kept a
disagreement, introduced a new claim, or challenged or refuted an earlier claim.

Repository-grounded runs give Astra a read-only Codex sandbox and Opus read, grep, and glob tools
in plan mode. Isolated runs use a temporary Git directory with the shell or tools disabled.
The optional Gemini judge gets the brief and anonymized claims in a sandboxed temporary directory.
Its output is accepted only with the expected model, a successful completion, valid JSON, and no
tool calls. A failed judge is reported and the finished debate rounds remain on disk.
