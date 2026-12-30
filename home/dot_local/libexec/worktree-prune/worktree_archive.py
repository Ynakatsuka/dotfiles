"""Untracked/ignored data classification, .env parity check, and verified archiving."""

from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import stat
import subprocess
from collections.abc import Callable
from dataclasses import dataclass
from datetime import UTC, datetime
from pathlib import Path
from typing import Any

DEFAULT_MAX_ARCHIVE_BYTES = 100_000_000  # 100 MB
DEFAULT_ARCHIVE_ROOT = Path("/mnt/data/archives")
ARCHIVE_SUBDIR = "worktree-prune"
DEFAULT_MIN_FREE_MARGIN_BYTES = 64 * 1024 * 1024  # 64 MiB headroom
COPY_CHUNK_BYTES = 1024 * 1024

# Unambiguous dependency and tool-cache directory names safe to skip anywhere.
UNAMBIGUOUS_REGENERABLE_DIRS = frozenset(
    {
        "node_modules",
        ".pnpm-store",
        ".npm",
        ".yarn",
        ".venv",
        "__pycache__",
        ".pytest_cache",
        ".ruff_cache",
        ".mypy_cache",
        ".hypothesis",
        ".tox",
        ".nox",
        ".next",
        ".nuxt",
        ".svelte-kit",
        ".astro",
        ".output",
        ".turbo",
        ".vite",
        ".parcel-cache",
        ".angular",
        ".gradle",
        "dbt_packages",
    }
)

# Generic output/cache directory names only treated as regenerable when anchored
# by a build/project manifest in their parent directory (or CACHEDIR.TAG for .cache).
MANIFEST_ANCHORED_BUILD_DIRS = frozenset(
    {"dist", "build", ".build", "target", "coverage", "htmlcov"}
)

BUILD_MANIFEST_FILES = frozenset(
    {
        "package.json",
        "tsconfig.json",
        "Cargo.toml",
        "dbt_project.yml",
        "pyproject.toml",
        "setup.py",
        "setup.cfg",
        "Makefile",
        "CMakeLists.txt",
        "Package.swift",
        "build.gradle",
        "build.gradle.kts",
        "pom.xml",
        "go.mod",
        "vite.config.ts",
        "vite.config.js",
        "vite.config.mjs",
        "next.config.js",
        "next.config.mjs",
        "next.config.ts",
    }
)

REGENERABLE_FILE_NAMES = frozenset(
    {
        ".coverage",
        ".eslintcache",
        ".stylelintcache",
        ".DS_Store",
        "Thumbs.db",
    }
)

REGENERABLE_FILE_SUFFIXES = (".pyc", ".pyo", ".tsbuildinfo")
NON_SLUG_CHARS = re.compile(r"[^A-Za-z0-9._-]+")


class ArchiveError(RuntimeError):
    """Raised when archiving or verifying non-regenerable files fails."""


@dataclass(frozen=True)
class NonRegenerableEntry:
    rel_path: str
    size: int
    mtime: float
    is_symlink: bool


@dataclass(frozen=True)
class IgnoredContentResult:
    env_differs: bool
    unarchivable: bool
    unreadable: bool
    exceeded_limit: bool
    non_regen_files: tuple[NonRegenerableEntry, ...]
    non_regen_bytes: int
    latest_mtime: float | None


def is_env_filename(name: str) -> bool:
    return name == ".env" or name.startswith(".env.") or name == ".envrc"


def _parent_has_build_manifest(directory: Path) -> bool:
    parent = directory.parent
    try:
        with os.scandir(parent) as iterator:
            return any(entry.name in BUILD_MANIFEST_FILES for entry in iterator)
    except OSError:
        return False


def is_regenerable_dir(name: str, full_path: Path, *, inside_non_regen: bool = False) -> bool:
    if name in UNAMBIGUOUS_REGENERABLE_DIRS or name.endswith(".egg-info"):
        return True
    if name == "venv":
        try:
            return (full_path / "pyvenv.cfg").is_file()
        except OSError:
            return False
    if inside_non_regen:
        # Never skip generic names like outputs/build or data/target inside user data trees.
        return False
    if name == ".cache":
        try:
            return (full_path / "CACHEDIR.TAG").is_file() or _parent_has_build_manifest(full_path)
        except OSError:
            return False
    if name in MANIFEST_ANCHORED_BUILD_DIRS:
        return _parent_has_build_manifest(full_path)
    return False


def is_regenerable_file(name: str) -> bool:
    return name in REGENERABLE_FILE_NAMES or name.endswith(REGENERABLE_FILE_SUFFIXES)


def _has_regenerable_ancestor(worktree_path: Path, rel_path: str) -> bool:
    parts = Path(rel_path.rstrip("/")).parts
    current = worktree_path
    for part in parts[:-1]:
        current = current / part
        if is_regenerable_dir(part, current, inside_non_regen=False):
            return True
    return False


def _files_match(worktree_file: Path, main_file: Path) -> bool:
    try:
        wt_lstat = worktree_file.lstat()
        main_stat = main_file.stat()
    except OSError:
        return False
    if not stat.S_ISREG(main_stat.st_mode):
        return False
    if stat.S_ISLNK(wt_lstat.st_mode):
        # Only accept a symlink .env when it resolves to the exact main-repo file.
        try:
            if os.path.realpath(worktree_file) != os.path.realpath(main_file):
                return False
        except OSError:
            return False
        return True
    if not stat.S_ISREG(wt_lstat.st_mode):
        return False
    if wt_lstat.st_size != main_stat.st_size:
        return False
    try:
        with worktree_file.open("rb") as left, main_file.open("rb") as right:
            while True:
                left_chunk = left.read(COPY_CHUNK_BYTES)
                right_chunk = right.read(COPY_CHUNK_BYTES)
                if left_chunk != right_chunk:
                    return False
                if not left_chunk:
                    return True
    except OSError:
        return False


def _env_matches_main_repo(worktree_path: Path, main_repo_path: Path, rel_path: str) -> bool:
    return _files_match(worktree_path / rel_path, main_repo_path / rel_path)


def inspect_ignored_content(
    worktree_path: Path,
    main_repo_path: Path,
    *,
    max_archive_bytes: int | None = None,
) -> IgnoredContentResult:
    """Classify git-ignored files in a clean worktree without descending into regenerable trees."""
    result = subprocess.run(
        [
            "git",
            "-C",
            str(worktree_path),
            "--no-optional-locks",
            "ls-files",
            "--others",
            "--ignored",
            "--exclude-standard",
            "--directory",
            "-z",
        ],
        check=True,
        capture_output=True,
    )

    entries: list[NonRegenerableEntry] = []
    seen_rels: set[str] = set()
    total_bytes = 0
    latest_mtime: float | None = None
    env_differs = False
    unarchivable = False
    unreadable = False
    exceeded_limit = False

    def record_file(rel: str, full: Path) -> None:
        nonlocal total_bytes, latest_mtime, env_differs, unarchivable, unreadable, exceeded_limit
        if rel in seen_rels:
            return
        seen_rels.add(rel)
        name = Path(rel).name
        if is_env_filename(name):
            try:
                env_info = full.lstat()
            except OSError:
                env_differs = True
                return
            latest_mtime = (
                env_info.st_mtime
                if latest_mtime is None
                else max(latest_mtime, env_info.st_mtime)
            )
            if not _env_matches_main_repo(worktree_path, main_repo_path, rel):
                env_differs = True
            return
        if is_regenerable_file(name):
            return
        try:
            info = full.lstat()
        except OSError:
            unreadable = True
            return

        if stat.S_ISLNK(info.st_mode):
            entries.append(NonRegenerableEntry(rel, 0, info.st_mtime, True))
            latest_mtime = info.st_mtime if latest_mtime is None else max(latest_mtime, info.st_mtime)
            return
        if not stat.S_ISREG(info.st_mode):
            unarchivable = True
            return

        entries.append(NonRegenerableEntry(rel, info.st_size, info.st_mtime, False))
        total_bytes += info.st_size
        latest_mtime = info.st_mtime if latest_mtime is None else max(latest_mtime, info.st_mtime)
        if max_archive_bytes is not None and total_bytes >= max_archive_bytes:
            exceeded_limit = True

    def walk_ignored_dir(rel_dir: str, full_dir: Path) -> None:
        nonlocal unreadable
        pending = [(rel_dir.rstrip("/"), full_dir)]
        while pending and not exceeded_limit and not env_differs:
            cur_rel, cur_full = pending.pop()
            try:
                with os.scandir(cur_full) as iterator:
                    dir_entries = list(iterator)
            except OSError:
                unreadable = True
                continue
            for item in dir_entries:
                if exceeded_limit or env_differs:
                    break
                item_rel = f"{cur_rel}/{item.name}" if cur_rel else item.name
                item_full = Path(item.path)
                try:
                    is_dir = item.is_dir(follow_symlinks=False)
                except OSError:
                    unreadable = True
                    continue
                if is_dir:
                    if is_regenerable_dir(item.name, item_full, inside_non_regen=True):
                        continue
                    pending.append((item_rel, item_full))
                else:
                    record_file(item_rel, item_full)

    file_rels: list[str] = []
    dir_rels: list[str] = []
    for raw in result.stdout.split(b"\0"):
        if not raw:
            continue
        rel = os.fsdecode(raw)
        if rel.endswith("/"):
            if _has_regenerable_ancestor(worktree_path, rel):
                continue
            dir_rels.append(rel.rstrip("/"))
        else:
            # Always check .env* files even if an ancestor has a generic build directory name.
            if not is_env_filename(Path(rel).name) and _has_regenerable_ancestor(worktree_path, rel):
                continue
            file_rels.append(rel)

    # Check direct files (including .env*) before descending into potentially large directories.
    for rel in file_rels:
        record_file(rel, worktree_path / rel)
        if env_differs:
            break

    if not env_differs:
        last_walked: str | None = None
        for clean_rel in sorted(set(dir_rels)):
            if exceeded_limit or env_differs:
                break
            if last_walked is not None and clean_rel.startswith(f"{last_walked}/"):
                continue
            full = worktree_path / clean_rel
            if is_regenerable_dir(Path(clean_rel).name, full, inside_non_regen=False):
                # Even in a regenerable build output directory, check direct children for .env* files.
                if Path(clean_rel).name in MANIFEST_ANCHORED_BUILD_DIRS:
                    try:
                        with os.scandir(full) as iterator:
                            for child in iterator:
                                if is_env_filename(child.name):
                                    record_file(f"{clean_rel}/{child.name}", Path(child.path))
                    except OSError:
                        unreadable = True
                continue
            last_walked = clean_rel
            walk_ignored_dir(clean_rel, full)

    entries.sort(key=lambda item: item.rel_path)
    return IgnoredContentResult(
        env_differs=env_differs,
        unarchivable=unarchivable,
        unreadable=unreadable,
        exceeded_limit=exceeded_limit,
        non_regen_files=tuple(entries),
        non_regen_bytes=total_bytes,
        latest_mtime=latest_mtime,
    )


def _check_base_archive_subdir(archive_root: Path) -> str | None:
    base_dir = archive_root / ARCHIVE_SUBDIR
    try:
        base_info = base_dir.lstat()
    except FileNotFoundError:
        return None
    except OSError:
        return "archive-unavailable"
    if stat.S_ISLNK(base_info.st_mode) or not stat.S_ISDIR(base_info.st_mode):
        return "archive-unavailable"
    if base_info.st_uid != os.geteuid():
        return "archive-unavailable"
    return None


def check_archive_destination(
    archive_root: Path,
    required_bytes: int,
    *,
    min_free_margin_bytes: int = DEFAULT_MIN_FREE_MARGIN_BYTES,
) -> str | None:
    """Return a keep-reason if `archive_root` cannot safely store `required_bytes`, else None."""
    try:
        info = archive_root.lstat()
    except OSError:
        return "archive-unavailable"
    if stat.S_ISLNK(info.st_mode) or not stat.S_ISDIR(info.st_mode):
        return "archive-unavailable"
    if not os.access(archive_root, os.W_OK | os.X_OK):
        return "archive-unavailable"
    sub_problem = _check_base_archive_subdir(archive_root)
    if sub_problem is not None:
        return sub_problem
    try:
        usage = shutil.disk_usage(archive_root)
    except OSError:
        return "archive-unavailable"
    if usage.free < required_bytes + min_free_margin_bytes:
        return "archive-insufficient-space"
    return None


def _archive_slug(worktree_path: Path, now_epoch: float) -> str:
    timestamp = datetime.fromtimestamp(now_epoch, UTC).strftime("%Y%m%dT%H%M%SZ")
    home = Path.home()
    try:
        rel_text = str(worktree_path.relative_to(home))
    except ValueError:
        rel_text = str(worktree_path).lstrip("/")
    slug = NON_SLUG_CHARS.sub("_", rel_text.replace("/", "__")).strip("_") or "worktree"
    digest = hashlib.sha256(str(worktree_path).encode("utf-8", "surrogateescape")).hexdigest()[:10]
    max_slug_len = 140
    if len(slug) > max_slug_len:
        slug = slug[-max_slug_len:].lstrip("_")
    return f"{timestamp}__{slug}__{digest}"


def _ensure_owner_dir(path: Path) -> None:
    try:
        os.mkdir(path, 0o700)
    except FileExistsError:
        pass
    info = path.lstat()
    if stat.S_ISLNK(info.st_mode) or not stat.S_ISDIR(info.st_mode):
        raise ArchiveError("archive-unavailable")
    if info.st_uid != os.geteuid():
        raise ArchiveError("archive-unavailable")
    fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        os.fchmod(fd, 0o700)
    finally:
        os.close(fd)


def _create_exclusive_archive_dir(base_dir: Path, slug: str) -> Path:
    for suffix in range(1000):
        candidate = base_dir / (slug if suffix == 0 else f"{slug}__{suffix}")
        try:
            os.mkdir(candidate, 0o700)
        except FileExistsError:
            continue
        fd = os.open(candidate, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            os.fchmod(fd, 0o700)
        finally:
            os.close(fd)
        return candidate
    raise ArchiveError("could not allocate unique archive directory")


def _makedirs_owner_only(root: Path, rel_parent: Path) -> Path:
    current = root
    for part in rel_parent.parts:
        if part in ("", "."):
            continue
        current = current / part
        _ensure_owner_dir(current)
    return current


def _sha256_file(path: Path) -> tuple[str, int]:
    digest = hashlib.sha256()
    size = 0
    with path.open("rb") as handle:
        while True:
            chunk = handle.read(COPY_CHUNK_BYTES)
            if not chunk:
                break
            digest.update(chunk)
            size += len(chunk)
    return digest.hexdigest(), size


def archive_and_verify(
    worktree_path: Path,
    entries: tuple[NonRegenerableEntry, ...],
    archive_root: Path,
    metadata: dict[str, Any],
    *,
    now_epoch: float,
    min_free_margin_bytes: int = DEFAULT_MIN_FREE_MARGIN_BYTES,
    after_copy_hook: Callable[[Path], None] | None = None,
) -> Path:
    """Copy non-regenerable files with owner-only permissions and verify byte-for-byte."""
    total_bytes = sum(entry.size for entry in entries)
    dest_problem = check_archive_destination(
        archive_root, total_bytes, min_free_margin_bytes=min_free_margin_bytes
    )
    if dest_problem is not None:
        raise ArchiveError(dest_problem)

    for entry in entries:
        if is_env_filename(Path(entry.rel_path).name):
            raise ArchiveError(f"refusing to archive env file: {entry.rel_path}")

    base_dir = archive_root / ARCHIVE_SUBDIR
    _ensure_owner_dir(base_dir)
    slug = _archive_slug(worktree_path, now_epoch)
    archive_dir = _create_exclusive_archive_dir(base_dir, slug)

    try:
        files_root = archive_dir / "files"
        os.mkdir(files_root, 0o700)
        os.chmod(files_root, 0o700)

        expected_records: list[dict[str, Any]] = []
        source_snapshots: dict[str, tuple[int, int]] = {}

        for entry in entries:
            src = worktree_path / entry.rel_path
            rel_obj = Path(entry.rel_path)
            if rel_obj.is_absolute() or ".." in rel_obj.parts:
                raise ArchiveError(f"unsafe relative path: {entry.rel_path}")
            dst_parent = _makedirs_owner_only(files_root, rel_obj.parent)
            dst = dst_parent / rel_obj.name

            src_before = src.lstat()
            if entry.is_symlink:
                if not stat.S_ISLNK(src_before.st_mode):
                    raise ArchiveError(f"source changed type: {entry.rel_path}")
                target = os.readlink(src)
                os.symlink(target, dst)
                expected_records.append(
                    {"path": entry.rel_path, "type": "symlink", "target": target}
                )
                continue

            if not stat.S_ISREG(src_before.st_mode):
                raise ArchiveError(f"source is not a regular file: {entry.rel_path}")

            digest = hashlib.sha256()
            copied_size = 0
            fd = os.open(dst, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
            with os.fdopen(fd, "wb") as out_handle, src.open("rb") as in_handle:
                while True:
                    chunk = in_handle.read(COPY_CHUNK_BYTES)
                    if not chunk:
                        break
                    out_handle.write(chunk)
                    digest.update(chunk)
                    copied_size += len(chunk)
                os.fchmod(out_handle.fileno(), 0o600)

            src_after = src.lstat()
            if (src_before.st_size, src_before.st_mtime_ns) != (
                src_after.st_size,
                src_after.st_mtime_ns,
            ) or copied_size != src_after.st_size:
                raise ArchiveError(f"source file changed during copy: {entry.rel_path}")
            source_snapshots[entry.rel_path] = (src_after.st_size, src_after.st_mtime_ns)
            expected_records.append(
                {
                    "path": entry.rel_path,
                    "type": "file",
                    "size": copied_size,
                    "sha256": digest.hexdigest(),
                }
            )

        if after_copy_hook is not None:
            after_copy_hook(archive_dir)

        _verify_archive_tree(worktree_path, files_root, expected_records, source_snapshots)

        manifest = {
            **metadata,
            "archivedAt": datetime.fromtimestamp(now_epoch, UTC).isoformat(),
            "worktreePath": str(worktree_path),
            "fileCount": len(expected_records),
            "totalBytes": sum(r.get("size", 0) for r in expected_records),
            "files": expected_records,
        }
        manifest_path = archive_dir / "manifest.json"
        fd = os.open(manifest_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            # ensure_ascii=True safely encodes surrogate-escaped non-UTF-8 filenames.
            json.dump(manifest, handle, indent=2, ensure_ascii=True)
            handle.write("\n")
            os.fchmod(handle.fileno(), 0o600)
        return archive_dir
    except ValueError as error:
        shutil.rmtree(archive_dir, ignore_errors=True)
        raise ArchiveError(f"failed to serialize archive metadata: {error}") from error
    except BaseException:
        shutil.rmtree(archive_dir, ignore_errors=True)
        raise


def _verify_archive_tree(
    worktree_path: Path,
    files_root: Path,
    expected_records: list[dict[str, Any]],
    source_snapshots: dict[str, tuple[int, int]],
) -> None:
    if (files_root.lstat().st_mode & 0o077) != 0:
        raise ArchiveError("archive files root permissions are too broad")

    actual_paths: set[str] = set()
    for dirpath, dirnames, filenames in os.walk(files_root, followlinks=False):
        current = Path(dirpath)
        if (current.lstat().st_mode & 0o077) != 0:
            raise ArchiveError(f"archive directory permissions are too broad: {current}")
        for dirname in dirnames:
            sub = current / dirname
            if sub.is_symlink():
                actual_paths.add(str(sub.relative_to(files_root)))
        for filename in filenames:
            file_path = current / filename
            actual_paths.add(str(file_path.relative_to(files_root)))

    expected_paths = {record["path"] for record in expected_records}
    if actual_paths != expected_paths:
        raise ArchiveError(
            f"archive file set mismatch: expected {len(expected_paths)}, found {len(actual_paths)}"
        )

    for record in expected_records:
        rel_path = record["path"]
        dst = files_root / rel_path
        src = worktree_path / rel_path
        dst_info = dst.lstat()
        if record["type"] == "symlink":
            if not stat.S_ISLNK(dst_info.st_mode):
                raise ArchiveError(f"archived symlink has wrong type: {rel_path}")
            if os.readlink(dst) != record["target"] or os.readlink(src) != record["target"]:
                raise ArchiveError(f"archived symlink target mismatch: {rel_path}")
            continue

        if not stat.S_ISREG(dst_info.st_mode):
            raise ArchiveError(f"archived file has wrong type: {rel_path}")
        if (dst_info.st_mode & 0o077) != 0:
            raise ArchiveError(f"archived file permissions are too broad: {rel_path}")
        dst_sha, dst_size = _sha256_file(dst)
        if dst_size != record["size"] or dst_sha != record["sha256"]:
            raise ArchiveError(f"archived file content mismatch: {rel_path}")

        src_info = src.lstat()
        if (src_info.st_size, src_info.st_mtime_ns) != source_snapshots[rel_path]:
            raise ArchiveError(f"source file changed before verification finished: {rel_path}")
