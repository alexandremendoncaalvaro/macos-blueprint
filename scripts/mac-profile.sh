#!/bin/bash
set -euo pipefail
umask 077

script_dir="$(cd "$(/usr/bin/dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/recover-access.sh
source "$script_dir/recover-access.sh"

[[ "$#" == 2 ]] || die "Usage: mac profile {backup|verify} OWNER/REPO or mac sync --profile OWNER/REPO"
action="$1"
repo="$2"
[[ "$action" == backup || "$action" == verify || "$action" == sync ]] ||
  die "Unknown profile action: $action"
[[ "$repo" =~ ^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$ ]] || die "Use the GitHub repository slug OWNER/REPO."
if ! command -v gh >/dev/null || ! command -v age >/dev/null; then
  die "Install gh and age first (brew install gh age)."
fi

data_volume=/System/Volumes/Data
metadata="$(/usr/sbin/diskutil info -plist "$data_volume")"
[[ "$(/usr/bin/plutil -extract FileVault raw -o - - <<< "$metadata")" == true &&
   "$(/usr/bin/stat -f %d "$HOME")" == "$(/usr/bin/stat -f %d "$data_volume")" ]] ||
  die "Enable FileVault and use a home on the encrypted Data volume before recovering credentials."

stage="$(mktemp -d "$HOME/.mac-profile.XXXXXXXX")"
trap '/bin/rm -rf -- "$stage"' EXIT

if [[ "$action" == sync && -z "${GH_CONFIG_DIR:-}" && -z "${GH_TOKEN:-}" && -z "${GITHUB_TOKEN:-}" ]]; then
  export GH_CONFIG_DIR="$stage/gh"
  mkdir "$GH_CONFIG_DIR"
  gh auth login --hostname github.com --web --insecure-storage
else
  GH_PROMPT_DISABLED=1 gh auth status --hostname github.com >/dev/null 2>&1 ||
    die "Sign in to GitHub CLI before accessing the profile."
fi
visibility="$(gh repo view "$repo" --json visibility --jq .visibility)"
[[ "$visibility" == PRIVATE ]] || die "The profile repository must be private."

snapshot="$stage/snapshot"
archive="$stage/mac-profile.tar.gz.age"
mkdir "$snapshot"

if [[ "$action" == backup ]]; then
  write_access_snapshot "$snapshot"
  /usr/bin/tar -C "$snapshot" -czf - . | age --passphrase -o "$archive"
  tag="mac-profile-$(date -u +%Y%m%dT%H%M%SZ)-${stage##*.}"
  gh release create "$tag" "$archive" --repo "$repo" --latest \
    --title "$tag" --notes "Encrypted macOS profile."
  exit
fi

gh release download --repo "$repo" --pattern mac-profile.tar.gz.age --dir "$stage"
age --decrypt "$archive" | /usr/bin/tar -xzf - -C "$snapshot"

# Only use the local restore implementation. Do not source archived code
# while checking a profile or before validating its disk binding.
# shellcheck source=scripts/storage.sh
source "$script_dir/storage.sh"
if [[ -L "$snapshot/.dotfiles.local" ]]; then die "Unexpected profile config link"; fi
if [[ -f "$snapshot/.dotfiles.local" ]]; then
  binding=$(/usr/bin/python3 - "$snapshot/.dotfiles.local" <<'PYTHON'
import re, sys
values = {}
for raw in open(sys.argv[1]):
    line = raw.strip()
    if line.startswith("#") or "DOTFILES_EXTERNAL_SSD" not in line:
        continue
    match = re.fullmatch(r'(DOTFILES_EXTERNAL_SSD(?:_UUID)?)="([^"$\\`]+)"', line)
    if match:
        key, value = match.groups()
        if key in values:
            sys.exit("Duplicate storage setting")
        values[key] = value
    elif re.search(r'DOTFILES_EXTERNAL_SSD(?:_UUID)?\s*=', line):
        sys.exit("Use literal double-quoted SSD settings")
if values:
    print(values["DOTFILES_EXTERNAL_SSD"])
    print(values["DOTFILES_EXTERNAL_SSD_UUID"])
PYTHON
  )
  if [[ -n "$binding" ]]; then
    DOTFILES_EXTERNAL_SSD="${binding%$'\n'*}"
    DOTFILES_EXTERNAL_SSD_UUID="${binding##*$'\n'}"
    verify_volume || exit 1
  fi
fi

if [[ "$action" == verify ]]; then
  mkdir "$stage/test-home"
  HOME="$stage/test-home" restore_access_snapshot "$snapshot"
  printf '%s\n' "Encrypted profile downloaded, decrypted and restored in an isolated home."
else
  restore_access_snapshot "$snapshot"
  if [[ "${GH_CONFIG_DIR:-}" == "$stage/gh" ]]; then unset GH_CONFIG_DIR; fi
  /bin/bash "$HOME/dotfiles/bootstrap.sh"
fi
