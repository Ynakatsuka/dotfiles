#!/usr/bin/env bash
# Repository-wide regression guardrails derived from past bugs and regressions.
# Each custom rule also runs a positive and negative self-test on temporary
# fixtures so the guardrail cannot silently stop firing as the repo evolves.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-guardrails.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

# --- Python-backed static, template, and syntax guardrails + self-tests -------
python3 -B - "$REPO_ROOT" "$TMP_DIR" <<'PY'
import ast
import json
import os
import pathlib
import re
import shlex
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET

if sys.version_info < (3, 11):
    sys.exit(
        f"test-repo-guardrails: Python 3.11+ is required for tomllib "
        f"(found {sys.version.split()[0]})"
    )
import tomllib

repo_root = pathlib.Path(sys.argv[1])
tmp_dir = pathlib.Path(sys.argv[2])
failures = []


def fail(msg):
    failures.append(msg)


# ---------------------------------------------------------------------------
# G-01: Bash 3.2 compatibility (macOS ships /bin/bash 3.2)
# ---------------------------------------------------------------------------
BASH4_PATTERNS = (
    (re.compile(r"(?<![A-Za-z0-9_/-])\b(mapfile|readarray)\b"), "mapfile/readarray"),
    (
        re.compile(r"(?<![A-Za-z0-9_/-])\b(?:declare|local|typeset)\s+-[a-zA-Z]*[An]\b"),
        "declare/local -A or -n",
    ),
    (
        re.compile(r"\$\{[A-Za-z_][A-Za-z0-9_]*(?:\^\^|,,|\^|,)\}"),
        "Bash 4+ case-modification expansion",
    ),
    (
        re.compile(r"\$\{[A-Za-z_][A-Za-z0-9_]*\[-[0-9]+\]\}"),
        "Bash 4+ negative array index",
    ),
    (re.compile(r"(?:^|[^|])\|&"), "Bash 4+ |& pipe redirect"),
    (re.compile(r"&>>"), "Bash 4+ &>> append redirect"),
)


def strip_shell_quotes_and_comments(line, *, strip_double=False):
    out = []
    in_single = False
    in_double = False
    escaped = False
    i = 0
    while i < len(line):
        ch = line[i]
        if escaped:
            if not in_single and not (strip_double and in_double):
                out.append(ch)
            escaped = False
            i += 1
            continue
        if ch == "\\" and not in_single:
            escaped = True
            if not (strip_double and in_double):
                out.append(ch)
            i += 1
            continue
        if ch == "'" and not in_double:
            in_single = not in_single
            out.append(" ")
            i += 1
            continue
        if ch == '"' and not in_single:
            in_double = not in_double
            out.append(" " if strip_double else ch)
            i += 1
            continue
        if ch == "#" and not in_single and not in_double:
            if i == 0 or line[i - 1].isspace() or line[i - 1] in ";|&(":
                break
        if not in_single and not (strip_double and in_double):
            out.append(ch)
        i += 1
    return "".join(out)


def find_heredoc_delimiter(raw):
    # Strip comments, quoted strings, and $((...)) arithmetic so `1 << bits` or
    # `# <<EOF` never starts a fake heredoc.
    unquoted = strip_shell_quotes_and_comments(raw, strip_double=True)
    # Remove $((...)) arithmetic expressions (iteratively for simple nesting).
    prev = None
    scan = unquoted
    while prev != scan:
        prev = scan
        scan = re.sub(r"\$\(\([^()]*\)\)", " ", scan)
    # Also remove ((...)) standalone arithmetic commands.
    scan = re.sub(r"\(\([^()]*\)\)", " ", scan)
    # Re-scan raw only at the matching operator position so quoted delimiters like <<'EOF' work.
    if not re.search(r"(?<![<])<<-?(?!<)", scan):
        return None
    # Strip comments only (keep delimiter quotes for <<'EOF' / <<"EOF") and arithmetic.
    code_only = strip_shell_quotes_and_comments(raw, strip_double=False)
    prev = None
    while prev != code_only:
        prev = code_only
        code_only = re.sub(r"\$\(\([^()]*\)\)", " ", code_only)
    code_only = re.sub(r"\(\([^()]*\)\)", " ", code_only)
    m = re.search(
        r"(?<![<])<<-?(?!<)\s*(?:'([A-Za-z_][A-Za-z0-9_]*)'|\"([A-Za-z_][A-Za-z0-9_]*)\"|\\?([A-Za-z_][A-Za-z0-9_]*))",
        code_only,
    )
    if not m:
        return None
    return next(g for g in m.groups() if g is not None)


def check_bash32_text(text, label):
    hits = []
    heredoc_end = None
    for lineno, raw in enumerate(text.splitlines(), 1):
        if heredoc_end is not None:
            if raw.strip() == heredoc_end:
                heredoc_end = None
            continue
        cleaned = strip_shell_quotes_and_comments(raw, strip_double=False)
        delim = find_heredoc_delimiter(raw)
        if delim is not None:
            heredoc_end = delim
        for pat, desc in BASH4_PATTERNS:
            if pat.search(cleaned):
                hits.append(f"{label}:{lineno}: {desc}: {raw.strip()}")
    return hits


def iter_cross_platform_bash_files(root):
    scan_dirs = [
        root / "home",
        root / "scripts",
        root / "bootstrap" / "macos",
        root / "bootstrap" / "lib",
    ]
    for base in scan_dirs:
        if not base.exists():
            continue
        for p in sorted(base.rglob("*")):
            if not p.is_file():
                continue
            if p.suffix in {
                ".age",
                ".json",
                ".toml",
                ".md",
                ".py",
                ".mjs",
                ".lua",
                ".html",
                ".zsh",
                ".tmpl",
            }:
                continue
            try:
                first = p.read_text(encoding="utf-8", errors="ignore").splitlines()[0]
            except IndexError:
                continue
            if "zsh" in first:
                continue
            if "bash" in first or p.suffix == ".sh":
                yield p


# Self-test G-01 (including arithmetic << and commented <<EOF regression cases)
assert check_bash32_text('# ${foo,,}\nvar="ok"\n', "selftest-ok") == []
assert len(check_bash32_text('if [[ "${repo,,}" != "x" ]]; then :; fi\n', "selftest-bad")) == 1
assert len(check_bash32_text("declare -A seen=()\n", "selftest-bad2")) == 1
assert len(check_bash32_text("mapfile -t items <file\n", "selftest-bad3")) == 1
assert len(check_bash32_text("mask=$((1 << bits))\ndeclare -A seen=()\n", "selftest-shift")) == 1
assert len(check_bash32_text("# <<EOF\ndeclare -A seen=()\n", "selftest-comment-hd")) == 1

for path in iter_cross_platform_bash_files(repo_root):
    rel = path.relative_to(repo_root)
    for hit in check_bash32_text(path.read_text(encoding="utf-8", errors="ignore"), str(rel)):
        fail(f"[bash32-compat] {hit}")


# ---------------------------------------------------------------------------
# G-02: Chezmoi template rendering + keyless .chezmoiignore coverage
# ---------------------------------------------------------------------------
def chezmoi_target_from_source(rel_home_path):
    parts = []
    for part in rel_home_path.parts:
        name = part
        for prefix in ("encrypted_", "private_", "readonly_", "executable_", "empty_", "exact_"):
            while name.startswith(prefix):
                name = name[len(prefix) :]
        if name.startswith("dot_"):
            name = "." + name[4:]
        if name.endswith(".age"):
            name = name[:-4]
        parts.append(name)
    return "/".join(parts)


def chezmoi_glob_to_regex(pattern):
    # Chezmoi uses doublestar semantics: `*` does not cross `/`; `**/` matches
    # zero or more directories; `**` matches across `/`.
    i = 0
    n = len(pattern)
    out = ["^"]
    while i < n:
        if pattern[i : i + 3] == "**/":
            out.append("(?:.*/)?")
            i += 3
        elif pattern[i : i + 2] == "**":
            out.append(".*")
            i += 2
        elif pattern[i] == "*":
            out.append("[^/]*")
            i += 1
        elif pattern[i] == "?":
            out.append("[^/]")
            i += 1
        else:
            out.append(re.escape(pattern[i]))
            i += 1
    out.append("$")
    return re.compile("".join(out))


def check_keyless_chezmoiignore(ignore_rendered, encrypted_targets):
    compiled = [
        chezmoi_glob_to_regex(line.strip())
        for line in ignore_rendered.splitlines()
        if line.strip() and not line.strip().startswith("#")
    ]
    missing = []
    for target in encrypted_targets:
        if not any(rx.match(target) for rx in compiled):
            missing.append(target)
    return missing


# Self-test G-02 keyless ignore (including directory boundary for single *)
assert check_keyless_chezmoiignore(
    ".ssh/config\n.config/gcloud/config_*\n",
    [".ssh/config", ".config/gcloud/config_ix"],
) == []
assert check_keyless_chezmoiignore(
    ".config/*/local.env\n",
    [".config/a/b/local.env"],
) == [".config/a/b/local.env"]
assert check_keyless_chezmoiignore(
    ".config/**/local.env\n",
    [".config/a/b/local.env"],
) == []
assert check_keyless_chezmoiignore(
    ".ssh/config\n",
    [".ssh/config", ".config/ccv-preview/local.env"],
) == [".config/ccv-preview/local.env"]

chezmoi_cfg = tmp_dir / "chezmoi.toml"
chezmoi_cfg.write_text("", encoding="utf-8")
fake_home = tmp_dir / "fake-home"
fake_home.mkdir()
chezmoi_env = {
    "PATH": os.environ.get("PATH", ""),
    "HOME": str(fake_home),
}


def render_template(source_path):
    return subprocess.run(
        [
            "chezmoi",
            "--config",
            str(chezmoi_cfg),
            "--source",
            str(repo_root),
            "execute-template",
        ],
        input=source_path.read_text(encoding="utf-8"),
        capture_output=True,
        text=True,
        env=chezmoi_env,
    )


ig_res = render_template(repo_root / "home" / ".chezmoiignore")
if ig_res.returncode != 0:
    fail(f"[chezmoi-ignore] failed to render home/.chezmoiignore: {ig_res.stderr.strip()}")
else:
    enc_targets = [
        chezmoi_target_from_source(p.relative_to(repo_root / "home"))
        for p in sorted((repo_root / "home").rglob("encrypted_*.age"))
    ]
    for missing_target in check_keyless_chezmoiignore(ig_res.stdout, enc_targets):
        fail(
            f"[chezmoi-keyless-ignore] encrypted target not ignored on keyless hosts: {missing_target}"
        )


def check_codex_hook_timeouts(rendered_json, label):
    data = json.loads(rendered_json)
    bad = []

    def walk(node):
        if isinstance(node, dict):
            if "timeout" in node:
                val = node["timeout"]
                if not isinstance(val, int) or isinstance(val, bool) or val < 1 or val > 600:
                    bad.append(f"{label}: hook timeout must be seconds (1..600), got {val!r}")
            for v in node.values():
                walk(v)
        elif isinstance(node, list):
            for item in node:
                walk(item)

    walk(data)
    return bad


# Self-test G-03 Codex hook timeout
assert check_codex_hook_timeouts('{"hooks":{"Stop":[{"hooks":[{"timeout":10}]}]}}', "ok") == []
assert len(check_codex_hook_timeouts('{"hooks":{"Stop":[{"hooks":[{"timeout":3000}]}]}}', "ms")) == 1

shellcheck_bin = shutil.which("shellcheck")
uvx_bin = shutil.which("uvx")
if shellcheck_bin:
    shellcheck_cmd = [shellcheck_bin, "--severity=warning", "-"]
elif uvx_bin:
    # Pin shellcheck-py to match .pre-commit-config.yaml (v0.11.0.1-1).
    shellcheck_cmd = [uvx_bin, "--from", "shellcheck-py==0.11.0.1", "shellcheck", "--severity=warning", "-"]
else:
    sys.exit("test-repo-guardrails: either 'shellcheck' or 'uvx' is required on PATH")


def run_shellcheck_text(script_text):
    return subprocess.run(shellcheck_cmd, input=script_text, capture_output=True, text=True)


# Self-test rendered-tmpl ShellCheck (ensures ShellCheck actually runs and flags warnings)
sc_ok = run_shellcheck_text('#!/usr/bin/env bash\nset -euo pipefail\nx="ok"\nprintf "%s\\n" "$x"\n')
assert sc_ok.returncode == 0, f"shellcheck self-test ok failed: {sc_ok.stdout}{sc_ok.stderr}"
sc_bad = run_shellcheck_text('#!/usr/bin/env bash\necho $(echo hi)\n')
assert sc_bad.returncode != 0 and "SC2046" in (sc_bad.stdout + sc_bad.stderr), (
    f"shellcheck self-test failed to catch SC2046: rc={sc_bad.returncode} {sc_bad.stdout}{sc_bad.stderr}"
)

for tmpl in sorted((repo_root / "home").rglob("*.tmpl")):
    if tmpl.name in {".chezmoi.toml.tmpl", "age-command.tmpl"}:
        continue
    rel = str(tmpl.relative_to(repo_root))
    res = render_template(tmpl)
    if res.returncode != 0:
        fail(f"[chezmoi-tmpl] {rel}: render failed: {res.stderr.strip()}")
        continue
    base_name = tmpl.name[:-5]
    out = res.stdout
    if base_name.endswith(".json") and not base_name.startswith("modify_"):
        try:
            json.loads(out)
        except json.JSONDecodeError as exc:
            fail(f"[chezmoi-tmpl] {rel}: invalid rendered JSON: {exc}")
            continue
        if tmpl.name == "hooks.json.tmpl" and "dot_codex" in tmpl.parts:
            for err in check_codex_hook_timeouts(out, rel):
                fail(f"[codex-hooks-timeout] {err}")
    elif base_name.endswith(".toml"):
        try:
            tomllib.loads(out)
        except tomllib.TOMLDecodeError as exc:
            fail(f"[chezmoi-tmpl] {rel}: invalid rendered TOML: {exc}")
    elif base_name.endswith(".plist"):
        try:
            ET.fromstring(out)
        except ET.ParseError as exc:
            fail(f"[chezmoi-tmpl] {rel}: invalid rendered XML plist: {exc}")
    elif base_name.endswith(".sh") or base_name.startswith("modify_"):
        first = out.splitlines()[0] if out.splitlines() else ""
        if "bash" in first or first.startswith("#!/bin/sh"):
            chk = subprocess.run(["bash", "-n"], input=out, capture_output=True, text=True)
            if chk.returncode != 0:
                fail(f"[chezmoi-tmpl] {rel}: bash -n failed: {chk.stderr.strip()}")
                continue
            sc = run_shellcheck_text(out)
            if sc.returncode != 0:
                fail(f"[chezmoi-tmpl-shellcheck] {rel}: shellcheck failed:\n{(sc.stdout + sc.stderr).strip()}")


# ---------------------------------------------------------------------------
# G-04: Codex multi_agent_v2 disable parity
# ---------------------------------------------------------------------------
def check_multi_agent_v2_parity(text, label, *, is_python=False):
    hits = []
    if is_python:
        try:
            tree = ast.parse(text, filename=label)
        except SyntaxError:
            return hits
        for node in ast.walk(tree):
            if isinstance(node, (ast.List, ast.Tuple, ast.Set)):
                str_elems = [
                    elt.value
                    for elt in node.elts
                    if isinstance(elt, ast.Constant) and isinstance(elt.value, str)
                ]
                if "multi_agent" in str_elems and "multi_agent_v2" not in str_elems:
                    # Only flag argument/feature lists (at least 2 items or paired with --disable).
                    if len(str_elems) >= 2 or "--disable" in str_elems:
                        hits.append(f"{label}: disables multi_agent without multi_agent_v2 in feature list")
        return hits

    # Join backslash-continued shell lines into logical commands, stripping comments.
    logical_cmds = []
    buf = []
    for raw in text.splitlines():
        cleaned = strip_shell_quotes_and_comments(raw, strip_double=False).rstrip()
        if not cleaned.strip():
            if buf:
                logical_cmds.append(" ".join(buf))
                buf = []
            continue
        if cleaned.endswith("\\"):
            buf.append(cleaned[:-1].strip())
        else:
            buf.append(cleaned.strip())
            # Keep array assignments `( ... )` grouped across lines.
            joined = " ".join(buf)
            if joined.count("(") > joined.count(")"):
                continue
            logical_cmds.append(joined)
            buf = []
    if buf:
        logical_cmds.append(" ".join(buf))

    for cmd in logical_cmds:
        if re.search(r"--disable(?:=|\s+)multi_agent\b", cmd):
            if not re.search(r"--disable(?:=|\s+)multi_agent_v2\b", cmd):
                hits.append(f"{label}: command disables multi_agent without disabling multi_agent_v2")
    return hits


# Self-test G-04
assert check_multi_agent_v2_parity("codex exec --disable multi_agent --disable multi_agent_v2", "ok") == []
assert check_multi_agent_v2_parity('echo "multi_agent"', "ok-log") == []
assert len(check_multi_agent_v2_parity("codex exec --disable multi_agent --enable multi_agent_v2", "bad-enable")) == 1
assert len(check_multi_agent_v2_parity("codex exec --disable multi_agent # multi_agent_v2", "bad-comment")) == 1
assert len(check_multi_agent_v2_parity("codex exec --disable multi_agent\ncodex exec --disable multi_agent_v2", "bad-split")) == 1
assert check_multi_agent_v2_parity('DISABLED = ("multi_agent", "multi_agent_v2")', "ok-py", is_python=True) == []
assert len(check_multi_agent_v2_parity('DISABLED = ("multi_agent", "other")', "bad-py", is_python=True)) == 1

codex_cfg_text = (repo_root / "home" / "dot_codex" / "private_config.toml.tmpl").read_text(
    encoding="utf-8"
)
if "multi_agent_v2.enabled = true" in codex_cfg_text:
    for p in sorted((repo_root / "home").rglob("*")):
        if not p.is_file() or p.suffix in {".md", ".age", ".json", ".toml", ".html"}:
            continue
        rel = str(p.relative_to(repo_root))
        for err in check_multi_agent_v2_parity(
            p.read_text(encoding="utf-8", errors="ignore"),
            rel,
            is_python=(p.suffix == ".py"),
        ):
            fail(f"[codex-multi-agent-v2] {err}")


# ---------------------------------------------------------------------------
# G-05: modify_ scripts must fail when jq is missing & private CLI settings use private_
# ---------------------------------------------------------------------------
def build_path_without_jq(base_dir):
    # Preserve every executable on PATH except `jq`, so missing-jq tests cannot
    # pass accidentally because another utility (e.g. sed/awk/grep) was absent.
    new_parts = []
    idx = 0
    for entry in os.environ.get("PATH", "").split(os.pathsep):
        if not entry or not os.path.isdir(entry):
            continue
        jq_here = os.path.join(entry, "jq")
        if os.path.exists(jq_here):
            mirror = base_dir / f"path-{idx}"
            mirror.mkdir()
            idx += 1
            for name in os.listdir(entry):
                if name == "jq":
                    continue
                src = os.path.join(entry, name)
                try:
                    os.symlink(src, mirror / name)
                except OSError:
                    pass
            new_parts.append(str(mirror))
        else:
            new_parts.append(entry)
    return os.pathsep.join(new_parts)


no_jq_root = tmp_dir / "no-jq-path"
no_jq_root.mkdir()
with_jq_env = {"PATH": os.environ.get("PATH", ""), "HOME": str(fake_home)}
no_jq_env = {"PATH": build_path_without_jq(no_jq_root), "HOME": str(fake_home)}


def check_modify_requires_jq(script_body, label, counter):
    script_path = tmp_dir / f"modify_check_{counter}.sh"
    script_path.write_text(script_body, encoding="utf-8")
    script_path.chmod(0o700)
    ok_run = subprocess.run([str(script_path)], input="{}", capture_output=True, text=True, env=with_jq_env)
    if ok_run.returncode != 0:
        return [
            f"{label}: failed even with jq present (exit {ok_run.returncode}): {ok_run.stderr.strip()}"
        ]
    no_jq_run = subprocess.run([str(script_path)], input="{}", capture_output=True, text=True, env=no_jq_env)
    if no_jq_run.returncode == 0:
        return [f"{label}: exited 0 without jq (must surface missing dependency)"]
    if "jq" not in (no_jq_run.stderr + no_jq_run.stdout).lower():
        return [f"{label}: failed without jq but stderr did not mention jq: {no_jq_run.stderr.strip()}"]
    return []


# Self-test G-05 using the exact same helper (including pre-jq `sed` usage)
assert check_modify_requires_jq(
    "#!/usr/bin/env bash\nset -euo pipefail\ninput=$(sed 's/ //g')\nif ! command -v jq >/dev/null 2>&1; then echo 'jq required' >&2; exit 1; fi\nprintf '%s' \"$input\" | jq .\n",
    "selftest-ok",
    0,
) == []
assert len(
    check_modify_requires_jq(
        "#!/usr/bin/env bash\nset -euo pipefail\ninput=$(sed 's/ //g')\nif ! command -v jq >/dev/null 2>&1; then printf '%s' \"$input\"; exit 0; fi\nprintf '%s' \"$input\" | jq .\n",
        "selftest-silent-fallback",
        1,
    )
) == 1

mod_idx = 10
for mod in sorted((repo_root / "home").rglob("modify_*")):
    if not mod.is_file():
        continue
    rel = str(mod.relative_to(repo_root))
    if mod.parent.name == "antigravity-cli" and "settings.json" in mod.name and "private_" not in mod.name:
        fail(f"[modify-private-mode] {rel}: antigravity-cli settings modify script must include private_ for 0600 mode")
    if mod.suffix == ".tmpl":
        r = render_template(mod)
        if r.returncode != 0:
            continue
        script_body = r.stdout
    else:
        script_body = mod.read_text(encoding="utf-8")
    if "jq" not in script_body:
        continue
    mod_idx += 1
    for err in check_modify_requires_jq(script_body, rel, mod_idx):
        fail(f"[modify-missing-jq] {err}")


# ---------------------------------------------------------------------------
# G-06: Shell structural guards (porcelain awk $2, git fetch local refspec, bare Linux orca)
# ---------------------------------------------------------------------------
GIT_OPTS_WITH_ARG = {"-C", "-c", "--git-dir", "--work-tree", "--namespace"}
FETCH_OPTS_WITH_ARG = {
    "--depth",
    "--deepen",
    "--shallow-since",
    "--shallow-exclude",
    "--negotiation-tip",
    "--refmap",
    "--upload-pack",
    "-j",
    "--jobs",
    "-o",
    "--server-option",
}


def find_unsafe_git_fetch_refspecs(line):
    cleaned = strip_shell_quotes_and_comments(line, strip_double=False)
    unsafe = []
    for segment in re.split(r"&&|\|\||;|\|", cleaned):
        if "git" not in segment or "fetch" not in segment:
            continue
        try:
            tokens = shlex.split(segment)
        except ValueError:
            tokens = segment.split()
        # Locate `git` followed (after global git options) by `fetch`.
        i = 0
        while i < len(tokens) and tokens[i] != "git":
            i += 1
        if i >= len(tokens):
            continue
        i += 1
        while i < len(tokens) and tokens[i].startswith("-"):
            opt = tokens[i]
            i += 2 if opt in GIT_OPTS_WITH_ARG else 1
        if i >= len(tokens) or tokens[i] != "fetch":
            continue
        i += 1
        positionals = []
        after_dd = False
        while i < len(tokens):
            tok = tokens[i]
            if not after_dd and tok == "--":
                after_dd = True
                i += 1
                continue
            if not after_dd and tok.startswith("-"):
                i += 2 if tok in FETCH_OPTS_WITH_ARG else 1
                continue
            positionals.append(tok)
            i += 1
        # positionals[0] is the remote name or URL; only positionals[1:] are refspecs.
        for refspec in positionals[1:]:
            if "://" in refspec or ":" not in refspec:
                continue
            dst = refspec.split(":", 1)[1]
            if not dst:
                continue
            if dst.startswith("refs/remotes/") or re.match(r"^\$\{?remote_ref\}?$", dst):
                continue
            unsafe.append(refspec)
    return unsafe


def check_shell_structural(text, label):
    hits = []
    if re.search(r"/\^worktree\s*/\s*\{[^}\n]*\$2\b", text):
        hits.append(f"{label}: git worktree porcelain awk uses $2 (breaks paths with spaces; use substr($0, 10))")
    if re.search(r"ORCA_CLI_COMMAND:-orca\b", text) and "orca-ide" not in text:
        hits.append(f"{label}: defaults Orca CLI to bare 'orca' without Linux 'orca-ide' guard (collides with GNOME screen reader)")
    if not re.search(r"\bgit\b[^\n]*\bworktree\s+list\b", text):
        for lineno, line in enumerate(text.splitlines(), 1):
            for refspec in find_unsafe_git_fetch_refspecs(line):
                hits.append(
                    f"{label}:{lineno}: git fetch updates local branch refspec ({refspec}) without checking 'git worktree list'"
                )
    return hits


# Self-test G-06 (including SSH and HTTPS remote URLs)
assert check_shell_structural('/^worktree / { wt = substr($0, 10) }\n', "ok1") == []
assert len(check_shell_structural('/^worktree/ { wt = $2 }\n', "bad1")) == 1
assert len(check_shell_structural('orca_cli=${ORCA_CLI_COMMAND:-orca}\n', "bad2")) == 1
assert check_shell_structural('if [[ "$(uname -s)" == Linux ]]; then orca_cli=orca-ide; else orca_cli=${ORCA_CLI_COMMAND:-orca}; fi\n', "ok2") == []
assert check_shell_structural('git fetch git@github.com:org/repo.git main\n', "ok-ssh-url") == []
assert check_shell_structural('git fetch https://github.com/org/repo.git main\n', "ok-https-url") == []
assert len(check_shell_structural('git fetch git@github.com:org/repo.git main:local-main\n', "bad-ssh-refspec")) == 1
assert len(check_shell_structural('git fetch https://github.com/org/repo.git main:local-main\n', "bad-https-refspec")) == 1
assert len(check_shell_structural('git fetch --quiet . "$remote_ref:$local_ref"\n', "bad3")) == 1
assert check_shell_structural('git worktree list --porcelain\ngit fetch --quiet . "$remote_ref:$local_ref"\n', "ok3") == []
assert check_shell_structural('git -C "$repo" worktree list --porcelain\ngit -C "$repo" fetch --quiet . "refs/remotes/origin/$b:refs/heads/$b"\n', "ok4") == []

for base in [repo_root / "home" / "dot_local" / "bin", repo_root / "home" / "dot_claude" / "skills", repo_root / "home" / "private_dot_config" / "zsh"]:
    if not base.exists():
        continue
    for p in sorted(base.rglob("*")):
        if not p.is_file() or p.suffix in {".md", ".json", ".html", ".py", ".mjs", ".age"}:
            continue
        rel = str(p.relative_to(repo_root))
        for hit in check_shell_structural(p.read_text(encoding="utf-8", errors="ignore"), rel):
            fail(f"[shell-structural] {hit}")


# ---------------------------------------------------------------------------
# G-07a: Skill HTML asset invariants (fluid full width, self-contained)
# ---------------------------------------------------------------------------
def check_skill_html(text, label):
    hits = []
    no_comments = re.sub(r"<!--.*?-->", "", text, flags=re.DOTALL)
    for style_block in re.findall(r"<style\b[^>]*>(.*?)</style>", no_comments, flags=re.DOTALL | re.I):
        css = re.sub(r"/\*.*?\*/", "", style_block, flags=re.DOTALL)
        for m in re.finditer(r"([^{}]+)\{([^{}]*)\}", css):
            selector, body = m.group(1).strip(), m.group(2)
            if re.search(r"(^|[,\s])(body|main)($|[,\s])", selector) and "max-width" in body:
                hits.append(f"{label}: caps {selector!r} with max-width (breaks Inbox full-width layout)")
        if re.search(r"url\(\s*['\"]?https?://", css, re.I):
            hits.append(f"{label}: CSS loads external network resource via url(https://...)")
    if re.search(r"<script\b", no_comments, re.I):
        hits.append(f"{label}: contains <script> tag (must be self-contained static HTML)")
    if re.search(r"<link\b[^>]*\bhref\s*=\s*['\"]https?://", no_comments, re.I):
        hits.append(f"{label}: loads external network <link> resource")
    if re.search(r"<(?:img|iframe|audio|video|source|embed|object)\b[^>]*\b(?:src|data)\s*=\s*['\"]https?://", no_comments, re.I):
        hits.append(f"{label}: loads external network media/embedded resource")
    return hits


# Self-test G-07a (including external img, CSS background url, and data: URI)
assert check_skill_html('<style>body { margin: 0; } .figure img { max-width: 40rem; }</style><img src="data:image/svg+xml,abc"><a href="https://example.org">ok</a>', "ok") == []
assert len(check_skill_html("<style>main { max-width: 40rem; margin: 0 auto; }</style>", "bad-mw")) == 1
assert len(check_skill_html("<script>alert(1)</script>", "bad-js")) == 1
assert len(check_skill_html('<img src="https://example.org/image.png">', "bad-img")) == 1
assert len(check_skill_html('<style>.hero { background-image: url("https://example.org/bg.png"); }</style>', "bad-css-url")) == 1

for html in sorted((repo_root / "home" / "dot_claude" / "skills").rglob("assets/*.html")):
    rel = str(html.relative_to(repo_root))
    for hit in check_skill_html(html.read_text(encoding="utf-8"), rel):
        fail(f"[skill-html] {hit}")


# ---------------------------------------------------------------------------
# G-07b: Python AST syntax check and Node --check across home/
# ---------------------------------------------------------------------------
for py_file in sorted((repo_root / "home").rglob("*.py")):
    rel = str(py_file.relative_to(repo_root))
    try:
        ast.parse(py_file.read_text(encoding="utf-8"), filename=rel)
    except SyntaxError as exc:
        fail(f"[python-syntax] {rel}: {exc}")

for mjs_file in sorted((repo_root / "home").rglob("*.mjs")):
    rel = str(mjs_file.relative_to(repo_root))
    chk = subprocess.run(["node", "--check", str(mjs_file)], capture_output=True, text=True)
    if chk.returncode != 0:
        fail(f"[node-syntax] {rel}: {chk.stderr.strip()}")


if failures:
    for item in failures:
        print(f"FAIL: {item}", file=sys.stderr)
    sys.exit(1)
PY

# ---------------------------------------------------------------------------
# G-07c: Zsh agent (CLAUDECODE) & SSH command-shell safety contract
# ---------------------------------------------------------------------------
ZSH_HOME="$TMP_DIR/zsh-home"
mkdir -p "$ZSH_HOME/.zprezto"
cp "$REPO_ROOT/home/dot_zshenv" "$ZSH_HOME/.zshenv"
cp "$REPO_ROOT/home/dot_zshrc" "$ZSH_HOME/.zshrc"
cat >"$ZSH_HOME/.zprezto/init.zsh" <<'EOF'
setopt NOCLOBBER
alias cp='cp -i' ln='ln -i' mv='mv -i' rm='rm -i'
diff() { return 99; }
EOF

zsh_failures=0
run_zsh_check() {
  if ! "$@"; then
    zsh_failures=$((zsh_failures + 1))
  fi
}

# 1. SSH non-interactive command shell (SHLVL 1) must unset NOMATCH and EQUALS
run_zsh_check env -i PATH="$PATH" HOME="$ZSH_HOME" ZDOTDIR="$ZSH_HOME" SSH_CONNECTION="10.0.0.1 50000 10.0.0.2 22" SHLVL=0 \
  zsh -c '
    [[ ! -o nomatch ]] || { echo "FAIL: [zsh-ssh] NOMATCH remained on under SSH command shell" >&2; exit 1; }
    [[ ! -o equals ]] || { echo "FAIL: [zsh-ssh] EQUALS remained on under SSH command shell" >&2; exit 1; }
    out=$(echo ===)
    [[ "$out" == "===" ]] || { echo "FAIL: [zsh-ssh] echo === expanded unexpectedly: $out" >&2; exit 1; }
    glob_out=$(printf "%s" /nonexistent_guardrail_glob_xyz_*)
    [[ "$glob_out" == "/nonexistent_guardrail_glob_xyz_*" ]] || { echo "FAIL: [zsh-ssh] unmatched glob failed" >&2; exit 1; }
  '

# 2. CLAUDECODE non-interactive shell must unset NOMATCH and EQUALS
run_zsh_check env -i PATH="$PATH" HOME="$ZSH_HOME" ZDOTDIR="$ZSH_HOME" CLAUDECODE=1 \
  zsh -c '
    [[ ! -o nomatch ]] || { echo "FAIL: [zsh-claude-env] NOMATCH remained on under CLAUDECODE" >&2; exit 1; }
    [[ ! -o equals ]] || { echo "FAIL: [zsh-claude-env] EQUALS remained on under CLAUDECODE" >&2; exit 1; }
  '

# 3. CLAUDECODE non-interactive shell sourcing .zshrc (Claude Code Bash replay) must enable CLOBBER and drop -i aliases
run_zsh_check env -i PATH="$PATH" HOME="$ZSH_HOME" ZDOTDIR="$ZSH_HOME" CLAUDECODE=1 \
  zsh -c '
    source "$ZDOTDIR/.zshrc"
    [[ -o clobber ]] || { echo "FAIL: [zsh-claude-replay] CLOBBER not enabled under CLAUDECODE non-interactive replay" >&2; exit 1; }
    for cmd in cp ln mv rm; do
      if alias "$cmd" >/dev/null 2>&1; then
        echo "FAIL: [zsh-claude-replay] interactive alias $cmd survived under CLAUDECODE" >&2
        exit 1
      fi
    done
  '

# 4. CLAUDECODE interactive shell (`zsh -ic`) must enable CLOBBER and drop -i aliases & diff wrapper
run_zsh_check env -i PATH="$PATH" HOME="$ZSH_HOME" ZDOTDIR="$ZSH_HOME" CLAUDECODE=1 \
  zsh -ic '
    [[ -o clobber ]] || { echo "FAIL: [zsh-claude-ic] CLOBBER not enabled under CLAUDECODE -ic" >&2; exit 1; }
    [[ ! -o nomatch ]] || { echo "FAIL: [zsh-claude-ic] NOMATCH remained on under CLAUDECODE -ic" >&2; exit 1; }
    [[ ! -o equals ]] || { echo "FAIL: [zsh-claude-ic] EQUALS remained on under CLAUDECODE -ic" >&2; exit 1; }
    for cmd in cp ln mv rm; do
      if alias "$cmd" >/dev/null 2>&1; then
        echo "FAIL: [zsh-claude-ic] interactive alias $cmd survived under CLAUDECODE -ic" >&2
        exit 1
      fi
    done
    if (( $+functions[diff] )); then
      echo "FAIL: [zsh-claude-ic] Prezto diff function survived under CLAUDECODE -ic" >&2
      exit 1
    fi
  '

if [ "$zsh_failures" -gt 0 ]; then
  exit 1
fi

echo "test-repo-guardrails: OK"
