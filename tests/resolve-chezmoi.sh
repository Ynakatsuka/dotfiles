#!/usr/bin/env bash
# Resolve chezmoi before tests replace HOME or restrict PATH.
set -euo pipefail

if ! chezmoi_bin=$(type -P chezmoi); then
  echo 'resolve-chezmoi: chezmoi was not found on PATH' >&2
  exit 1
fi
if [[ "$chezmoi_bin" != /* ]]; then
  chezmoi_bin="$PWD/$chezmoi_bin"
fi

mise_bin=$(type -P mise || :)
# A symlink shim can point to mise even when mise itself is outside PATH.
if [[ -L "$chezmoi_bin" ]]; then
  shim_target=$(readlink "$chezmoi_bin")
  if [[ "${shim_target##*/}" == mise ]]; then
    if [[ "$shim_target" != /* ]]; then
      shim_target="${chezmoi_bin%/*}/$shim_target"
    fi
    mise_bin=$shim_target
  fi
fi

# Also recognize shims in the standard directory that invoke mise via PATH.
if [[ "$chezmoi_bin" == */mise/shims/chezmoi || (-n "$mise_bin" && "$chezmoi_bin" -ef "$mise_bin") ]]; then
  shim=$chezmoi_bin
  if [[ -z "$mise_bin" ]]; then
    printf 'resolve-chezmoi: %s is a mise shim, but mise was not found on PATH\n' "$shim" >&2
    exit 1
  fi
  if ! chezmoi_bin=$("$mise_bin" which chezmoi); then
    printf 'resolve-chezmoi: mise which chezmoi failed for %s\n' "$shim" >&2
    exit 1
  fi
  if [[ "$chezmoi_bin" -ef "$shim" ]]; then
    printf 'resolve-chezmoi: mise which chezmoi returned a shim: %s\n' "$chezmoi_bin" >&2
    exit 1
  fi
fi

if [[ "$chezmoi_bin" != /* || ! -f "$chezmoi_bin" || ! -x "$chezmoi_bin" ]]; then
  printf 'resolve-chezmoi: expected an absolute path to an executable file, got %q\n' "$chezmoi_bin" >&2
  exit 1
fi
printf '%s\n' "$chezmoi_bin"
