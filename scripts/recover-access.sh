#!/usr/bin/env bash
set -euo pipefail

access_paths=(
  dotfiles .dotfiles.local .gitconfig.local .zprofile .zshrc
  .ssh .aws .kube .gnupg .npmrc .netrc .git-credentials
  .config/macos-blueprint/packages.json
  .config/gh .config/git .config/rclone .config/gcloud
  .docker/config.json .wrangler
)

die() {
  printf '%s\n' "$*" >&2
  exit 1
}

require_real_parents() {
  local root="$1" parent="$2"
  while [[ "$parent" != . ]]; do
    [[ ! -L "$root/$parent" ]] || die "Refusing symlink parent: $parent"
    parent="$(dirname -- "$parent")"
  done
}

copy_entry() {
  local src="$1" dst="$2"
  local filters=()
  if [[ "${src##*/}" == .ssh ]]; then
    filters+=(--exclude=/agent/)
  fi
  if [[ -d "$src" ]]; then
    mkdir -m 700 "$dst"
    src="$src/"
    dst="$dst/"
  fi
  /usr/bin/rsync -rlpt --safe-links "${filters[@]+"${filters[@]}"}" -- "$src" "$dst"
  /bin/chmod -R -P go-rwx "${dst%/}"
}

same_entry() {
  local src="$1" dst="$2" changes
  local filters=()
  if [[ "${src##*/}" == .ssh ]]; then
    filters+=(--exclude=/agent/)
  fi
  [[ ! -L "$dst" ]] || return 1
  if [[ -d "$src" && -d "$dst" ]]; then
    changes="$(/usr/bin/rsync -rlnci --safe-links --delete "${filters[@]+"${filters[@]}"}" -- "$src/" "$dst/")" || return 1
    [[ -z "$changes" ]]
  elif [[ -f "$src" && -f "$dst" ]]; then
    /usr/bin/cmp -s "$src" "$dst"
  else
    return 1
  fi
}

write_access_snapshot() {
  local snapshot="$1" entry parent
  for entry in "${access_paths[@]}"; do
    parent="$(dirname -- "$entry")"
    require_real_parents "$HOME" "$parent"
    [[ ! -L "$HOME/$entry" ]] ||
      die "Review symlink before backup: $entry"
    [[ -e "$HOME/$entry" ]] || continue
    mkdir -p "$snapshot/$parent"
    copy_entry "$HOME/$entry" "$snapshot/$entry"
    same_entry "$HOME/$entry" "$snapshot/$entry" ||
      die "Backup verification failed: $entry"
    printf 'Saved %s\n' "$entry"
  done
  [[ -f "$snapshot/dotfiles/bootstrap.sh" ]] || die "The dotfiles checkout was not copied."
  : > "$snapshot/.complete"
}

restore_access_snapshot() {
  local snapshot="$1" entry parent stage
  local pending=()
  [[ -f "$snapshot/.complete" && ! -L "$snapshot/.complete" ]] ||
    die "This backup was not completed."

  for entry in "${access_paths[@]}"; do
    parent="$(dirname -- "$entry")"
    require_real_parents "$snapshot" "$parent"
    [[ ! -L "$snapshot/$entry" ]] ||
      die "Unexpected backup symlink: $entry"
    [[ -e "$snapshot/$entry" ]] || continue
    require_real_parents "$HOME" "$parent"
    if [[ -e "$HOME/$entry" || -L "$HOME/$entry" ]]; then
      same_entry "$snapshot/$entry" "$HOME/$entry" ||
        die "Destination differs from backup: $HOME/$entry"
    else
      pending+=("$entry")
    fi
  done

  for entry in "${pending[@]+"${pending[@]}"}"; do
    parent="$HOME/$(dirname -- "$entry")"
    mkdir -p "$parent"
    stage="$(mktemp -d "$parent/.access-restore.XXXXXXXX")"
    copy_entry "$snapshot/$entry" "$stage/entry"
    same_entry "$snapshot/$entry" "$stage/entry" ||
      die "Restore verification failed: $entry (copy staged at $stage)"
    [[ ! -e "$HOME/$entry" && ! -L "$HOME/$entry" ]] ||
      die "Destination appeared during restore: $HOME/$entry (copy staged at $stage)"
    /bin/mv -n "$stage/entry" "$HOME/$entry"
    [[ ! -e "$stage/entry" && ! -L "$stage/entry" ]] ||
      die "Could not publish restored entry: $entry (copy staged at $stage)"
    rmdir "$stage"
    printf 'Restored %s\n' "$entry"
  done
}
