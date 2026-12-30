"""Git and GitHub inspection helpers shared by worktree pruning scripts."""

from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import threading
from dataclasses import dataclass
from pathlib import Path
from typing import Any

COMMAND_TIMEOUT_SECONDS = 300
OPEN_PR_BULK_LIMIT = 500
MERGED_PR_BULK_LIMIT = 1000
PER_BRANCH_PR_LIMIT = 50
MAX_REPO_DISCOVERY_DEPTH = 4
HEX_OID_RE = re.compile(r"^[0-9a-f]{40,64}$")
GITHUB_REMOTE = re.compile(
    r"^(?:https?://(?:[^/@]+@)?|ssh://(?:[^/@]+@)?|git://|git@)github\.com[:/](?P<slug>[^/]+/[^/]+?)(?:\.git)?/?$"
)
SKIP_DISCOVERY_DIRS = frozenset({"node_modules", ".venv", "venv", "__pycache__", ".git"})

# Never let git, gh, or docker wait for interactive prompts inside a scheduled job.
NON_INTERACTIVE_ENV = {
    **os.environ,
    "GIT_TERMINAL_PROMPT": "0",
    "GH_PROMPT_DISABLED": "1",
}


@dataclass(frozen=True)
class RegisteredWorktree:
    path: Path
    main_repo: Path
    head: str
    branch: str | None
    locked: bool
    prunable: bool


@dataclass(frozen=True)
class MergeCheckResult:
    status: str  # "merged" | "not-merged" | "open-pr" | "github-unreachable" | "remote-unreachable"
    reason: str | None = None
    detail: str | None = None


def normalize_path(raw_path: str | Path) -> Path:
    return Path(os.path.realpath(raw_path))


def is_within(target: Path, parent: Path) -> bool:
    try:
        return os.path.commonpath((target, parent)) == str(parent)
    except ValueError:
        return False


def format_command_error(result: subprocess.CompletedProcess[str]) -> str:
    detail = result.stderr.strip() or result.stdout.strip()
    if detail:
        try:
            payload = json.loads(detail)
        except json.JSONDecodeError:
            payload = None
        if isinstance(payload, dict) and isinstance(payload.get("error"), dict):
            error = payload["error"]
            code = error.get("code")
            message = error.get("message")
            if code and message:
                return f"{code}: {message}"
            if message or code:
                return str(message or code)
    return detail


def run_command(
    command: list[str], *, check: bool = True, timeout: int = COMMAND_TIMEOUT_SECONDS
) -> subprocess.CompletedProcess[str]:
    try:
        result = subprocess.run(
            command,
            capture_output=True,
            check=False,
            text=True,
            timeout=timeout,
            env=NON_INTERACTIVE_ENV,
        )
    except (OSError, subprocess.TimeoutExpired) as error:
        raise RuntimeError(f"failed to run {' '.join(command)}: {error}") from error
    if check and result.returncode != 0:
        raise RuntimeError(
            f"{' '.join(command)} exited {result.returncode}: {format_command_error(result)}"
        )
    return result


def discover_main_repos(roots: list[Path]) -> list[Path]:
    """Find main git repositories (directories holding a `.git` directory) under roots."""
    repos: set[Path] = set()
    for root in roots:
        if not root.is_dir():
            continue
        resolved_root = normalize_path(root)
        pending: list[tuple[Path, int]] = [(resolved_root, 0)]
        while pending:
            directory, depth = pending.pop()
            try:
                with os.scandir(directory) as iterator:
                    entries = list(iterator)
            except OSError:
                continue

            git_entry = next((entry for entry in entries if entry.name == ".git"), None)
            if git_entry is not None:
                try:
                    if git_entry.is_dir(follow_symlinks=False):
                        repos.add(normalize_path(directory))
                except OSError:
                    pass
                # Do not descend into a git repository or linked worktree to find main repos.
                continue

            if depth >= MAX_REPO_DISCOVERY_DEPTH:
                continue

            for entry in entries:
                if entry.name in SKIP_DISCOVERY_DIRS or entry.name.endswith("-worktree"):
                    continue
                try:
                    if entry.is_dir(follow_symlinks=False):
                        pending.append((Path(entry.path), depth + 1))
                except OSError:
                    continue
    return sorted(repos)


def resolve_linked_worktree_git_dir(path: Path, main_repo: Path) -> Path | None:
    """Return the worktree's own git dir, or None when the checkout is broken or not linked."""
    result = run_command(
        [
            "git",
            "-C",
            str(path),
            "rev-parse",
            "--path-format=absolute",
            "--show-toplevel",
            "--git-dir",
        ],
        check=False,
    )
    if result.returncode != 0:
        return None
    lines = result.stdout.splitlines()
    if len(lines) < 2:
        return None
    toplevel = normalize_path(lines[0])
    git_dir = normalize_path(lines[1])
    expected_worktrees_dir = normalize_path(main_repo / ".git" / "worktrees")
    if toplevel != normalize_path(path) or not is_within(git_dir, expected_worktrees_dir):
        return None
    return git_dir


def list_registered_worktrees(main_repo: Path) -> dict[Path, RegisteredWorktree]:
    """Return linked worktrees registered in `main_repo`, excluding the main repository itself."""
    resolved_main = normalize_path(main_repo)
    output = subprocess.check_output(
        [
            "git",
            "-C",
            str(resolved_main),
            "-c",
            "core.quotePath=false",
            "worktree",
            "list",
            "--porcelain",
        ],
        stderr=subprocess.PIPE,
        env=NON_INTERACTIVE_ENV,
    )
    registered: dict[Path, RegisteredWorktree] = {}
    for block in output.split(b"\n\n"):
        fields: dict[str, str] = {}
        for raw_line in block.split(b"\n"):
            if not raw_line:
                continue
            line = os.fsdecode(raw_line)
            key, _, value = line.partition(" ")
            fields[key] = value
        if "worktree" not in fields or "bare" in fields:
            continue
        wt_path = normalize_path(fields["worktree"])
        if wt_path == resolved_main:
            continue
        branch_ref = fields.get("branch")
        branch = branch_ref.removeprefix("refs/heads/") if branch_ref else None
        registered[wt_path] = RegisteredWorktree(
            path=wt_path,
            main_repo=resolved_main,
            head=fields.get("HEAD", ""),
            branch=branch,
            locked="locked" in fields,
            prunable="prunable" in fields,
        )
    return registered


def github_slug_for_repo(main_repo: Path) -> tuple[bool, str | None]:
    """Return `(has_origin, github_slug)` from the configured `remote.origin.url`."""
    result = run_command(
        ["git", "-C", str(main_repo), "config", "--get", "remote.origin.url"],
        check=False,
    )
    if result.returncode == 1:
        return False, None
    if result.returncode != 0:
        raise RuntimeError(
            f"failed to read remote.origin.url for {main_repo}: {format_command_error(result)}"
        )
    url = result.stdout.strip()
    if not url:
        return False, None
    match = GITHUB_REMOTE.search(url)
    return True, (match.group("slug") if match else None)


def upstream_branch_name(main_repo: Path, branch: str) -> str | None:
    """Return the configured remote branch name when it differs from `branch`."""
    result = run_command(
        ["git", "-C", str(main_repo), "config", "--get", f"branch.{branch}.merge"],
        check=False,
    )
    if result.returncode != 0:
        return None
    ref = result.stdout.strip()
    if ref.startswith("refs/heads/"):
        remote_name = ref.removeprefix("refs/heads/")
        if remote_name and remote_name != branch:
            return remote_name
    return None


def is_commit_ancestor(main_repo: Path, oid: str, target: str) -> bool:
    result = run_command(
        ["git", "-C", str(main_repo), "merge-base", "--is-ancestor", oid, target],
        check=False,
    )
    if result.returncode == 0:
        return True
    if result.returncode == 1:
        return False
    raise RuntimeError(
        f"failed to compare {oid} with {target} in {main_repo}: {format_command_error(result)}"
    )


def _known_docker_socket_exists() -> bool:
    if os.environ.get("DOCKER_HOST"):
        return True
    if Path("/var/run/docker.sock").exists():
        return True
    runtime_dir = os.environ.get("XDG_RUNTIME_DIR")
    return bool(runtime_dir and (Path(runtime_dir) / "docker.sock").exists())


def active_container_paths() -> set[Path]:
    """Return host paths mounted by or configured as working dirs for running Docker containers."""
    if shutil.which("docker") is None:
        if _known_docker_socket_exists():
            raise RuntimeError("docker socket exists but docker CLI is unavailable in PATH")
        return set()

    # Retry once if a short-lived container exits between `docker ps` and `docker inspect`.
    last_error = ""
    for attempt in range(2):
        ps_result = run_command(["docker", "ps", "-q"], check=False, timeout=30)
        if ps_result.returncode != 0:
            raise RuntimeError(f"docker ps failed: {format_command_error(ps_result)}")
        container_ids = [line.strip() for line in ps_result.stdout.splitlines() if line.strip()]
        if not container_ids:
            return set()

        inspect_result = run_command(
            ["docker", "inspect", *container_ids],
            check=False,
            timeout=30,
        )
        if inspect_result.returncode != 0:
            last_error = format_command_error(inspect_result)
            if attempt == 0 and "No such" in last_error:
                continue
            raise RuntimeError(f"docker inspect failed: {last_error}")

        payload = json.loads(inspect_result.stdout)
        if not isinstance(payload, list) or len(payload) != len(container_ids):
            if attempt == 0:
                continue
            raise TypeError(
                f"docker inspect returned incomplete results ({len(payload) if isinstance(payload, list) else type(payload).__name__} for {len(container_ids)} containers)"
            )

        paths: set[Path] = set()
        for container in payload:
            if not isinstance(container, dict):
                raise TypeError("docker inspect entry must be an object")
            mounts = container.get("Mounts")
            if mounts is not None and not isinstance(mounts, list):
                raise TypeError("docker inspect Mounts must be an array")
            for mount in mounts or []:
                if not isinstance(mount, dict):
                    raise TypeError("docker mount entry must be an object")
                source = mount.get("Source")
                if isinstance(source, str) and Path(source).is_absolute():
                    paths.add(normalize_path(source))
            config = container.get("Config")
            labels = config.get("Labels") if isinstance(config, dict) else None
            if isinstance(labels, dict):
                working_dir = labels.get("com.docker.compose.project.working_dir")
                if isinstance(working_dir, str) and Path(working_dir).is_absolute():
                    paths.add(normalize_path(working_dir))
        return paths

    raise RuntimeError(f"docker inspect failed: {last_error}")


def _is_valid_branch_name(main_repo: Path, branch: str) -> bool:
    if not branch or branch.startswith("-"):
        return False
    check = run_command(
        ["git", "-C", str(main_repo), "check-ref-format", "--branch", branch],
        check=False,
    )
    return check.returncode == 0


class RepoMergeContext:
    """Thread-safe remote and GitHub PR state cache for one main repository."""

    def __init__(self, main_repo: Path) -> None:
        self.main_repo = normalize_path(main_repo)
        self._lock = threading.Lock()
        self._origin_loaded = False
        self._has_origin = False
        self._github_slug: str | None = None
        self._default_branch: tuple[str, str] | None = None
        self._remote_error: str | None = None

        self._open_prs_loaded = False
        self._open_branches: set[str] = set()
        self._open_prs_truncated = False
        self._open_branch_cache: dict[str, bool] = {}

        self._merged_prs_loaded = False
        self._merged_by_branch: dict[str, list[dict[str, Any]]] = {}
        self._merged_prs_truncated = False
        self._merged_branch_cache: dict[str, list[dict[str, Any]]] = {}

        self._github_error: str | None = None

    @property
    def github_error(self) -> str | None:
        return self._github_error

    @property
    def remote_error(self) -> str | None:
        return self._remote_error

    def _gh_pr_list(
        self,
        *,
        state: str,
        limit: int,
        fields: str,
        timeout: int,
        head: str | None = None,
    ) -> list[dict[str, Any]] | None:
        if self._github_slug is None or self._github_error is not None:
            return None
        command = [
            "gh",
            "pr",
            "list",
            "-R",
            self._github_slug,
            "--state",
            state,
            "--limit",
            str(limit),
            "--json",
            fields,
        ]
        if head is not None:
            command.extend(["--head", head])
        try:
            output = run_command(command, timeout=timeout).stdout
            prs = json.loads(output)
            if not isinstance(prs, list) or not all(isinstance(pr, dict) for pr in prs):
                raise TypeError("gh pr list returned invalid JSON array")
        except (RuntimeError, TypeError, ValueError) as error:
            self._github_error = str(error)
            return None
        return prs

    def _ensure_origin(self) -> None:
        if self._origin_loaded:
            return
        self._has_origin, self._github_slug = github_slug_for_repo(self.main_repo)
        self._origin_loaded = True
        if not self._has_origin:
            return

        try:
            symref_output = run_command(
                ["git", "-C", str(self.main_repo), "ls-remote", "--symref", "origin", "HEAD"],
                timeout=60,
            ).stdout
        except RuntimeError as error:
            self._remote_error = str(error)
            return

        branch: str | None = None
        head_oid: str | None = None
        for line in symref_output.splitlines():
            if line.startswith("ref: refs/heads/") and line.endswith("\tHEAD"):
                branch = line.removeprefix("ref: refs/heads/").removesuffix("\tHEAD")
            elif "\tHEAD" in line:
                candidate_oid, _, ref_name = line.partition("\t")
                if ref_name == "HEAD" and HEX_OID_RE.match(candidate_oid):
                    head_oid = candidate_oid
        if not branch or not head_oid or not _is_valid_branch_name(self.main_repo, branch):
            self._remote_error = "origin HEAD default branch or commit OID is invalid"
            return

        # Avoid network fetch when the exact remote commit is already in the local object store.
        verify = run_command(
            [
                "git",
                "-C",
                str(self.main_repo),
                "rev-parse",
                "--verify",
                "--quiet",
                f"{head_oid}^{{commit}}",
            ],
            check=False,
        )
        if verify.returncode == 0:
            self._default_branch = (branch, head_oid)
            return

        try:
            # Never overwrite shared FETCH_HEAD; verify the exact OID returned by ls-remote.
            run_command(
                [
                    "git",
                    "-C",
                    str(self.main_repo),
                    "fetch",
                    "--no-tags",
                    "--no-write-fetch-head",
                    "--quiet",
                    "origin",
                    f"refs/heads/{branch}",
                ],
                timeout=120,
            )
            post_verify = run_command(
                [
                    "git",
                    "-C",
                    str(self.main_repo),
                    "rev-parse",
                    "--verify",
                    "--quiet",
                    f"{head_oid}^{{commit}}",
                ],
                check=False,
            )
            if post_verify.returncode != 0:
                self._remote_error = f"fetched origin/{branch} does not contain {head_oid}"
                return
        except RuntimeError as error:
            self._remote_error = str(error)
            return

        self._default_branch = (branch, head_oid)

    def _ensure_open_prs(self) -> None:
        if self._open_prs_loaded or self._github_slug is None or self._github_error is not None:
            return
        self._open_prs_loaded = True
        prs = self._gh_pr_list(
            state="open",
            limit=OPEN_PR_BULK_LIMIT,
            fields="number,headRefName",
            timeout=60,
        )
        if prs is None:
            return

        self._open_prs_truncated = len(prs) >= OPEN_PR_BULK_LIMIT
        for pr in prs:
            head_ref = pr.get("headRefName")
            if not isinstance(head_ref, str) or not head_ref:
                self._github_error = "open PR entry missing headRefName"
                return
            self._open_branches.add(head_ref)

    def _has_open_pr(self, branch_names: tuple[str, ...]) -> bool | None:
        self._ensure_open_prs()
        if self._github_error is not None:
            return None
        if self._github_slug is None or not branch_names:
            return False
        for branch in branch_names:
            if branch in self._open_branches:
                return True
        if not self._open_prs_truncated:
            return False
        for branch in branch_names:
            if branch in self._open_branch_cache:
                if self._open_branch_cache[branch]:
                    return True
                continue
            prs = self._gh_pr_list(
                state="open",
                limit=1,
                fields="number",
                timeout=60,
                head=branch,
            )
            if prs is None:
                return None
            is_open = bool(prs)
            self._open_branch_cache[branch] = is_open
            if is_open:
                return True
        return False

    def _ensure_merged_prs(self) -> None:
        if self._merged_prs_loaded or self._github_slug is None or self._github_error is not None:
            return
        self._merged_prs_loaded = True
        prs = self._gh_pr_list(
            state="merged",
            limit=MERGED_PR_BULK_LIMIT,
            fields="number,headRefName,headRefOid,baseRefName",
            timeout=120,
        )
        if prs is None:
            return

        self._merged_prs_truncated = len(prs) >= MERGED_PR_BULK_LIMIT
        for pr in prs:
            head_ref = pr.get("headRefName")
            if not isinstance(head_ref, str) or not head_ref:
                self._github_error = "merged PR entry missing headRefName"
                return
            self._merged_by_branch.setdefault(head_ref, []).append(pr)

    def _match_merged_pr(
        self, prs: list[dict[str, Any]], oid: str, default_branch_name: str
    ) -> int | None:
        for pr in prs:
            number = pr.get("number")
            base_ref = pr.get("baseRefName")
            head_oid = pr.get("headRefOid")
            if (
                not isinstance(number, int)
                or isinstance(number, bool)
                or not isinstance(base_ref, str)
                or not base_ref
                or not isinstance(head_oid, str)
                or not HEX_OID_RE.match(head_oid)
            ):
                self._github_error = "merged PR entry missing required metadata"
                return None
            # For squash merges, require exact equality between HEAD and the PR's final
            # commit targeting the default branch so later local commits are never discarded.
            if base_ref == default_branch_name and head_oid == oid:
                return number
        return None

    def _find_merged_pr(
        self, branch_names: tuple[str, ...], oid: str, default_branch_name: str
    ) -> int | None:
        self._ensure_merged_prs()
        if self._github_error is not None or self._github_slug is None:
            return None
        for branch in branch_names:
            bulk_prs = self._merged_by_branch.get(branch)
            if bulk_prs:
                match = self._match_merged_pr(bulk_prs, oid, default_branch_name)
                if match is not None or self._github_error is not None:
                    return match
            if not self._merged_prs_truncated:
                continue
            if branch not in self._merged_branch_cache:
                per_branch = self._gh_pr_list(
                    state="merged",
                    limit=PER_BRANCH_PR_LIMIT,
                    fields="number,headRefName,headRefOid,baseRefName",
                    timeout=60,
                    head=branch,
                )
                if per_branch is None:
                    return None
                self._merged_branch_cache[branch] = per_branch
            match = self._match_merged_pr(
                self._merged_branch_cache[branch], oid, default_branch_name
            )
            if match is not None or self._github_error is not None:
                return match
        return None

    def check_merge_status(self, branch: str | None, oid: str) -> MergeCheckResult:
        """Check whether `oid` landed in origin's default branch and has no open PR."""
        with self._lock:
            self._ensure_origin()

            branch_names: tuple[str, ...] = ()
            if branch is not None:
                upstream = upstream_branch_name(self.main_repo, branch)
                branch_names = (branch, upstream) if upstream else (branch,)

            # Check open PRs first so an active PR protects the worktree even if its
            # current commit happens to be an ancestor of the default branch.
            has_open = self._has_open_pr(branch_names)
            if has_open is None:
                return MergeCheckResult("github-unreachable", detail=self._github_error)
            if has_open:
                return MergeCheckResult("open-pr")

            if self._remote_error is not None:
                if self._github_slug is not None:
                    return MergeCheckResult("github-unreachable", detail=self._remote_error)
                return MergeCheckResult("remote-unreachable", detail=self._remote_error)

            default_branch_name: str | None = None
            if self._default_branch is not None:
                default_branch_name, target_oid = self._default_branch
                if is_commit_ancestor(self.main_repo, oid, target_oid):
                    return MergeCheckResult("merged", reason=f"in-origin/{default_branch_name}")

            if branch_names and self._github_slug is not None and default_branch_name is not None:
                pr_number = self._find_merged_pr(branch_names, oid, default_branch_name)
                if self._github_error is not None:
                    return MergeCheckResult("github-unreachable", detail=self._github_error)
                if pr_number is not None:
                    return MergeCheckResult("merged", reason=f"pr-{pr_number}-merged")

            return MergeCheckResult("not-merged")
