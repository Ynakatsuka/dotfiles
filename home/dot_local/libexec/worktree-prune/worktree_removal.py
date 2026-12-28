"""Removal check shared by prune-old-worktrees and prune-merged-worktrees."""

from __future__ import annotations

import os
import stat
from pathlib import Path


def has_undeletable_content(worktree: str | Path) -> bool:
    """Return whether permissions would stop the deletion of a worktree midway.

    `git worktree remove` deletes files one by one and unregisters the worktree
    even when a deletion fails, so this has to be known before it starts.

    Deleting an entry needs write access to the directory that holds it, not to
    the entry itself: another user's empty directory can go, while a file inside
    a read-only directory cannot. A directory that cannot be listed counts as
    undeletable, because nothing shows whether it is empty.
    """
    root = os.fspath(worktree)
    if not _can_delete_entries(os.path.dirname(root), [root]):
        return True
    pending = [root]
    while pending:
        directory = pending.pop()
        try:
            with os.scandir(directory) as iterator:
                entries = list(iterator)
            if entries and not _can_delete_entries(directory, [entry.path for entry in entries]):
                return True
        except PermissionError:
            return True
        except FileNotFoundError:
            # Something else deleted it after its parent was listed.
            continue
        pending.extend(entry.path for entry in entries if entry.is_dir(follow_symlinks=False))
    return False


def _can_delete_entries(directory: str, entries: list[str]) -> bool:
    if not os.access(directory, os.W_OK | os.X_OK):
        return False
    info = os.stat(directory)
    # In a sticky directory, only the owner of the entry or the directory may delete.
    if not info.st_mode & stat.S_ISVTX or os.geteuid() in (0, info.st_uid):
        return True
    return all(os.lstat(entry).st_uid == os.geteuid() for entry in entries)
