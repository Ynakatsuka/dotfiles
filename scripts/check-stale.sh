#!/usr/bin/env bash
# Stale-content detector for this dotfiles repo.
#
# Detects structural staleness that otherwise rots silently:
#   1. unexpected top-level entries (deployable files belong under home/)
#   2. junk in the chezmoi source that would deploy to $HOME (including mise.lock)
#   3. empty directories under home/ (chezmoi cannot deploy them)
#   4. template include/includeTemplate targets that no longer exist
#   5. skill files and test paths referenced in docs but missing, and orphan skill files
#   6. Makefile targets mentioned in docs that do not exist
#   7. preferred agent CLI tools missing from mise management
#   8. Claude-only rules/*.md that bypass the shared instructions
#   9. oversized, duplicated, or conflicting global agent instruction sources
#  10. broken, retired, or wrapped hook references in claude-settings.json
#  11. bare `chezmoi verify` calls that fail while always-run `run_*` scripts exist
#
# Detection only: nothing is deleted here. Stale deployed files are removed
# declaratively via home/.chezmoiremove on `chezmoi apply`.
#
# Run directly or via pre-commit / CI. Exits non-zero when anything is stale.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

FAILURES=0
fail() {
  echo "FAIL: $*" >&2
  FAILURES=$((FAILURES + 1))
}

# --- 1. Top-level layout -----------------------------------------------------
# .chezmoiroot narrows the chezmoi source to home/; anything else at the top
# level is repo-only. New entries must be added here deliberately.
ALLOWED_TOP_LEVEL=".agents .chezmoiroot .claude .github .gitignore .pre-commit-config.yaml AGENTS.md CLAUDE.md README.md _typos.toml bootstrap home scripts tests"
while IFS= read -r entry; do
  case " ${ALLOWED_TOP_LEVEL} " in
    *" ${entry} "*) ;;
    *) fail "unexpected top-level entry: ${entry} (deployable files belong under home/; deliberate repo-only entries go into ALLOWED_TOP_LEVEL in scripts/check-stale.sh)" ;;
  esac
done < <(git ls-files | cut -d/ -f1 | sort -u)

# --- 2. Junk that would deploy ----------------------------------------------
# chezmoi reads the working tree, so even untracked junk under home/ deploys.
while IFS= read -r junk; do
  fail "junk in chezmoi source (would deploy to \$HOME): ${junk}"
done < <(find home \( -name '__pycache__' -o -name '*.pyc' -o -name '.DS_Store' -o -name 'mise.lock' \) -print)

# --- 3. Empty directories under home/ ----------------------------------------
while IFS= read -r dir; do
  fail "empty directory in chezmoi source (chezmoi cannot deploy it): ${dir}"
done < <(find home -type d -empty -print)

# --- 4. Template include targets ----------------------------------------------
# include paths resolve relative to home/, includeTemplate relative to
# home/.chezmoitemplates/.
while IFS= read -r tmpl; do
  [ -f "${tmpl}" ] || continue
  while IFS= read -r target; do
    [ -e "home/${target}" ] || fail "${tmpl}: include target missing: home/${target}"
  done < <(grep -oE 'include "[^"]+"' "${tmpl}" | sed -e 's/^include "//' -e 's/"$//')
  while IFS= read -r target; do
    [ -e "home/.chezmoitemplates/${target}" ] || fail "${tmpl}: includeTemplate target missing: home/.chezmoitemplates/${target}"
  done < <(grep -oE 'includeTemplate "[^"]+"' "${tmpl}" | sed -e 's/^includeTemplate "//' -e 's/"$//')
done < <(
  git ls-files home | grep -E '\.tmpl$'
  git ls-files home/.chezmoiignore home/.chezmoiremove
)

# --- 5. Skill integrity --------------------------------------------------------
workspace_source="home/private_dot_claude-code-viewer/custom-agents/workspaces/orchestrator"
shared_writing="home/dot_local/share/homeport-writing"

for skill_md in home/dot_claude/skills/*/SKILL.md .agents/skills/*/SKILL.md "$workspace_source"/dot_agents/skills/*/SKILL.md; do
  skill_dir="$(dirname "${skill_md}")"

  # Project skills must be available to Claude Code in a clean checkout.
  if [[ "${skill_dir}" == .agents/skills/* ]]; then
    discovery_link=".claude/skills/${skill_dir##*/}"
    index_entry="$(git ls-files --stage -- "${discovery_link}")"
    if [[ "${index_entry}" != "120000 "* || ! -L "${discovery_link}" ||
      "$(readlink "${discovery_link}")" != "../../${skill_dir}" ]]; then
      fail "${skill_dir}: missing tracked Claude Code link: ${discovery_link}"
    fi
  fi

  # 5a. paths mentioned in the skill's markdown must exist.
  # Docs reference DEPLOYED names; chezmoi source names may carry attribute
  # prefixes (executable_, private_), so check the prefixed variants too.
  # my-skill-creator is exempt: its guide is full of illustrative example
  # paths (scripts/fetch_data.py, references/aws.md, ...) that are not files.
  # A mention prefixed with skills/<name>/ (as in $HOME/.claude/skills/<name>/...)
  # points into that skill. A homeport-writing/ prefix points to the shared resources.
  if [ "$(basename "${skill_dir}")" != "my-skill-creator" ]; then
    while IFS= read -r mention; do
      shown="${mention}"
      base_dir="${skill_dir}"
      if [[ "${mention}" == homeport-writing/* ]]; then
        base_dir="${shared_writing}"
        mention="${mention#homeport-writing/}"
      elif [[ "${mention}" == skills/* ]]; then
        target_skill="${mention#skills/}"
        target_skill="${target_skill%%/*}"
        base_dir="home/dot_claude/skills/${target_skill}"
        mention="${mention#skills/"${target_skill}"/}"
      fi
      mention_dir="$(dirname "${mention}")"
      mention_base="$(basename "${mention}")"
      if [ ! -e "${base_dir}/${mention}" ] &&
        [ ! -e "${base_dir}/${mention_dir}/executable_${mention_base}" ] &&
        [ ! -e "${base_dir}/${mention_dir}/private_${mention_base}" ]; then
        fail "${skill_dir}: docs mention missing file: ${shown}"
      fi
    done < <(grep -RhoE '((skills/[a-z0-9-]+/|homeport-writing/)?(scripts|references)/|homeport-writing/assets/)[A-Za-z0-9._/-]+\.[A-Za-z0-9]+' \
      --include='*.md' "${skill_dir}" | sort -u)
    while IFS= read -r test_mention; do
      [ -e "${test_mention}" ] || fail "${skill_dir}: docs mention missing repo test: ${test_mention}"
    done < <(grep -RhoE '(scripts|tests)/test(-[A-Za-z0-9._-]+)?\.(sh|zsh)' \
      --include='*.md' "${skill_dir}" | sort -u)
    if grep -RqE 'cd[[:space:]]+scripts[[:space:]]*&&[[:space:]]*bash[[:space:]]+test\.sh' \
      --include='*.md' "${skill_dir}"; then
      fail "${skill_dir}: docs mention moved test runner 'cd scripts && bash test.sh' (use 'bash tests/test.sh')"
    fi
  fi

  # 5b. every script/reference file must be reachable from the skill's docs.
  # Strip chezmoi attribute prefixes so a source file named
  # executable_foo.sh matches docs that reference the deployed foo.sh.
  while IFS= read -r file; do
    base="$(basename "${file}")"
    base="${base#executable_}"
    base="${base#private_}"
    case "${base}" in
      LICENSE.txt) continue ;;
    esac
    grep -Rq --include='*.md' -F "${base}" "${skill_dir}" ||
      fail "${skill_dir}: orphan file never referenced from any .md: ${file#"${skill_dir}"/}"
  done < <(find "${skill_dir}/scripts" "${skill_dir}/references" -type f 2>/dev/null)
done

# --- 6. Makefile target drift ---------------------------------------------------
makefile_targets="$(grep -oE '^[a-z][a-z -]*:' bootstrap/Makefile | tr -d ':' | tr ' ' '\n')"
for doc in README.md AGENTS.md CLAUDE.md bootstrap/README.md; do
  while IFS= read -r target; do
    grep -qx "${target}" <<<"${makefile_targets}" ||
      fail "${doc}: mentions non-existent Makefile target: make -C bootstrap ${target}"
  done < <(grep -oE 'make -C [^ ]*bootstrap"? [a-z][a-z-]*' "${doc}" | awk '{print $NF}' | sort -u)
done

# --- 7. Agent tool expectations vs mise ------------------------------------------
# Agent instructions prefer these CLIs when available; keep them mise-managed.
for pair in rg:ripgrep fd:fd ast-grep:ast-grep jq:jq yq:yq; do
  mise_name="${pair#*:}"
  grep -qE "^\"?${mise_name}\"? = " home/private_dot_config/mise/config.toml ||
    fail "AGENTS.md relies on '${pair%%:*}' but '${mise_name}' is not in home/private_dot_config/mise/config.toml"
done

# --- 8. Claude-only rules ---------------------------------------------------------
# Shared rules live in home/AGENTS.md so Claude, Codex, and Gemini all load them.
[ ! -e home/dot_claude/rules ] ||
  fail "home/dot_claude/rules is Claude-only; move its rules into home/AGENTS.md"

# --- 9. Agent instruction integrity ---------------------------------------------
agents_lines="$(wc -l <home/AGENTS.md)"
agents_bytes="$(wc -c <home/AGENTS.md)"
[ "${agents_lines}" -le 200 ] || fail "home/AGENTS.md exceeds 200 lines: ${agents_lines}"
[ "${agents_bytes}" -le 32768 ] || fail "home/AGENTS.md exceeds 32 KiB: ${agents_bytes} bytes"

for template in \
  home/dot_claude/CLAUDE.md.tmpl \
  home/dot_codex/AGENTS.md.tmpl \
  home/dot_gemini/GEMINI.md.tmpl; do
  include_count="$(grep -c 'include "AGENTS.md"' "${template}" || true)"
  [ "${include_count}" -eq 1 ] || fail "${template}: expected exactly one AGENTS.md include, found ${include_count}"
done

[ ! -e home/CLAUDE.md.tmpl ] || fail "home/CLAUDE.md.tmpl duplicates ~/.claude/CLAUDE.md for repositories under HOME"
grep -qx 'CLAUDE.md' home/.chezmoiremove || fail "home/.chezmoiremove must remove the former ~/CLAUDE.md target"
grep -q '^@AGENTS\.md$' CLAUDE.md || fail "CLAUDE.md must import the repository AGENTS.md"

if grep -Eqi 'chezmoi|dotfiles|Ynakatsuka/dotfiles|ghq/github.com/Ynakatsuka/dotfiles' home/AGENTS.md; then
  fail "home/AGENTS.md contains repository-specific dotfiles guidance"
fi

# --- 10. Claude settings hook integrity -----------------------------------------
claude_settings="home/.chezmoitemplates/claude-settings.json"
if ! command -v jq >/dev/null 2>&1; then
  fail "jq is required to validate ${claude_settings}"
elif [ ! -f "${claude_settings}" ]; then
  fail "${claude_settings}: file not found"
elif ! jq empty "${claude_settings}" >/dev/null 2>&1; then
  fail "${claude_settings}: invalid JSON"
else
  multi_edit_hits="$(jq -r '.. | objects | .matcher? // empty | select(type == "string" and test("\\bMultiEdit\\b"))' "${claude_settings}")" ||
    fail "${claude_settings}: jq failed while inspecting hook matchers"
  if [ -n "${multi_edit_hits}" ]; then
    fail "${claude_settings}: hook matcher references retired MultiEdit tool"
  fi
  hook_cmds="$(jq -r '.. | objects | select(.type? == "command") | .command? // empty' "${claude_settings}")" ||
    fail "${claude_settings}: jq failed while extracting hook commands"
  while IFS= read -r hook_cmd; do
    [ -n "${hook_cmd}" ] || continue
    case "${hook_cmd}" in
      "bash ~/.claude/hooks/"* | "bash \$HOME/.claude/hooks/"*)
        fail "${claude_settings}: invoke executable Claude hook directly without bash wrapper: ${hook_cmd}"
        ;;
    esac
    if [[ "${hook_cmd}" =~ (~|\$HOME)/\.claude/hooks/([A-Za-z0-9._/-]+) ]]; then
      hook_rel="${BASH_REMATCH[2]}"
      hook_dir="$(dirname "${hook_rel}")"
      hook_base="$(basename "${hook_rel}")"
      if [ "${hook_dir}" = "." ]; then
        hook_plain="home/dot_claude/hooks/${hook_base}"
        hook_exec="home/dot_claude/hooks/executable_${hook_base}"
      else
        hook_plain="home/dot_claude/hooks/${hook_dir}/${hook_base}"
        hook_exec="home/dot_claude/hooks/${hook_dir}/executable_${hook_base}"
      fi
      if [ ! -f "${hook_plain}" ] && [ ! -f "${hook_exec}" ]; then
        fail "${claude_settings}: hook command references missing file: ~/.claude/hooks/${hook_rel}"
      fi
    fi
    if [[ "${hook_cmd}" =~ (~|\$HOME)/\.local/bin/([A-Za-z0-9._/-]+) ]]; then
      bin_rel="${BASH_REMATCH[2]}"
      bin_dir="$(dirname "${bin_rel}")"
      bin_base="$(basename "${bin_rel}")"
      if [ "${bin_dir}" = "." ]; then
        bin_plain="home/dot_local/bin/${bin_base}"
        bin_exec="home/dot_local/bin/executable_${bin_base}"
      else
        bin_plain="home/dot_local/bin/${bin_dir}/${bin_base}"
        bin_exec="home/dot_local/bin/${bin_dir}/executable_${bin_base}"
      fi
      if [ ! -f "${bin_plain}" ] && [ ! -f "${bin_exec}" ]; then
        fail "${claude_settings}: hook command references missing binary: ~/.local/bin/${bin_rel}"
      fi
    fi
  done <<<"${hook_cmds}"
fi

# --- 11. chezmoi verify must exclude scripts when run_after_/run_before_ exist ---
if find home -maxdepth 1 \( -name 'run_after_*' -o -name 'run_before_*' \) -print -quit | grep -q .; then
  for verify_file in bootstrap/Makefile home/private_dot_config/mise/config.toml; do
    [ -f "${verify_file}" ] || continue
    while IFS= read -r line; do
      case "${line}" in
        *"--exclude=scripts"* | *"--exclude scripts"*) ;;
        *) fail "${verify_file}: bare 'chezmoi verify' fails while always-run home/run_* scripts exist: ${line}" ;;
      esac
    done < <(grep -nE '(^|[^#])chezmoi[[:space:]]+verify([[:space:]]|$)' "${verify_file}" | grep -vE '^[0-9]+:[[:space:]]*#' || true)
  done
fi

# --- Summary ----------------------------------------------------------------------
if [ "${FAILURES}" -gt 0 ]; then
  echo "check-stale: ${FAILURES} problem(s) found" >&2
  exit 1
fi
echo "check-stale: OK"
