#!/usr/bin/env bash
# shellcheck shell=bash
# Validate before provisioning. A directory can survive an unmount.
verify_volume() {
  local volume="${DOTFILES_EXTERNAL_SSD:-}" metadata actual mounted
  if [[ -z "$volume" ]]; then
    printf 'No external SSD configured\n'
    return 1
  fi
  if [[ "$volume" != /* || "$volume" == / || ! -d "$volume" || -L "$volume" ]] ||
     ! metadata=$(/usr/sbin/diskutil info -plist "$volume" 2>/dev/null) ||
     ! mounted=$(/usr/bin/plutil -extract MountPoint raw -o - - <<< "$metadata") ||
     [[ "$mounted" != "$volume" ]]; then
    printf 'Configured SSD unavailable or mount point differs (%s)\n' "$volume"
    return 1
  fi
  if ! actual=$(/usr/bin/plutil -extract VolumeUUID raw -o - - <<< "$metadata") ||
     [[ -z "$actual" || "$actual" != "${DOTFILES_EXTERNAL_SSD_UUID:-}" ]]; then
    printf 'SSD UUID missing or mismatched. Verify ~/.dotfiles.local before continuing.\n'
    return 1
  fi
}

verify_storage() {
  verify_volume || return 1
  local name link target failed=0
  for name in Dev Documents Downloads Desktop Pictures Movies Music .npm; do
    link="$HOME/$name"
    target="$DOTFILES_EXTERNAL_SSD/Home/$name"
    if [[ "$name" == .npm ]]; then target="$DOTFILES_EXTERNAL_SSD/npm-cache"; fi
    if [[ ! -L "$link" || "$(readlink "$link")" != "$target" || ! -d "$target" ]]; then
      printf 'Preserved ~/%s. Expected link to %s and an existing directory.\n' "$name" "$target"
      failed=1
    fi
  done
  return "$failed"
}

# Operational margin for large installs, not a prediction of package sizes.
require_space() {
  local volume="$1" minimum="$2" free
  if [[ ! "$minimum" =~ ^[1-9][0-9]{0,5}$ ]] ||
     ! free=$(df -Pk "$volume" | awk 'NR == 2 { print $4 }') ||
     [[ ! "$free" =~ ^[0-9]+$ ]]; then
    echo "Cannot verify free space on $volume (minimum $minimum GiB)." >&2
    return 1
  fi
  if (( free < minimum * 1048576 )); then
    echo "Need at least $minimum GiB available on $volume before installing or upgrading." >&2
    return 1
  fi
}

require_install_space() {
  require_space / "${DOTFILES_MIN_FREE_GIB:-25}" || return 1
  if [[ -n "$DOTFILES_EXTERNAL_SSD" ]]; then
    require_space "$DOTFILES_EXTERNAL_SSD" 5
  fi
}
