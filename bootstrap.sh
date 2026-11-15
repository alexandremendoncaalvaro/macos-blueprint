#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# bootstrap.sh — macOS development environment
#
# Checks the state of every component before acting.
# Safe to run on a fresh machine or an existing one.
#
# Usage:
#   ./bootstrap.sh           — diagnose + fix everything
#   ./bootstrap.sh --check   — diagnose only, no changes made
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK_ONLY=false
[[ "${1:-}" == "--check" || "${1:-}" == "-c" ]] && CHECK_ONLY=true

# ── Machine-local config ──────────────────────────────────────────────────────
# ~/.dotfiles.local is not versioned — stores per-machine settings.
LOCAL_CONFIG="$HOME/.dotfiles.local"
DOTFILES_EXTERNAL_SSD=""
# Source defensively: a malformed line in ~/.dotfiles.local (e.g. an
# unquoted path containing a space) must not abort bootstrap before we
# have a chance to fix it. `set -e` fires *during* source execution, so
# trailing `|| true` cannot rescue us — we have to disable -e around the
# source call and report the failure ourselves.
if [[ -f "$LOCAL_CONFIG" ]]; then
  set +e
  # shellcheck disable=SC1090
  source "$LOCAL_CONFIG" 2>/dev/null
  src_status=$?
  set -e
  if (( src_status != 0 )); then
    printf "  \033[1;33m!\033[0m  ~/.dotfiles.local failed to source (exit %d) — ignoring its values for this run\n" "$src_status" >&2
  fi
fi

# ── Colors ────────────────────────────────────────────────────────────────────
RED='\033[1;31m'; GREEN='\033[1;32m'; YELLOW='\033[1;33m'
BLUE='\033[1;34m'; BOLD='\033[1m'; RESET='\033[0m'

ok()      { printf "${GREEN}  ✓${RESET}  %s\n" "$*"; }
fail()    { printf "${RED}  ✗${RESET}  %s\n" "$*"; }
warn()    { printf "${YELLOW}  !${RESET}  %s\n" "$*"; }
info()    { printf "${BLUE}  ·${RESET}  %s\n" "$*"; }
fixed()   { printf "${GREEN}  →${RESET}  %s\n" "$*"; }
section() { printf "\n${BOLD}── %s${RESET}\n\n" "$*"; }

# ── Result tracking ───────────────────────────────────────────────────────────
ERRORS=(); WARNINGS=(); APPLIED=()
record_error()   { ERRORS+=("$1");   fail "$1"; }
record_warning() { WARNINGS+=("$1"); warn "$1"; }
record_applied() { APPLIED+=("$1");  fixed "$1"; }

# ── Helpers ───────────────────────────────────────────────────────────────────

# Homebrew lives at different paths depending on architecture.
brew_prefix() { [[ "$(uname -m)" == "arm64" ]] && echo "/opt/homebrew" || echo "/usr/local"; }

# ─────────────────────────────────────────────────────────────────────────────
# 1. Xcode CLI Tools
# Required by Homebrew and git. Must exist before anything else.
# ─────────────────────────────────────────────────────────────────────────────
step_xcode() {
  section "Xcode CLI Tools"

  if xcode-select -p &>/dev/null; then
    ok "Installed at $(xcode-select -p)"
    return
  fi

  record_error "Xcode CLI tools not installed"

  if $CHECK_ONLY; then return; fi

  info "Launching installer — complete the popup, then re-run this script"
  xcode-select --install 2>/dev/null || true
  exit 1  # Cannot continue; remaining steps need CLT
}

# ─────────────────────────────────────────────────────────────────────────────
# 2. Homebrew
# Checks installation and architecture (Apple Silicon vs Intel prefix).
# ─────────────────────────────────────────────────────────────────────────────
step_homebrew() {
  section "Homebrew"

  local expected
  expected="$(brew_prefix)"

  if ! command -v brew &>/dev/null; then
    record_error "Homebrew not installed"
    if $CHECK_ONLY; then return; fi

    info "Installing Homebrew..."
    NONINTERACTIVE=1 /bin/bash -c \
      "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
    eval "$("${expected}/bin/brew" shellenv)"
    record_applied "Homebrew installed"
    return
  fi

  local actual
  actual="$(brew --prefix)"

  # Wrong architecture prefix means the wrong Homebrew was installed.
  if [[ "$actual" != "$expected" ]]; then
    record_error "Homebrew prefix mismatch: got '$actual', expected '$expected'"
    info "This usually means Homebrew was installed for the wrong architecture."
    info "Fix: uninstall and reinstall Homebrew for $(uname -m)."
    return
  fi

  ok "$(brew --version | head -1) at $actual"
}

# ─────────────────────────────────────────────────────────────────────────────
# 3. Homebrew packages
# Uses `brew bundle check` to detect what is missing before installing.
# ─────────────────────────────────────────────────────────────────────────────
step_brewbundle() {
  section "Homebrew Packages"

  local brewfile="$DOTFILES/Brewfile"

  if [[ ! -f "$brewfile" ]]; then
    record_warning "Brewfile not found at $brewfile — skipping"
    return
  fi

  if brew bundle check --file="$brewfile" &>/dev/null; then
    ok "All packages satisfied"
    return
  fi

  if $CHECK_ONLY; then
    # In check mode, show exactly what is missing.
    local missing_output
    missing_output="$(brew bundle check --file="$brewfile" --verbose 2>&1 | grep -i "not installed\|missing" || true)"
    if [[ -n "$missing_output" ]]; then
      while IFS= read -r line; do
        [[ -n "$line" ]] && record_warning "$line"
      done <<< "$missing_output"
    else
      record_warning "Some packages not satisfied (run brew bundle check --verbose for details)"
    fi
    return
  fi

  info "Running brew bundle install..."
  local bundle_output
  # The `&& { ... } || { ... }` pattern can technically run the second block
  # when the first succeeds but contains a failing command. Acceptable here:
  # the success block only runs `record_applied` (printf-only, never fails)
  # before we'd ever reach the failure block.
  # shellcheck disable=SC2015
  bundle_output="$(brew bundle install --file="$brewfile" 2>&1)" && {
    echo "$bundle_output"
    record_applied "brew bundle: all packages installed"
  } || {
    echo "$bundle_output"
    # Surface targeted errors instead of a generic failure message.
    local swiftlint_failed=false
    echo "$bundle_output" | grep -q "Installing swiftlint has failed" && swiftlint_failed=true

    if $swiftlint_failed && ! xcode-select -p 2>/dev/null | grep -q "Xcode.app"; then
      record_warning "swiftlint requires Xcode.app (not just CLI Tools) — install from App Store, then re-run"
    fi

    # Report any other failures.
    local other_failures
    other_failures="$(echo "$bundle_output" | grep -E "^Error:|has failed!" | grep -v swiftlint || true)"
    if [[ -n "$other_failures" ]]; then
      while IFS= read -r line; do
        [[ -n "$line" ]] && record_warning "brew bundle: $line"
      done <<< "$other_failures"
    fi

    # If swiftlint was the only failure, don't show the generic message.
    if ! $swiftlint_failed || [[ -n "$other_failures" ]]; then
      record_warning "brew bundle: some packages failed (see output above)"
    fi
  }

  # Update lockfile with exact installed versions.
  local lockscript="$DOTFILES/scripts/brew-lock.py"
  if [[ -x "$lockscript" ]] && command -v python3 &>/dev/null; then
    python3 "$lockscript"
    record_applied "Brewfile.lock.json updated"
  fi
}

# ─────────────────────────────────────────────────────────────────────────────
# 4. Dotfiles symlinks
# Verifies each managed file is:
#   a) present in the repo
#   b) symlinked (not a plain file)
#   c) pointing to the correct source in this repo
# ─────────────────────────────────────────────────────────────────────────────
step_dotfiles() {
  section "Dotfiles"

  local managed=(
    ".zshenv"
    ".gitconfig"
    ".gitignore_global"
    ".config/mise/config.toml"
    ".config/starship.toml"
  )

  for rel in "${managed[@]}"; do
    local src="$DOTFILES/$rel"
    local dst="$HOME/$rel"

    # Source file must exist in the repo.
    if [[ ! -f "$src" ]]; then
      record_warning "Not in repo: dotfiles/$rel — skipping"
      continue
    fi

    # Already a correct symlink — nothing to do.
    if [[ -L "$dst" && "$(readlink "$dst")" == "$src" ]]; then
      ok "~/$rel"
      continue
    fi

    # Exists as a regular file (not a symlink).
    if [[ -f "$dst" && ! -L "$dst" ]]; then
      record_warning "~/$rel is a regular file, not a symlink"
      if $CHECK_ONLY; then continue; fi
      mv "$dst" "${dst}.bak"
      info "Backed up original to ${dst}.bak"
      ln -sf "$src" "$dst"
      record_applied "~/$rel symlinked (original backed up)"
      continue
    fi

    # Symlink exists but points to the wrong place.
    if [[ -L "$dst" ]]; then
      record_warning "~/$rel → $(readlink "$dst") (wrong target)"
      if $CHECK_ONLY; then continue; fi
      ln -sf "$src" "$dst"
      record_applied "~/$rel re-linked to correct source"
      continue
    fi

    # Does not exist at all.
    record_warning "~/$rel not linked"
    if $CHECK_ONLY; then continue; fi
    mkdir -p "$(dirname "$dst")"
    ln -sf "$src" "$dst"
    record_applied "~/$rel symlinked"
  done
}

# ─────────────────────────────────────────────────────────────────────────────
# 5. Git identity (local, untracked)
# Keeps identity out of repo-managed ~/.gitconfig by using ~/.gitconfig.local.
# ─────────────────────────────────────────────────────────────────────────────
git_config_file_has_key() {
  local file="$1"
  local key="$2"
  git config --file "$file" --get "$key" >/dev/null 2>&1
}

git_config_file_get() {
  local file="$1"
  local key="$2"
  git config --file "$file" --get "$key" 2>/dev/null || true
}

git_config_file_includes_local() {
  local file="$1"
  [[ -e "$file" || -L "$file" ]] || return 1

  local include_path
  while IFS= read -r include_path; do
    case "$include_path" in
      "~/.gitconfig.local"|"$HOME/.gitconfig.local") return 0 ;;
    esac
  done < <(git config --file "$file" --get-all include.path 2>/dev/null || true)

  return 1
}

git_repo_managed_config_path() {
  local global_cfg="$HOME/.gitconfig"

  if [[ -L "$global_cfg" ]]; then
    local link_target
    link_target="$(readlink "$global_cfg")"
    if [[ "$link_target" == /* ]]; then
      echo "$link_target"
    else
      echo "$(cd "$(dirname "$global_cfg")" && pwd)/$link_target"
    fi
    return
  fi

  echo "$DOTFILES/.gitconfig"
}

git_repo_config_has_identity_entries() {
  local file="$1"
  [[ -f "$file" ]] || return 1
  git_config_file_has_key "$file" user.name && return 0
  git_config_file_has_key "$file" user.email && return 0
  return 1
}

resolve_git_identity_seed_values() {
  local __name_var="$1"
  local __email_var="$2"
  local resolved_name=""
  local resolved_email=""
  local global_cfg="$HOME/.gitconfig"
  local backup_cfg="$HOME/.gitconfig.bak"
  local prefer_backup_values="no"
  local global_name
  local global_email

  if [[ -L "$global_cfg" && -f "$backup_cfg" ]]; then
    local link_target
    link_target="$(readlink "$global_cfg")"
    if [[ "$link_target" != /* ]]; then
      link_target="$(cd "$(dirname "$global_cfg")" && pwd)/$link_target"
    fi
    if [[ "$link_target" == "$DOTFILES/.gitconfig" ]]; then
      prefer_backup_values="yes"
    fi
  fi

  global_name="$(git config --global --get user.name 2>/dev/null || true)"
  global_email="$(git config --global --get user.email 2>/dev/null || true)"

  if [[ -n "$global_name" && -n "$global_email" ]]; then
    resolved_name="$global_name"
    resolved_email="$global_email"
  else
    [[ -n "$global_name" ]] && resolved_name="$global_name"
    [[ -n "$global_email" ]] && resolved_email="$global_email"

    if [[ -z "$resolved_email" ]]; then
      resolved_email="$(git config --get user.email 2>/dev/null || true)"
    fi

    if [[ -f "$backup_cfg" ]]; then
      if [[ -z "$resolved_name" ]]; then
        resolved_name="$(git_config_file_get "$backup_cfg" user.name)"
      fi
      if [[ -z "$resolved_email" ]]; then
        resolved_email="$(git_config_file_get "$backup_cfg" user.email)"
      fi
    fi

    if [[ -z "$resolved_name" ]]; then
      local dscl_name
      dscl_name="$(dscl . -read "/Users/$USER" RealName 2>/dev/null | sed -n 's/^RealName:[[:space:]]*//p' | head -1)"
      if [[ -n "$dscl_name" ]]; then
        resolved_name="$dscl_name"
      elif id -F >/dev/null 2>&1; then
        resolved_name="$(id -F 2>/dev/null || true)"
      fi
    fi
  fi

  if [[ "$prefer_backup_values" == "yes" ]]; then
    local backup_name
    local backup_email
    backup_name="$(git_config_file_get "$backup_cfg" user.name)"
    backup_email="$(git_config_file_get "$backup_cfg" user.email)"
    [[ -n "$backup_name" ]] && resolved_name="$backup_name"
    [[ -n "$backup_email" ]] && resolved_email="$backup_email"
  fi

  printf -v "$__name_var" '%s' "$resolved_name"
  printf -v "$__email_var" '%s' "$resolved_email"
}

append_missing_identity_placeholders() {
  local file="$1"
  local need_name="$2"
  local need_email="$3"
  local add_name="no"
  local add_email="no"

  if [[ "$need_name" == "yes" ]] && ! grep -Eq '^[[:space:]]*#[[:space:]]*name[[:space:]]*=' "$file" 2>/dev/null; then
    add_name="yes"
  fi
  if [[ "$need_email" == "yes" ]] && ! grep -Eq '^[[:space:]]*#[[:space:]]*email[[:space:]]*=' "$file" 2>/dev/null; then
    add_email="yes"
  fi

  if [[ "$add_name" == "no" && "$add_email" == "no" ]]; then
    return 1
  fi

  {
    printf '\n[user]\n'
    [[ "$add_name" == "yes" ]] && printf '\t# name =\n'
    [[ "$add_email" == "yes" ]] && printf '\t# email =\n'
  } >> "$file"

  return 0
}

step_git_identity() {
  section "Git Identity"

  local global_cfg="$HOME/.gitconfig"
  local local_cfg="$HOME/.gitconfig.local"
  local repo_cfg
  repo_cfg="$(git_repo_managed_config_path)"

  local is_symlink="no"
  local includes_local="no"
  local local_exists="no"
  local local_has_name="no"
  local local_has_email="no"
  local repo_has_identity="no"

  [[ -L "$global_cfg" ]] && is_symlink="yes"
  git_config_file_includes_local "$global_cfg" && includes_local="yes"
  [[ -f "$local_cfg" ]] && local_exists="yes"

  if [[ "$local_exists" == "yes" ]]; then
    git_config_file_has_key "$local_cfg" user.name && local_has_name="yes"
    git_config_file_has_key "$local_cfg" user.email && local_has_email="yes"
  fi

  git_repo_config_has_identity_entries "$repo_cfg" && repo_has_identity="yes"

  info "~/.gitconfig is symlink? $is_symlink"
  info "~/.gitconfig includes ~/.gitconfig.local? $includes_local"
  info "~/.gitconfig.local exists? $local_exists"
  info "~/.gitconfig.local has user.name? $local_has_name"
  info "~/.gitconfig.local has user.email? $local_has_email"
  info "repo-managed config has user.name/email? $repo_has_identity"

  if $CHECK_ONLY; then return; fi

  local seed_name=""
  local seed_email=""
  resolve_git_identity_seed_values seed_name seed_email

  if [[ ! -f "$local_cfg" ]]; then
    : > "$local_cfg"
    chmod 0600 "$local_cfg" 2>/dev/null || true
    record_applied "~/.gitconfig.local created"
  fi

  if ! git_config_file_has_key "$local_cfg" user.name && [[ -n "$seed_name" ]]; then
    git config --file "$local_cfg" user.name "$seed_name"
    record_applied "~/.gitconfig.local: user.name set"
  fi

  if ! git_config_file_has_key "$local_cfg" user.email && [[ -n "$seed_email" ]]; then
    git config --file "$local_cfg" user.email "$seed_email"
    record_applied "~/.gitconfig.local: user.email set"
  fi

  # If email still missing after auto-resolve, ask interactively.
  if ! git_config_file_has_key "$local_cfg" user.email && [[ -t 0 && -t 1 ]]; then
    printf "  Enter git user email (leave empty to skip): "
    local prompted_email
    read -r prompted_email
    if [[ -n "$prompted_email" ]]; then
      git config --file "$local_cfg" user.email "$prompted_email"
      record_applied "~/.gitconfig.local: user.email set"
    fi
  fi

  # If name still missing, ask interactively.
  if ! git_config_file_has_key "$local_cfg" user.name && [[ -t 0 && -t 1 ]]; then
    printf "  Enter git user name (leave empty to skip): "
    local prompted_name
    read -r prompted_name
    if [[ -n "$prompted_name" ]]; then
      git config --file "$local_cfg" user.name "$prompted_name"
      record_applied "~/.gitconfig.local: user.name set"
    fi
  fi

  local need_name_placeholder="no"
  local need_email_placeholder="no"
  git_config_file_has_key "$local_cfg" user.name || need_name_placeholder="yes"
  git_config_file_has_key "$local_cfg" user.email || need_email_placeholder="yes"

  if append_missing_identity_placeholders "$local_cfg" "$need_name_placeholder" "$need_email_placeholder"; then
    record_applied "~/.gitconfig.local placeholders added for missing identity"
  fi

  if [[ ! -e "$global_cfg" && ! -L "$global_cfg" ]]; then
    : > "$global_cfg"
    record_applied "~/.gitconfig created"
  fi

  if git_config_file_includes_local "$global_cfg"; then
    ok "~/.gitconfig already includes ~/.gitconfig.local"
  else
    git config --file "$global_cfg" --add include.path "~/.gitconfig.local"
    record_applied "~/.gitconfig include added (~/.gitconfig.local)"
  fi

  repo_cfg="$(git_repo_managed_config_path)"
  if [[ -f "$repo_cfg" ]]; then
    local removed_any="no"

    if git_config_file_has_key "$repo_cfg" user.name; then
      git config --file "$repo_cfg" --unset-all user.name || true
      removed_any="yes"
    fi
    if git_config_file_has_key "$repo_cfg" user.email; then
      git config --file "$repo_cfg" --unset-all user.email || true
      removed_any="yes"
    fi

    if [[ "$removed_any" == "yes" ]]; then
      if ! grep -qF "# user.name and user.email must live in ~/.gitconfig.local" "$repo_cfg" 2>/dev/null; then
        printf '\n# user.name and user.email must live in ~/.gitconfig.local\n' >> "$repo_cfg"
      fi
      record_applied "repo-managed gitconfig identity keys removed"
    else
      ok "repo-managed gitconfig has no user.name/user.email keys"
    fi
  else
    record_warning "Repo-managed gitconfig not found at $repo_cfg"
  fi
}

# ─────────────────────────────────────────────────────────────────────────────
# 5b. SSH — agent + github host config
# Ensures ~/.ssh/config has an explicit Host github.com block with
# AddKeysToAgent so that opening a devcontainer (which forwards
# SSH_AUTH_SOCK from the host) finds the key already loaded. Without
# this, every reboot leaves the agent empty and git over SSH inside
# containers fails.
#
# Does NOT generate a key — only loads an existing one. Stays idempotent.
# ─────────────────────────────────────────────────────────────────────────────
step_ssh() {
  section "SSH"

  local ssh_dir="$HOME/.ssh"
  local cfg="$ssh_dir/config"
  local key=""

  # Locate first available key in preference order.
  for candidate in id_ed25519 id_rsa; do
    if [[ -f "$ssh_dir/$candidate" ]]; then
      key="$ssh_dir/$candidate"
      break
    fi
  done

  if [[ ! -d "$ssh_dir" ]]; then
    record_warning "$ssh_dir missing"
    if $CHECK_ONLY; then return; fi
    mkdir -p "$ssh_dir"
    chmod 700 "$ssh_dir"
    record_applied "$ssh_dir created (mode 700)"
  fi

  if [[ -z "$key" ]]; then
    record_warning "no SSH key found in $ssh_dir (id_ed25519, id_rsa)"
    info "Generate one with: ssh-keygen -t ed25519 -C \"<email>\""
    info "Then upload: gh ssh-key add ~/.ssh/id_ed25519.pub --title \"$(hostname -s)\""
  else
    ok "SSH key present: $(basename "$key")"
  fi

  # ── ~/.ssh/config: ensure github host block exists ───────────────────────
  if [[ ! -f "$cfg" ]]; then
    if $CHECK_ONLY; then
      record_warning "$cfg missing"
    else
      : > "$cfg"
      chmod 600 "$cfg"
      record_applied "$cfg created (mode 600)"
    fi
  fi

  if [[ -f "$cfg" ]] && grep -qE '^[[:space:]]*Host[[:space:]]+github\.com([[:space:]]|$)' "$cfg"; then
    ok "~/.ssh/config has Host github.com block"
  else
    record_warning "~/.ssh/config missing Host github.com block"
    if ! $CHECK_ONLY; then
      local key_path="${key:-$HOME/.ssh/id_ed25519}"
      {
        printf '\n# Added by dotfiles bootstrap — required for devcontainer SSH agent forwarding.\n'
        printf 'Host github.com\n'
        printf '  AddKeysToAgent yes\n'
        printf '  UseKeychain yes\n'
        printf '  IdentityFile %s\n' "$key_path"
        printf '  IdentitiesOnly yes\n'
      } >> "$cfg"
      chmod 600 "$cfg"
      record_applied "~/.ssh/config: Host github.com block added"
    fi
  fi

  # ── ssh-agent: load key if not already loaded ────────────────────────────
  if [[ -z "$key" ]]; then
    return
  fi

  if ssh-add -l 2>/dev/null | grep -q "$(ssh-keygen -lf "$key" 2>/dev/null | awk '{print $2}')"; then
    ok "SSH key already loaded in agent"
    return
  fi

  record_warning "SSH key not loaded in agent"
  if $CHECK_ONLY; then return; fi

  if ssh-add --apple-use-keychain "$key" 2>/dev/null \
       || ssh-add "$key" 2>/dev/null; then
    record_applied "SSH key loaded into agent ($(basename "$key"))"
  else
    record_warning "ssh-add failed — load manually: ssh-add $key"
  fi
}

# ─────────────────────────────────────────────────────────────────────────────
# 6. mise — toolchain manager
# Checks installation, shims on PATH, and runs `mise install` if any
# configured tool is missing. `mise install` is idempotent.
# ─────────────────────────────────────────────────────────────────────────────
step_mise() {
  section "mise"

  if ! command -v mise &>/dev/null; then
    record_error "mise not installed"
    if $CHECK_ONLY; then return; fi
    info "Installing mise via Homebrew..."
    brew install mise
    record_applied "mise installed"
  else
    ok "mise $(mise --version)"
  fi

  # Shims must be on PATH for non-interactive shells (scripts, editors, CI).
  local shims="$HOME/.local/share/mise/shims"
  if echo "$PATH" | tr ':' '\n' | grep -qxF "$shims"; then
    ok "Shims on PATH"
  else
    record_warning "Shims not on PATH — tools unavailable in non-interactive shells"
    info "Fix: ensure ~/.zshenv contains: export PATH=\"\$HOME/.local/share/mise/shims:\$PATH\""
  fi

  # mise doctor — surface any configuration issues.
  local doctor
  doctor="$(mise doctor 2>/dev/null || true)"
  if echo "$doctor" | grep -q "No problems found"; then
    ok "mise doctor: clean"
  else
    local issues
    issues="$(echo "$doctor" | grep -E "^\s+\S+.*: (no|warn)" || true)"
    if [[ -n "$issues" ]]; then
      while IFS= read -r line; do
        record_warning "mise doctor: $line"
      done <<< "$issues"
    fi
  fi

  if $CHECK_ONLY; then
    # In check mode, show what would be installed.
    local missing
    missing="$(mise ls --missing 2>/dev/null | awk '{print $1"@"$2}' || true)"
    if [[ -n "$missing" ]]; then
      while IFS= read -r tool; do
        record_warning "Missing tool: $tool"
      done <<< "$missing"
    else
      ok "All configured tools installed"
    fi
    return
  fi

  # Apply: mise install is a no-op if everything is already installed.
  local missing_tools
  missing_tools="$(mise ls --missing 2>/dev/null | awk '{print $1}' | wc -l | tr -d ' ')"
  if [[ "$missing_tools" -gt 0 ]]; then
    info "Installing $missing_tools tool(s) — this may take several minutes on first run..."
  fi
  info "Running mise install..."
  mise install
  record_applied "mise install"
}

# ─────────────────────────────────────────────────────────────────────────────
# 6b. TUI dependencies
# Ensures the interactive TUI has its Node.js dependencies installed.
# Runs after mise so that Node/npm are available.
# ─────────────────────────────────────────────────────────────────────────────
step_tui_deps() {
  section "TUI Dependencies"

  local tui_dir="$DOTFILES/scripts/tui"

  if [[ ! -f "$tui_dir/package.json" ]]; then
    info "No TUI package.json — skipping"
    return
  fi

  if [[ -d "$tui_dir/node_modules" ]]; then
    ok "TUI dependencies installed"
    return
  fi

  if ! command -v npm &>/dev/null; then
    record_warning "npm not available — TUI deps not installed (install Node via mise first)"
    return
  fi

  if $CHECK_ONLY; then
    record_warning "TUI dependencies not installed"
    return
  fi

  info "Running npm install..."
  (cd "$tui_dir" && npm install --production --silent)
  record_applied "TUI dependencies installed"
}

# ─────────────────────────────────────────────────────────────────────────────
# 7. Shell configuration
# Verifies .zshenv (PATH dedup + shims) and .zshrc (mise activate + starship).
# Does not touch Kiro CLI or OrbStack managed blocks.
# ─────────────────────────────────────────────────────────────────────────────
step_shell() {
  section "Shell Configuration"

  local zshenv="$HOME/.zshenv"
  local zshrc="$HOME/.zshrc"

  # .zshenv — must be a symlink to our dotfiles version.
  if [[ -L "$zshenv" && "$(readlink "$zshenv")" == "$DOTFILES/.zshenv" ]]; then
    ok ".zshenv → dotfiles (PATH dedup + shims)"
  elif [[ -f "$zshenv" ]]; then
    # Check if it has the right content even if not a symlink.
    if grep -q "typeset -U PATH" "$zshenv" && grep -q "mise/shims" "$zshenv"; then
      ok ".zshenv content correct (not a symlink — run step 4 to fix)"
    else
      record_warning ".zshenv exists but missing PATH dedup or shims config"
    fi
  else
    record_error ".zshenv missing — PATH dedup and mise shims not configured"
  fi

  # .zshrc — must contain mise activate, starship init, and fzf integration.
  # If missing, create a minimal baseline (other tools like Kiro can append to it later).
  if [[ ! -f "$zshrc" ]]; then
    if $CHECK_ONLY; then
      record_warning ".zshrc not found — run bootstrap to create a minimal baseline"
      return
    fi
    info "Creating minimal ~/.zshrc..."
    cat > "$zshrc" <<'ZSHRC'
# ~/.zshrc — baseline created by bootstrap.sh
# Other tools (Kiro, OrbStack, etc.) may append their own blocks below.

eval "$(mise activate zsh)"
eval "$(starship init zsh)"
ZSHRC
    record_applied "~/.zshrc created (minimal baseline)"
  fi

  local required_lines=(
    'eval "$(mise activate zsh)"|mise activate zsh'
    'eval "$(starship init zsh)"|starship init zsh'
  )

  for entry in "${required_lines[@]}"; do
    local pattern="${entry%%|*}"
    local label="${entry##*|}"

    if grep -qF "$pattern" "$zshrc" 2>/dev/null; then
      ok ".zshrc: $label"
    else
      if $CHECK_ONLY; then
        record_warning ".zshrc missing: $label"
        continue
      fi
      printf '\n%s\n' "$pattern" >> "$zshrc"
      record_applied ".zshrc: $label added"
    fi
  done

  # fzf shell integration (ctrl+r history search, ctrl+t file search).
  # Requires fzf >= 0.48. Falls back silently if not installed.
  if command -v fzf &>/dev/null; then
    local fzf_line='source <(fzf --zsh)'
    if grep -qF "$fzf_line" "$zshrc" 2>/dev/null; then
      ok ".zshrc: fzf shell integration"
    else
      if $CHECK_ONLY; then
        record_warning ".zshrc missing: fzf shell integration"
      else
        printf '\n%s\n' "$fzf_line" >> "$zshrc"
        record_applied ".zshrc: fzf shell integration added"
      fi
    fi
  fi
}

# ─────────────────────────────────────────────────────────────────────────────
# 8. macOS system preferences
# Only preferences that meaningfully affect development workflow.
# Each setting is checked before writing — no unnecessary writes.
#
# Format: "domain|key|flag|write_value|expected_read|description"
#   flag:         -bool, -int, -float, -string
#   write_value:  passed to `defaults write`
#   expected_read: what `defaults read` returns when the setting is applied
# ─────────────────────────────────────────────────────────────────────────────
step_macos_defaults() {
  section "macOS Defaults"

  local settings=(
    # Keyboard: fast repeat, no press-and-hold
    "NSGlobalDomain|KeyRepeat|-int|2|2|keyboard: fast key repeat"
    "NSGlobalDomain|InitialKeyRepeat|-int|15|15|keyboard: short repeat delay"
    "NSGlobalDomain|ApplePressAndHoldEnabled|-bool|false|0|keyboard: key repeat in all apps"
    # Dock
    "com.apple.dock|autohide|-bool|true|1|dock: auto-hide"
    "com.apple.dock|autohide-delay|-float|0|0|dock: no show delay"
    "com.apple.dock|show-recents|-bool|false|0|dock: hide recent apps"
    # Finder
    "com.apple.finder|ShowPathbar|-bool|true|1|finder: path bar"
    "com.apple.finder|ShowStatusBar|-bool|true|1|finder: status bar"
    "com.apple.finder|AppleShowAllFiles|-bool|true|1|finder: show hidden files"
    "com.apple.finder|FXDefaultSearchScope|-string|SCcf|SCcf|finder: search current folder"
    # Screenshots
    "com.apple.screencapture|disable-shadow|-bool|true|1|screenshots: no window shadow"
    "com.apple.screencapture|type|-string|png|png|screenshots: PNG format"
    # Input — critical for developers: prevents silent corruption when pasting code
    "NSGlobalDomain|NSAutomaticSpellingCorrectionEnabled|-bool|false|0|input: disable autocorrect"
    "NSGlobalDomain|NSAutomaticQuoteSubstitutionEnabled|-bool|false|0|input: disable smart quotes"
    "NSGlobalDomain|NSAutomaticDashSubstitutionEnabled|-bool|false|0|input: disable smart dashes"
    # Finder
    "NSGlobalDomain|AppleShowAllExtensions|-bool|true|1|finder: show all file extensions"
    # System — prevent .DS_Store from polluting external volumes and repos
    "com.apple.desktopservices|DSDontWriteNetworkStores|-bool|true|1|system: no .DS_Store on network volumes"
    "com.apple.desktopservices|DSDontWriteUSBStores|-bool|true|1|system: no .DS_Store on USB drives"
  )

  local dock_changed=false
  local finder_changed=false

  for setting in "${settings[@]}"; do
    IFS='|' read -r domain key flag write_val expected label <<< "$setting"

    local actual
    actual="$(defaults read "$domain" "$key" 2>/dev/null || echo "__missing__")"

    if [[ "$actual" == "$expected" ]]; then
      ok "$label"
      continue
    fi

    record_warning "$label — current: '${actual}', expected: '${expected}'"

    if $CHECK_ONLY; then continue; fi

    defaults write "$domain" "$key" "$flag" "$write_val"
    record_applied "defaults: $label"

    [[ "$domain" == "com.apple.dock"   ]] && dock_changed=true
    [[ "$domain" == "com.apple.finder" ]] && finder_changed=true
  done

  if ! $CHECK_ONLY; then
    $dock_changed   && { info "Restarting Dock...";   killall Dock   2>/dev/null || true; }
    $finder_changed && { info "Restarting Finder..."; killall Finder 2>/dev/null || true; }
  fi

  # Keep this step idempotent under `set -e`: no-op runs must still succeed.
  return 0
}

# ─────────────────────────────────────────────────────────────────────────────
# 9. External SSD storage (MacMini)
# Offloads user folders and dev tool data to an external NVMe SSD.
# Creates target directories, symlinks home folders, and configures
# per-tool storage paths. Skipped entirely when the volume is not mounted.
# ─────────────────────────────────────────────────────────────────────────────
step_external_ssd() {
  section "External SSD"

  # ── Resolve configured SSD path ────────────────────────────────────────────
  # Prefer env var set by ~/.dotfiles.local; fall back to interactive prompt.
  local volume="${DOTFILES_EXTERNAL_SSD:-}"

  if [[ -z "$volume" ]]; then
    if ! $CHECK_ONLY && [[ -t 0 && -t 1 ]]; then
      # Suggest available external volumes (everything under /Volumes except Macintosh HD)
      local available_vols=()
      # /Volumes/* names are macOS volume names (no newlines, controlled by user).
      # shellcheck disable=SC2012
      while IFS= read -r v; do
        [[ "$v" != "/" && "$v" != "/System/Volumes"* ]] && available_vols+=("$v")
      done < <(ls -d /Volumes/*/ 2>/dev/null | sed 's|/$||')

      info "No external SSD configured (~/.dotfiles.local is missing DOTFILES_EXTERNAL_SSD)."
      if [[ ${#available_vols[@]} -gt 0 ]]; then
        info "Available volumes: ${available_vols[*]}"
      fi
      printf "  Enter external SSD mount path (leave empty to skip): "
      local user_input
      read -r user_input
      user_input="${user_input%/}"  # strip trailing slash

      if [[ -n "$user_input" ]]; then
        volume="$user_input"
        DOTFILES_EXTERNAL_SSD="$volume"
        # Persist to local config
        # Always double-quote on write — paths under /Volumes can contain spaces
        # (e.g. "/Volumes/Macintosh HD"), and an unquoted assignment would split
        # the value at the first space and break sourcing of ~/.dotfiles.local.
        if [[ -f "$LOCAL_CONFIG" ]]; then
          if grep -q "^DOTFILES_EXTERNAL_SSD=" "$LOCAL_CONFIG" 2>/dev/null; then
            sed -i '' "s|^DOTFILES_EXTERNAL_SSD=.*|DOTFILES_EXTERNAL_SSD=\"$volume\"|" "$LOCAL_CONFIG"
          else
            printf 'DOTFILES_EXTERNAL_SSD="%s"\n' "$volume" >> "$LOCAL_CONFIG"
          fi
        else
          printf '# Machine-local dotfiles config — do not commit this file\nDOTFILES_EXTERNAL_SSD="%s"\n' "$volume" > "$LOCAL_CONFIG"
        fi
        record_applied "External SSD configured: $volume (saved to ~/.dotfiles.local)"
      else
        info "Skipping external SSD — no path configured"
        return
      fi
    else
      info "No external SSD configured — skipping (set DOTFILES_EXTERNAL_SSD in ~/.dotfiles.local to enable)"
      return
    fi
  fi

  if [[ ! -d "$volume" ]]; then
    info "Volume $volume not mounted — skipping"
    return
  fi

  ok "Volume mounted at $volume"

  # ── Target directories on the SSD ─────────────────────────────────────────
  local ssd_dirs=(
    "$volume/Home/Dev"
    "$volume/Home/Documents"
    "$volume/Home/Downloads"
    "$volume/Home/Desktop"
    "$volume/Home/Pictures"
    "$volume/Home/Movies"
    "$volume/Home/Music"
    "$volume/Homebrew/Cache"
    "$volume/playwright"
    "$volume/mise"
    "$volume/rustup"
    "$volume/cargo"
    "$volume/npm-cache"
    "$volume/pnpm-store"
    "$volume/DerivedData"
  )

  for dir in "${ssd_dirs[@]}"; do
    if [[ ! -d "$dir" ]]; then
      if $CHECK_ONLY; then
        record_warning "Directory missing: $dir"
        continue
      fi
      mkdir -p "$dir"
      record_applied "Created $dir"
    fi
  done

  # ── Acquire sudo if needed for home folder migration ────────────────────
  local need_sudo=false
  local sudo_cmd=(sudo -n)

  for name in Dev Documents Downloads Desktop Pictures Movies Music; do
    local link="$HOME/$name"
    if [[ -d "$link" && ! -L "$link" ]]; then
      need_sudo=true
      break
    fi
  done

  if ! $CHECK_ONLY && $need_sudo; then
    if ! sudo -n true 2>/dev/null; then
      if [[ -t 0 && -t 1 ]]; then
        info "Admin authentication required to migrate home folders to SSD"
        if ! sudo -v; then
          record_error "Failed to acquire sudo credentials; cannot migrate home folders"
          need_sudo=false
        else
          sudo_cmd=(sudo)
        fi
      else
        record_error "Sudo auth not cached; run 'sudo -v' once, then re-run bootstrap"
        need_sudo=false
      fi
    fi
  fi

  # ── Home folder symlinks ──────────────────────────────────────────────────
  local home_links=(
    "Dev:$volume/Home/Dev"
    "Documents:$volume/Home/Documents"
    "Downloads:$volume/Home/Downloads"
    "Desktop:$volume/Home/Desktop"
    "Pictures:$volume/Home/Pictures"
    "Movies:$volume/Home/Movies"
    "Music:$volume/Home/Music"
  )

  for entry in "${home_links[@]}"; do
    local name="${entry%%:*}"
    local target="${entry##*:}"
    local link="$HOME/$name"

    # Already correct.
    if [[ -L "$link" && "$(readlink "$link")" == "$target" ]]; then
      ok "~/$name → $target"
      continue
    fi

    # Local directory exists — needs migration.
    if [[ -d "$link" && ! -L "$link" ]]; then
      record_warning "~/$name is a local directory (not symlinked to SSD)"
      if $CHECK_ONLY; then continue; fi

      # Sync contents to SSD (idempotent — skips existing files).
      info "Syncing ~/$name → $target ..."
      rsync -ah "$link/" "$target/"

      # Remove the local directory (requires sudo for macOS-protected folders).
      if "${sudo_cmd[@]}" rm -rf "$link" 2>/dev/null; then
        ln -s "$target" "$link"
        record_applied "~/$name migrated and symlinked → $target"
      else
        record_error "~/$name: failed to remove local directory (grant Full Disk Access to Terminal)"
      fi
      continue
    fi

    # Symlink exists but wrong target.
    if [[ -L "$link" ]]; then
      record_warning "~/$name → $(readlink "$link") (wrong target)"
      if $CHECK_ONLY; then continue; fi
      ln -sf "$target" "$link"
      record_applied "~/$name re-linked to $target"
      continue
    fi

    # Does not exist — create symlink directly.
    if $CHECK_ONLY; then
      record_warning "~/$name not linked"
      continue
    fi
    ln -s "$target" "$link"
    record_applied "~/$name → $target"
  done

  # ── Dev tool symlinks ─────────────────────────────────────────────────────
  local tool_links=(
    ".npm:$volume/npm-cache"
  )

  for entry in "${tool_links[@]}"; do
    local name="${entry%%:*}"
    local target="${entry##*:}"
    local link="$HOME/$name"

    if [[ -L "$link" && "$(readlink "$link")" == "$target" ]]; then
      ok "~/$name → $target"
      continue
    fi

    if [[ -d "$link" && ! -L "$link" ]]; then
      record_warning "~/$name is a local directory (not symlinked to SSD)"
      if $CHECK_ONLY; then continue; fi
      info "Syncing ~/$name → $target ..."
      rsync -ah "$link/" "$target/"
      rm -rf "$link"
      ln -s "$target" "$link"
      record_applied "~/$name migrated and symlinked → $target"
      continue
    fi

    if $CHECK_ONLY; then
      [[ ! -e "$link" ]] && record_warning "~/$name not linked"
      continue
    fi

    [[ -L "$link" ]] && rm "$link"
    ln -s "$target" "$link"
    record_applied "~/$name → $target"
  done

  # ── pnpm store ────────────────────────────────────────────────────────────
  if command -v pnpm &>/dev/null; then
    local current_store
    current_store="$(pnpm config get store-dir 2>/dev/null || true)"
    local expected_store="$volume/pnpm-store"

    if [[ "$current_store" == "$expected_store" ]]; then
      ok "pnpm store → $expected_store"
    else
      record_warning "pnpm store: '$current_store' (expected '$expected_store')"
      if ! $CHECK_ONLY; then
        pnpm config set store-dir "$expected_store"
        record_applied "pnpm store → $expected_store"
      fi
    fi
  fi

  # ── Xcode DerivedData ────────────────────────────────────────────────────
  local xcode_dd
  xcode_dd="$(defaults read com.apple.dt.Xcode IDECustomDerivedDataLocation 2>/dev/null || true)"
  local expected_dd="$volume/DerivedData"

  if [[ "$xcode_dd" == "$expected_dd" ]]; then
    ok "Xcode DerivedData → $expected_dd"
  else
    record_warning "Xcode DerivedData: '${xcode_dd:-default}' (expected '$expected_dd')"
    if ! $CHECK_ONLY; then
      defaults write com.apple.dt.Xcode IDECustomDerivedDataLocation "$expected_dd"
      record_applied "Xcode DerivedData → $expected_dd"
    fi
  fi
}

# ─────────────────────────────────────────────────────────────────────────────
# 10. sudo authentication (Touch ID for sudo)
#
# Rollback:
#   - Remove /etc/pam.d/sudo_local to revert PAM behavior.
# ─────────────────────────────────────────────────────────────────────────────
pam_tid_module_present() {
  [[ -e "/usr/lib/pam/pam_tid.so" ]] && return 0
  compgen -G "/usr/lib/pam/pam_tid.so.*" > /dev/null
}

sudo_local_pam_tid_enabled() {
  local pam_file="/etc/pam.d/sudo_local"
  [[ -f "$pam_file" ]] || return 1
  grep -Eq '^[[:space:]]*auth[[:space:]]+sufficient[[:space:]]+pam_tid\.so([[:space:]]|$)' "$pam_file" 2>/dev/null
}

step_touchid_sudo() {
  section "sudo authentication"

  local pam_file="/etc/pam.d/sudo_local"
  local pam_template="/etc/pam.d/sudo_local.template"
  local pam_line="auth       sufficient     pam_tid.so"
  local -a sudo_cmd=(sudo -n)

  local pam_present="no"
  local sudo_local_exists="no"
  local sudo_local_enabled="no"

  pam_tid_module_present && pam_present="yes"
  [[ -f "$pam_file" ]] && sudo_local_exists="yes"
  sudo_local_pam_tid_enabled && sudo_local_enabled="yes"

  info "pam_tid module present? $pam_present"
  if [[ "$pam_present" == "no" ]]; then
    info "pam_tid status: pam_tid not present"
  fi
  info "sudo_local exists? $sudo_local_exists"
  if [[ "$pam_present" == "yes" && "$sudo_local_enabled" == "yes" ]]; then
    info "sudo_local pam_tid line enabled? yes (configured)"
  else
    info "sudo_local pam_tid line enabled? $sudo_local_enabled"
  fi

  if $CHECK_ONLY; then return; fi

  local needs_sudo=false
  if [[ "$pam_present" == "yes" && ( "$sudo_local_exists" == "no" || "$sudo_local_enabled" == "no" ) ]]; then
    needs_sudo=true
  fi

  if $needs_sudo && ! sudo -n true 2>/dev/null; then
    if [[ -t 0 && -t 1 ]]; then
      info "Admin authentication required to configure Touch ID for sudo"
      if ! sudo -v; then
        record_error "Failed to acquire sudo credentials; cannot configure sudo authentication"
        return
      fi
      sudo_cmd=(sudo)
    else
      record_error "Sudo auth not cached; run 'sudo -v' once, then re-run bootstrap"
      return
    fi
  fi

  if [[ "$pam_present" == "yes" ]]; then
    if [[ ! -f "$pam_file" ]]; then
      if [[ -f "$pam_template" ]]; then
        "${sudo_cmd[@]}" cp "$pam_template" "$pam_file"
        record_applied "$pam_file created from template"
      else
        record_error "Missing $pam_template; cannot safely create $pam_file"
      fi
    fi

    if [[ -f "$pam_file" ]]; then
      # Already configured: nothing to rewrite.
      if [[ "$sudo_local_enabled" == "yes" ]]; then
        ok "$pam_file already configured"
        return
      fi

      local pam_before pam_after
      pam_before="$(mktemp)"
      pam_after="$(mktemp)"

      # Read without sudo when possible; only escalate if needed.
      if cat "$pam_file" > "$pam_before" 2>/dev/null || "${sudo_cmd[@]}" cat "$pam_file" > "$pam_before"; then
        awk -v canonical="$pam_line" '
          BEGIN { found = 0 }
          /^[[:space:]]*#?[[:space:]]*auth[[:space:]]+.*pam_tid\.so([[:space:]].*)?$/ {
            if (!found) {
              print canonical
              found = 1
            }
            next
          }
          { print }
          END {
            if (!found) print canonical
          }
        ' "$pam_before" > "$pam_after"

        if ! cmp -s "$pam_before" "$pam_after"; then
          "${sudo_cmd[@]}" install -m 0644 "$pam_after" "$pam_file"
          record_applied "$pam_file updated (pam_tid configured)"
        else
          ok "$pam_file already configured"
        fi
      else
        record_error "Failed to read $pam_file with sudo"
      fi

      rm -f "$pam_before" "$pam_after"
    fi
  else
    info "pam_tid not present; skipping sudo_local changes"
  fi
}

# ─────────────────────────────────────────────────────────────────────────────
# 11. Drift check (weekly launchd job)
# Installs a launchd agent that runs bootstrap --check every Monday at 10:00
# and sends a macOS notification if drift is detected.
# ─────────────────────────────────────────────────────────────────────────────
step_drift_check() {
  section "Drift Check"

  local plist_src="$DOTFILES/scripts/com.dotfiles.drift-check.plist"
  local plist_dst="$HOME/Library/LaunchAgents/com.dotfiles.drift-check.plist"

  if [[ ! -f "$plist_src" ]]; then
    record_warning "Drift check plist not found in repo — skipping"
    return
  fi

  if [[ -f "$plist_dst" ]] && cmp -s "$plist_src" "$plist_dst"; then
    ok "Drift check agent installed (Mondays 10:00)"
    return
  fi

  record_warning "Drift check agent not installed or outdated"
  if $CHECK_ONLY; then return; fi

  mkdir -p "$HOME/Library/LaunchAgents"
  cp "$plist_src" "$plist_dst"

  # Unload old version if loaded, then load new one.
  launchctl bootout "gui/$(id -u)/com.dotfiles.drift-check" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$plist_dst"
  record_applied "Drift check agent installed"
}

# ─────────────────────────────────────────────────────────────────────────────
# Summary
# ─────────────────────────────────────────────────────────────────────────────
print_summary() {
  printf "\n${BOLD}── summary${RESET}\n"

  if [[ ${#APPLIED[@]} -gt 0 ]]; then
    printf "\n  ${GREEN}Applied (${#APPLIED[@]}):${RESET}\n"
    for item in "${APPLIED[@]}"; do printf "    ✓ %s\n" "$item"; done
  fi

  if [[ ${#WARNINGS[@]} -gt 0 ]]; then
    printf "\n  ${YELLOW}Warnings (${#WARNINGS[@]}):${RESET}\n"
    for item in "${WARNINGS[@]}"; do printf "    ! %s\n" "$item"; done
  fi

  if [[ ${#ERRORS[@]} -gt 0 ]]; then
    printf "\n  ${RED}Errors (${#ERRORS[@]}):${RESET}\n"
    for item in "${ERRORS[@]}"; do printf "    ✗ %s\n" "$item"; done
    printf "\n  ${RED}Some errors require manual action.${RESET}\n\n"
    exit 1
  fi

  printf "\n"
  if [[ ${#APPLIED[@]} -eq 0 && ${#WARNINGS[@]} -eq 0 ]]; then
    printf "  ${GREEN}Everything is clean. Nothing to do.${RESET}\n"
  elif $CHECK_ONLY; then
    printf "  Run ${BOLD}./bootstrap.sh${RESET} to apply fixes.\n"
  else
    printf "  ${GREEN}Done.${RESET} Open a new terminal to activate the environment.\n"
  fi
  printf "\n"
}

# ─────────────────────────────────────────────────────────────────────────────
# Main
# ─────────────────────────────────────────────────────────────────────────────
main() {
  printf "\n${BOLD}── bootstrap ────────────────────────────────────────────────${RESET}\n"
  printf "   Dotfiles: %s\n" "$DOTFILES"
  if $CHECK_ONLY; then
    printf "   Mode:     ${YELLOW}check only${RESET} — no changes will be made\n"
  else
    printf "   Mode:     ${GREEN}apply${RESET}\n"
  fi

  step_xcode
  step_homebrew
  step_brewbundle
  step_dotfiles
  step_git_identity
  step_ssh
  step_mise
  step_tui_deps
  step_shell
  step_macos_defaults
  step_external_ssd
  step_touchid_sudo
  step_drift_check

  print_summary
}

# Recovery runs before regular provisioning creates files the profile restores.
if [[ "${1:-}" == --profile ]]; then
  if [[ "$#" != 2 || ! "$2" =~ ^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$ ]]; then
    printf '%s\n' 'Usage: bootstrap.sh --profile OWNER/REPO' >&2
    exit 1
  fi
  step_xcode
  if ! command -v brew >/dev/null && [[ -x "$(brew_prefix)/bin/brew" ]]; then
    eval "$("$(brew_prefix)/bin/brew" shellenv)"
  fi
  step_homebrew
  missing=()
  for tool in gh age; do
    if ! command -v "$tool" >/dev/null; then missing+=("$tool"); fi
  done
  if [[ -n "${missing[0]:-}" ]]; then brew install "${missing[@]}"; fi
  exec /bin/bash "$DOTFILES/scripts/mac-profile.sh" sync "$2"
fi

main
