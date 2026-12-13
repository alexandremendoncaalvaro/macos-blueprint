#!/bin/bash
# Called by the CLI in the checkout root. Never reset, stash or publish.
set -euo pipefail

stop() { echo "$*" >&2; exit 1; }

update_kit() {
  local branch changes target
  [[ $# == 1 && ( "$1" == kit || "$1" == all ) ]] || stop "Expected kit or all"
  [[ -d .git || -f .git ]] || stop "Run inside the kit root"
  branch=$(git symbolic-ref --short HEAD)
  [[ "$branch" == main ]] || stop "Switch to main first."
  changes=$(git status --porcelain --untracked-files=all)
  [[ -z "$changes" ]] || stop "Local changes preserved. Review git status before updating."
  case "$(git config --get remote.origin.url)" in
    https://github.com/alexandremendoncaalvaro/macos-blueprint|https://github.com/alexandremendoncaalvaro/macos-blueprint.git|git@github.com:alexandremendoncaalvaro/macos-blueprint.git) ;;
    *) stop "Check git remote -v. Expected the official macos-blueprint origin." ;;
  esac
  git fetch --no-tags origin refs/heads/main
  target=$(git rev-parse --verify 'FETCH_HEAD^{commit}')
  git merge-base --is-ancestor HEAD "$target" || stop "Local commits preserved. Review git log HEAD...FETCH_HEAD."
  git merge --ff-only --no-autostash "$target"
  if [[ "$1" == all ]]; then
    ./scripts/dotfiles.sh sync
    ./scripts/dotfiles.sh update
    exec ./scripts/dotfiles.sh check --strict
  fi
}

update_kit "$@"
