#!/usr/bin/env bash
# apt package sets declared in bootstrap/linux/packages/<name>.toml. Source after common.sh.

APT_DIR=/etc/apt

# Print the repository URL in a package set, or nothing when it has no apt source.
apt_source_uri() {
  sed -n 's/^uris = "\(.*\)"$/\1/p' "$BOOTSTRAP_DIR/linux/packages/$1.toml"
}

# Print the files, other than the one mise writes, that register a repository URL.
# A file that also registers another repository is an error, because the caller disables whole files.
list_registered_apt_sources() {
  local uri="$1" file found
  for file in "$APT_DIR"/sources.list "$APT_DIR"/sources.list.d/*.list "$APT_DIR"/sources.list.d/*.sources; do
    case "$file" in */mise-*.sources) continue ;; esac
    [ -f "$file" ] || continue
    if [ ! -r "$file" ]; then
      echo "[ERROR] Could not read $file." >&2
      return 1
    fi
    # URIs: takes several URLs, also on indented continuation lines.
    found="$(URI="$uri" awk '
      function check(url) { sub(/\/$/, "", url); if (url == ENVIRON["URI"]) same = 1; else other = 1 }
      /^[[:space:]]*#/ { next }
      /^[[:space:]]*(deb|deb-src)[[:space:]]/ {
        for (i = 2; i <= NF && $i !~ /^[a-z+]+:/; i++);
        check($i)
        next
      }
      /^[^[:space:]]/ { in_uris = (tolower($0) ~ /^uris:/); sub(/^[^:]*:/, "") }
      in_uris { for (i = 1; i <= NF; i++) check($i) }
      END { print (same ? (other ? "mixed" : "only") : "none") }
    ' "$file")"
    case "$found" in
      none) ;;
      only) printf '%s\n' "$file" ;;
      *)
        echo "[ERROR] $file registers $uri together with other repositories. Remove its $uri entry and run this again." >&2
        return 1
        ;;
    esac
  done
}

# Undo the renames in a list of files. A file that was not renamed stays as it is.
restore_apt_sources() {
  local file
  while IFS= read -r file; do
    if [ -n "$file" ] && [ ! -e "$file" ] && [ -e "$file.disabled" ]; then
      run sudo mv "$file.disabled" "$file"
    fi
  done <<<"$1"
}

# Usage: apply_apt_packages <name>
# Install a package set and its apt source, if it declares one.
#
# apt-get update fails when two files register one repository with different
# Signed-By values, so files written by a vendor script or an earlier version of
# this bootstrap are renamed to <file>.disabled, which apt ignores.
apply_apt_packages() {
  local name="$1" config mise_source uri registered="" file
  config="$BOOTSTRAP_DIR/linux/packages/$name.toml"
  mise_source="$APT_DIR/sources.list.d/mise-$name.sources"
  uri="$(apt_source_uri "$name")"
  if [ -n "$uri" ]; then
    registered="$(list_registered_apt_sources "$uri")"
  fi

  while IFS= read -r file; do
    [ -n "$file" ] || continue
    log "Replacing $file with $mise_source"
    # Keep an earlier .disabled file under a numbered name.
    if ! run sudo mv --backup=numbered "$file" "$file.disabled"; then
      restore_apt_sources "$registered"
      echo "[ERROR] Could not rename $file." >&2
      return 1
    fi
  done <<<"$registered"

  if apply_mise_bootstrap "$config" packages apply; then return 0; fi

  # Without the new source, put the old one back so the packages keep getting updates.
  if [ ! -e "$mise_source" ]; then
    restore_apt_sources "$registered"
  fi
  echo "[ERROR] Could not install the packages in $config." >&2
  return 1
}
