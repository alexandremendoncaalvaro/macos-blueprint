#!/bin/bash
# ─────────────────────────────────────────────────────────────────────────────
# mac — single entry point for managing macOS system state
#
# Usage:
#   mac add <name>             Install for this Mac
#   mac remove <name>          Remove on this Mac
#   mac list                   Show effective packages
#   mac status                 Quick health check
#   mac check                  Full bootstrap --check
#   mac sync                   Full bootstrap apply
#   mac lock                   Regenerate Brewfile.lock.json
#   mac update                 Update all packages and refresh inventory
#   mac cleanup                Remove old caches and unused packages
#   mac push                   Push dotfiles to remote
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

DOTFILES="$(cd "$(/usr/bin/dirname "${BASH_SOURCE[0]}")/.." && pwd)"
packages() { /usr/bin/python3 "$DOTFILES/scripts/packages.py" "$@"; }
LOCKSCRIPT="$DOTFILES/scripts/brew-lock.py"

# Machine-local config (per-machine settings, not versioned)
DOTFILES_EXTERNAL_SSD=""
DOTFILES_EXTERNAL_SSD_UUID=""
# shellcheck source=scripts/storage.sh
source "$DOTFILES/scripts/storage.sh"
if [[ -f "$HOME/.dotfiles.local" ]]; then
  /bin/bash -n "$HOME/.dotfiles.local"
  # A final optional export guarded by [ -d ... ] can return 1 offline.
  # shellcheck disable=SC1091
  source "$HOME/.dotfiles.local" || {
    [[ $? == 1 && -n "$DOTFILES_EXTERNAL_SSD" && ! -d "$DOTFILES_EXTERNAL_SSD" ]] || exit 1
  }
fi

RED='\033[1;31m'; GREEN='\033[1;32m'
BLUE='\033[1;34m'; BOLD='\033[1m'; RESET='\033[0m'

usage() {
  cat <<EOF
${BOLD}mac${RESET} — manage macOS system state

${BOLD}Interactive:${RESET}
  mac                                          Open interactive TUI

${BOLD}Package management:${RESET}
  mac add <name> [--cask|--formula|--vscode]   Install and track
  mac remove <name>                            Uninstall and untrack
  mac list                                     Show tracked packages
  mac remember [machine]                       Capture apps locally or link to private mac-recovery
  mac apps                                     Show base, shared and personal choices
  mac apps restore <machine>                   Restore private choices before sync
  mac apps share <app>                         Share an existing personal package
  mac apps unshare <app>                       Stop sharing without uninstalling
  mac apps push                                Retry a private profile upload
  mac add <name> --global                      Share with linked Macs
  mac manifest                                 Print the effective Brewfile
  mac update                                   Upgrade all + refresh inventory
  mac update kit                               Fast-forward the kit only
  mac update all                               Update kit, sync, upgrade and check
  mac update codex                             Upgrade only Codex CLI via mise

${BOLD}System:${RESET}
  mac status                                   Quick health check
  mac storage verify                           Verify mounted volume and links
  mac check [--strict] [--json]                Full diagnostic
  mac plan [--json]                            Read-only drift report
  mac sync                                     Reconcile settings and missing packages
  mac sync --profile OWNER/REPO                 Restore the cloud profile, then apply
  mac profile backup OWNER/REPO                 Encrypt and upload the current profile
  mac profile verify OWNER/REPO                 Test restoration in an isolated home
  mac cleanup                                  Remove caches and unused packages
  mac disk                                     Analyze disk usage (mole)
  mac uninstall [app]                          Remove app + leftover files (mole)

${BOLD}Repo:${RESET}
  mac lock                                     Regenerate Brewfile.lock.json
  mac push                                     Push dotfiles to remote

${BOLD}Devcontainers:${RESET}
  mac dev create <name> --<stack> [--<flavor>...]   New project
  mac dev init --<stack> [--<flavor>...]            Add to existing project
  mac dev validate [path]                           Static + host-state checks
  mac dev diff [path]                               Drift vs current template
  mac dev upgrade [path]                            Regenerate from metadata
  mac dev rebuild | clean [path]                    Rebuild / remove .devcontainer
  mac dev list | open | doctor | sync-ext           Discover / health
  mac dev stacks | flavors <stack> | test           Help / regression suite
  Stacks: python | node | go | rust | cpp | csharp | java
EOF
  exit 1
}

update_lock() {
  /usr/bin/python3 "$LOCKSCRIPT"
}

# ── Detect package type from Brewfile or brew info ──────────────────────────
detect_type() {
  local name="$1"

  local declared selection
  selection=$(packages manifest)
  selection+=$'\n'$(cat "$DOTFILES/Brewfile")
  declared=$(awk -v pkg="\"$name\"" '$2 == pkg { print $1; exit }' <<< "$selection")
  case "$declared" in
    brew) echo formula; return ;;
    cask|vscode) echo "$declared"; return ;;
  esac
  if brew info --cask "$name" &>/dev/null 2>&1; then
    echo "cask"; return
  fi
  if brew info --formula "$name" &>/dev/null 2>&1; then
    echo "formula"; return
  fi
  if [[ "$name" == *.* ]]; then
    echo "vscode"; return
  fi

  echo "unknown"
}

# ── Add ─────────────────────────────────────────────────────────────────────
validate_package() {
  [[ "$1" =~ ^[[:alnum:]][[:alnum:].@_+/-]*$ ]] || { printf 'Invalid package name\n' >&2; return 1; }
}

cmd_add() {
  local name="" type="" scope=add

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --global) scope=global; shift ;;
      --cask)    type="cask"; shift ;;
      --formula) type="formula"; shift ;;
      --vscode)  type="vscode"; shift ;;
      *)         [[ -z "$name" ]] || usage; name="$1"; shift ;;
    esac
  done

  [[ -z "$name" ]] && { echo "Usage: mac add <name> [--cask|--formula|--vscode]"; exit 1; }

  validate_package "$name"
  packages validate "$scope"
  [[ -z "$type" ]] && type=$(detect_type "$name")

  if [[ "$type" == "unknown" ]]; then
    printf "${RED}Could not detect type for '%s'. Use --cask, --formula, or --vscode.${RESET}\n" "$name"
    exit 1
  fi

  local keyword
  case "$type" in
    formula) keyword="brew" ;;
    cask)    keyword="cask" ;;
    vscode)  keyword="vscode" ;;
  esac

  case "$type" in
    formula) brew install "$name" ;;
    cask)    brew install --cask "$name" ;;
    vscode)  code --install-extension "$name" ;;
  esac

  packages "$scope" "$keyword" "$name"
  update_lock
}

# ── Remove ──────────────────────────────────────────────────────────────────
cmd_remove() {
  local name="${1:-}"
  [[ -z "$name" ]] && { echo "Usage: mac remove <name>"; exit 1; }

  validate_package "$name"
  local type keyword
  [[ $# == 1 ]] || { echo "Use mac apps unshare <name> to stop sharing." >&2; return 1; }
  packages validate remove
  type=$(detect_type "$name")
  case "$type" in
    formula) keyword=brew; brew uninstall "$name" ;;
    cask) keyword=cask; brew uninstall --cask "$name" ;;
    vscode) keyword=vscode; code --uninstall-extension "$name" ;;
    *) printf 'Unknown package %s\n' "$name" >&2; return 1 ;;
  esac
  packages remove "$keyword" "$name"
  update_lock
}

# ── List ────────────────────────────────────────────────────────────────────
cmd_list() {
  local selection
  selection=$(packages manifest)
  printf "${BOLD}Formulae:${RESET}\n"
  awk '/^brew /' <<< "$selection" | sed 's/brew "//;s/".*/  /' | while read -r pkg; do
    local v
    v=$(brew list --formula --versions "$pkg" 2>/dev/null | awk '{print $2}') || true
    printf "  %-30s %s\n" "$pkg" "${v:-${RED}not installed${RESET}}"
  done

  printf "\n${BOLD}Casks:${RESET}\n"
  awk '/^cask /' <<< "$selection" | sed 's/cask "//;s/".*//' | while read -r pkg; do
    local v
    v=$(brew list --cask --versions "$pkg" 2>/dev/null | awk '{print $2}') || true
    printf "  %-30s %s\n" "$pkg" "${v:-${RED}not installed${RESET}}"
  done

  printf "\n${BOLD}VS Code Extensions:${RESET}\n"
  awk '/^vscode /' <<< "$selection" | sed 's/vscode "//;s/".*//' | while read -r ext; do
    if code --list-extensions 2>/dev/null | grep -qi "^${ext}$"; then
      printf "  %-45s ${GREEN}installed${RESET}\n" "$ext"
    else
      printf "  %-45s ${RED}not installed${RESET}\n" "$ext"
    fi
  done
}

# ── Status ──────────────────────────────────────────────────────────────────
cmd_status() {
  printf "${BOLD}mac status${RESET}\n\n"

  # Disk
  local internal external
  internal=$(df -h / | awk 'NR==2{print $4}')
  if [[ -n "$DOTFILES_EXTERNAL_SSD" ]]; then
    external=$(df -h "$DOTFILES_EXTERNAL_SSD" 2>/dev/null | awk 'NR==2{print $4}') || external="not mounted"
    printf "  ${BLUE}Disk:${RESET}     Internal %s free | External SSD %s free\n" "$internal" "$external"
  else
    printf "  ${BLUE}Disk:${RESET}     Internal %s free | External SSD: not configured\n" "$internal"
  fi

  # Brew
  local outdated
  outdated=$(brew outdated --quiet | wc -l | tr -d ' ')
  printf "  ${BLUE}Brew:${RESET}     %s packages outdated\n" "$outdated"

  # mise
  local mise_missing
  mise_missing=$(mise ls --missing | wc -l | tr -d ' ')
  printf "  ${BLUE}mise:${RESET}     %s tools missing\n" "$mise_missing"

  # Dotfiles repo
  cd "$DOTFILES"
  local dirty
  dirty=$(git status --porcelain 2>/dev/null | wc -l | tr -d ' ')
  local ahead
  ahead=$(git rev-list --count @{u}..HEAD 2>/dev/null || echo "?")
  printf "  ${BLUE}Repo:${RESET}     %s uncommitted | %s unpushed\n" "$dirty" "$ahead"

  # Drift
  local log="$HOME/.local/share/dotfiles/drift-check.log"
  if [[ -f "$log" ]]; then
    local last
    last=$(awk '/^Warnings:/{last=$0} END{print last}' "$log")
    printf "  ${BLUE}Drift:${RESET}    %s\n" "$last"
  fi

  echo ""
}

# ── Update ──────────────────────────────────────────────────────────────────
cmd_update() {
  cd "$DOTFILES"
  if [[ $# -eq 1 && ( "$1" == kit || "$1" == all ) ]]; then
    exec /bin/bash "$DOTFILES/scripts/update-kit.sh" "$1"
  fi
  if [[ $# -eq 1 && "$1" == codex ]]; then
    mise upgrade --no-prune npm:@openai/codex
    mise exec -- codex --version
    return
  fi
  [[ $# -eq 0 ]] || usage
  printf "${BOLD}Updating packages...${RESET}\n\n"

  require_install_space
  brew update
  brew upgrade

  mise upgrade --yes --no-prune

  update_lock

  printf "\n${GREEN}Done.${RESET}\n"
}

# ── Cleanup ─────────────────────────────────────────────────────────────────
cmd_cleanup() {
  if [[ $# -eq 0 ]]; then
    set -- brew mise
    if command -v mo &>/dev/null; then set -- "$@" mo-clean; fi
  fi
  local task
  for task in "$@"; do
    case "$task" in
      brew) brew cleanup --prune=all ;;
      mise) mise prune -y ;;
      mo-clean) mo clean ;;
      mo-purge) mo purge ;;
      mo-installer) mo installer ;;
      *) usage ;;
    esac
  done
}

# ── Push ────────────────────────────────────────────────────────────────────
cmd_push() {
  cd "$DOTFILES"
  git push 2>&1
}

# ── TUI ─────────────────────────────────────────────────────────────────────
launch_tui() {
  local tui_dir="$DOTFILES/scripts/tui"

  if ! command -v node &>/dev/null; then
    printf "${RED}node not found. Run 'mac sync' first to install Node via mise.${RESET}\n"
    exit 1
  fi

  if ! (cd "$tui_dir" && npm ls --omit=dev --all >/dev/null 2>&1); then
    printf "${BLUE}Installing TUI dependencies...${RESET}\n"
    (cd "$tui_dir" && npm ci --omit=dev)
  fi

  exec node "$tui_dir/src/app.js"
}

# ── Main ────────────────────────────────────────────────────────────────────
case "${1:-menu}" in
  apps|remember|update|cleanup|add|remove|lock|menu|profile|dev|list|disk|uninstall|status|push)
    if [[ -n "$DOTFILES_EXTERNAL_SSD" ]]; then verify_volume || exit 1; fi ;;
esac
[[ $# -eq 0 ]] && launch_tui

case "$1" in
  add)        shift; cmd_add "$@" ;;
  remove)     shift; cmd_remove "$@" ;;
  manifest|remember|apps) packages "$@" ;;
  list)       cmd_list ;;
  status)     cmd_status ;;
  storage)    [[ $# == 2 && "$2" == verify ]] || usage
              verify_storage
              printf 'Verified SSD mount, UUID and home links.\n' ;;
  check|plan) shift; exec "$DOTFILES/bootstrap.sh" --check "$@" ;;
  sync)       shift; exec "$DOTFILES/bootstrap.sh" "$@" ;;
  profile)    shift; exec /bin/bash "$DOTFILES/scripts/mac-profile.sh" "$@" ;;
  lock)       update_lock ;;
  update)     shift; cmd_update "$@" ;;
  cleanup)    shift; cmd_cleanup "$@" ;;
  push)       cmd_push ;;
  disk)       command -v mo &>/dev/null && exec mo analyze || printf "${RED}mole (mo) not installed${RESET}\n" ;;
  uninstall)  shift; command -v mo &>/dev/null && exec mo uninstall "$@" || printf "${RED}mole (mo) not installed${RESET}\n" ;;
  dev)        shift; exec "$DOTFILES/scripts/dev.sh" "$@" ;;
  *)          usage ;;
esac
