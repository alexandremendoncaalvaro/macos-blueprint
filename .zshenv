# macOS path_helper reorders PATH after .zshenv on login.
typeset -U PATH path
dotfiles_path() {
  path=("$HOME/dotfiles/scripts" "${MISE_DATA_DIR:-$HOME/.local/share/mise}/shims" /opt/homebrew/bin /opt/homebrew/sbin "${path[@]}" "$HOME/.local/bin")
}
alias mac='dotfiles.sh'

# External SSD — redirect caches and tool data to external storage.
# Path is configured per machine in ~/.dotfiles.local (not versioned).
# Vars are only exported when the volume is actually mounted.
[[ -f "$HOME/.dotfiles.local" ]] && source "$HOME/.dotfiles.local"
if [[ -n "${DOTFILES_EXTERNAL_SSD:-}" ]]; then
  if ! source "$HOME/dotfiles/scripts/storage.sh" || ! verify_volume >/dev/null; then
    # Also drop inherited paths from a shell opened before the disk changed.
    path=("${(@)path:#$DOTFILES_EXTERNAL_SSD/*}")
    path=("${(@)path:#$HOME/.local/share/mise/shims}")
    export MISE_DATA_DIR="$HOME/.local/share/mise-offline"
    unset HOMEBREW_CACHE PLAYWRIGHT_BROWSERS_PATH CARGO_HOME RUSTUP_HOME npm_config_cache UV_CACHE_DIR PIP_CACHE_DIR
    dotfiles_path
    return 0
  fi
  export HOMEBREW_CACHE="$DOTFILES_EXTERNAL_SSD/Homebrew/Cache"
  export PLAYWRIGHT_BROWSERS_PATH="$DOTFILES_EXTERNAL_SSD/playwright"
  export MISE_DATA_DIR="$DOTFILES_EXTERNAL_SSD/mise"
  export RUSTUP_HOME="$DOTFILES_EXTERNAL_SSD/rustup"
  export CARGO_HOME="$DOTFILES_EXTERNAL_SSD/cargo"
  export npm_config_cache="$DOTFILES_EXTERNAL_SSD/npm-cache"
  export UV_CACHE_DIR="$DOTFILES_EXTERNAL_SSD/uv-cache"
  export PIP_CACHE_DIR="$DOTFILES_EXTERNAL_SSD/pip-cache"
fi
dotfiles_path
