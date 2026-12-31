#!/usr/bin/env bash
# apt package sets declared in bootstrap/linux/packages/<name>.toml. Source after common.sh.

APT_DIR=/etc/apt

# Print the files, other than the one mise writes, that register a repository URL.
# A file that also registers another repository is an error, because the caller disables whole files.
list_registered_apt_sources() {
  local uri="$1" file status
  for file in "$APT_DIR"/sources.list "$APT_DIR"/sources.list.d/*.list "$APT_DIR"/sources.list.d/*.sources; do
    case "$file" in */mise-*.sources) continue ;; esac
    [ -f "$file" ] || continue
    status=0
    URI="$uri" awk '
      /^[[:space:]]*(deb|deb-src|[Uu][Rr][Ii][Ss]:)[[:space:]]/ { if (index($0, ENVIRON["URI"])) same = 1; else other = 1 }
      END { exit same ? (other ? 11 : 10) : 0 }
    ' "$file" || status=$?
    case "$status" in
      0) ;;
      10) printf '%s\n' "$file" ;;
      11)
        echo "[ERROR] $file registers $uri together with other repositories. Remove its $uri entry and run this again." >&2
        return 1
        ;;
      *)
        echo "[ERROR] Could not read $file." >&2
        return 1
        ;;
    esac
  done
}

# Usage: apply_apt_packages <name>
# Install a package set and its apt source, if it declares one.
#
# apt-get update fails when two files register one repository with different
# Signed-By values, so files written by a vendor script or an earlier version of
# this bootstrap are renamed to <file>.disabled, which apt ignores.
apply_apt_packages() {
  local name="$1" config uri registered="" file
  config="$BOOTSTRAP_DIR/linux/packages/$name.toml"
  uri="$(sed -n 's/^uris = "\(.*\)"$/\1/p' "$config")"
  if [ -n "$uri" ]; then
    registered="$(list_registered_apt_sources "$uri")"
  fi

  while IFS= read -r file; do
    [ -n "$file" ] || continue
    log "Replacing $file with $APT_DIR/sources.list.d/mise-$name.sources"
    run sudo mv "$file" "$file.disabled"
  done <<<"$registered"

  if apply_mise_bootstrap "$config" packages apply; then return 0; fi

  # Without the new source, put the old one back so the packages keep getting updates.
  if [ ! -e "$APT_DIR/sources.list.d/mise-$name.sources" ]; then
    while IFS= read -r file; do
      [ -n "$file" ] || continue
      run sudo mv "$file.disabled" "$file"
    done <<<"$registered"
  fi
  echo "[ERROR] Could not install the packages in $config." >&2
  return 1
}
