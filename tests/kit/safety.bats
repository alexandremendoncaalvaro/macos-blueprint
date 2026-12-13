#!/usr/bin/env bats
setup() {
  root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  export HOME="$BATS_TEST_TMPDIR/user space" disk="$BATS_TEST_TMPDIR/SSD test"
  mkdir -p "$HOME" "$disk" "$HOME/bin"
  export PATH="$HOME/bin:$PATH"
  export TRACE="$HOME/trace"
  touch "$TRACE"
  mkdir -p "$HOME/dotfiles/scripts"
  cp "$root"/scripts/{dotfiles,storage}.sh "$HOME/dotfiles/scripts/"
  mac="$HOME/dotfiles/scripts/dotfiles.sh"
  printf 'DOTFILES_EXTERNAL_SSD="%s"\nDOTFILES_EXTERNAL_SSD_UUID=EXPECTED\n' "$disk" > "$HOME/.dotfiles.local"
  mock_storage
  stub diskutil 'printf "%s" "$disk"'
  stub plutil 'cat >/dev/null; case "$2" in MountPoint) echo "$disk";; VolumeUUID) echo "${ACTUAL:-EXPECTED}";; esac'
}
mock_storage() {
  # Override only the disposable copy. Production ignores PATH for disk checks.
  sed -i '' 's|/usr/sbin/diskutil|"$HOME/bin/diskutil"|g; s|/usr/bin/plutil|"$HOME/bin/plutil"|g' "$HOME/dotfiles/scripts/storage.sh"
}
stub() {
  printf '#!/bin/bash\necho "%s $*" >> "$TRACE"\n%s\n' "$1" "$2" > "$HOME/bin/$1"
  chmod +x "$HOME/bin/$1"
}
@test "storage verification reports both local folders and wrong links without touching either copy" {
  mkdir -p "$HOME/Documents" "$disk/Home/Documents" "$HOME/wrong"
  ln -s "$HOME/wrong" "$HOME/Music"
  echo local > "$HOME/Documents/file"
  echo remote > "$disk/Home/Documents/file"
  run "$mac" storage verify
  [ "$status" -ne 0 ]
  [[ "$output" == *"Preserved ~/Documents"* && "$output" == *Music* ]]
  [ "$(cat "$HOME/Documents/file")" = local ]
  [ "$(cat "$disk/Home/Documents/file")" = remote ]
  [ "$(readlink "$HOME/Music")" = "$HOME/wrong" ]
}
@test "wrong disk cannot pass verification" {
  export ACTUAL=OTHER
  run "$mac" storage verify
  [ "$status" -ne 0 ]
  [[ "$output" == *UUID* ]]
}
@test "new noninteractive zsh uses the configured mise directory" {
  cp "$root/.zshenv" "$HOME/"
  run env -i HOME="$HOME" TRACE="$TRACE" disk="$disk" PATH=/usr/bin:/bin /bin/zsh -c 'print "${path[2]}"'
  [ "$output" = "$disk/mise/shims" ]
}

prepare_check() {
  mkdir -p "$HOME/dotfiles/scripts/tui/node_modules" "$HOME/.config/mise" "$HOME/Library/LaunchAgents"
  cp "$root/bootstrap.sh" "$root/Brewfile" "$HOME/dotfiles/"
  cp "$root"/scripts/{*.sh,*.plist,*.py} "$HOME/dotfiles/scripts/"
  mock_storage
  cp "$root"/scripts/tui/package*.json "$HOME/dotfiles/scripts/tui/"
  for file in .zshenv .gitconfig .gitignore_global .config/mise/config.toml .config/starship.toml; do
    mkdir -p "$HOME/dotfiles/$(dirname "$file")"
    cp "$root/$file" "$HOME/dotfiles/$file"
    ln -s "$HOME/dotfiles/$file" "$HOME/$file"
  done
  mac="$HOME/dotfiles/scripts/dotfiles.sh"
  stub brew 'case "$1" in --prefix) if [[ $(uname -m) == arm64 ]]; then echo /opt/homebrew; else echo /usr/local; fi;; esac'
  stub mise 'case "$1" in doctor|ls) exit "${FAIL_MISE:-0}";; esac'
  stub npm 'exit 1'
  stub launchctl 'exit 1'
  stub defaults 'exit 1'
  stub xcode-select 'echo tools'
}
@test "check reports failed queries as errors and never installs during plan" {
  prepare_check
  export FAIL_MISE=37
  run "$mac" plan --json
  [ "$status" -eq 1 ]
  printf '%s' "$output" | jq -e '.errors | any(contains("mise ls"))'
  ! grep -E 'install|npm ci|bootstrap gui|defaults write' "$TRACE"
}
@test "strict check distinguishes drift including incomplete TUI, unregistered agent with verified disk" {
  prepare_check
  run "$mac" check --strict --json
  [ "$status" -eq 2 ]
  printf '%s' "$output" | jq -e '.warnings | any(contains("TUI")) and any(contains("Drift check"))'
}
@test "unknown flags never turn diagnostics into apply" {
  run "$mac" check --typo
  [ "$status" -ne 0 ]
}

@test "Codex uses native mise verification and stops before version output on failure" {
  stub mise 'if [[ -n "${MISE_NPM_SHELL_OUT:-}" || -n "${MISE_NPM_PACKAGE_MANAGER:-}" ]]; then exit 90; fi; exit 37'
  run "$mac" update codex
  [ "$status" -eq 37 ]
  grep -Fx 'mise upgrade --no-prune npm:@openai/codex' "$TRACE"
  ! grep 'mise exec' "$TRACE"
}
@test "failed prune stops cleanup" {
  stub brew 'exit 0'
  stub mise 'exit 53'
  stub mo 'exit 22'
  run "$mac" cleanup
  [ "$status" -eq 53 ]
  ! grep '^mo ' "$TRACE"
}
@test "update leaves git and caches alone and identical inventories keep their bytes" {
  prepare_check
  stub git 'exit 67'
  run "$mac" update
  [ "$status" -eq 0 ]
  ! grep -E '^git |brew cleanup' "$TRACE"
  cp "$HOME/dotfiles/Brewfile.lock.json" "$HOME/first"
  sleep 1
  run "$mac" lock
  [ "$status" -eq 0 ]
  cmp "$HOME/first" "$HOME/dotfiles/Brewfile.lock.json"
}
@test "plan requests Brew packages without upgrades" {
  prepare_check
  run "$mac" check
  grep 'brew bundle check .*--no-upgrade' "$TRACE"
}
@test "an unregistered launch agent is diagnosed even with a matching plist" {
  prepare_check
  sed -e "s|@DOTFILES@|$HOME/dotfiles|g" -e "s|@HOME@|$HOME|g" "$root/scripts/com.dotfiles.drift-check.plist" > "$HOME/Library/LaunchAgents/com.dotfiles.drift-check.plist"
  run "$mac" check --json
  grep 'launchctl print gui/' "$TRACE"
  printf '%s' "$output" | jq -e '.warnings | any(contains("unloaded"))'
}

@test "weekly check logs errors even when the diagnostic exits without a summary" {
  prepare_check
  printf '#!/bin/bash\nexit 9\n' > "$HOME/dotfiles/bootstrap.sh"
  stub osascript 'exit 0'
  run "$HOME/dotfiles/scripts/drift-check.sh"
  [ "$status" -ne 0 ]
  grep 'Errors: 1' "$HOME/.local/share/dotfiles/drift-check.log"
}
@test "missing identity is visible in the structured report" {
  prepare_check
  run "$mac" check --json
  printf '%s' "$output" | jq -e '.warnings | any(contains("Git identity"))'
}
@test "provisioning stops before Homebrew on a UUID mismatch" {
  prepare_check
  export ACTUAL=WRONG
  run "$mac" sync
  [ "$status" -eq 1 ]
  [[ "$output" == *UUID* ]]
  ! grep '^brew ' "$TRACE"
}
@test "menu installation consumes the committed npm lock" {
  prepare_check
  stub node 'exit 0'
  run "$mac"
  grep -Fx 'npm ci --omit=dev' "$TRACE"
}
@test "an offline disk with a conditional local export still produces JSON" {
  prepare_check
  printf '[ -d "$DOTFILES_EXTERNAL_SSD" ] && export FEATURE=true\n' >> "$HOME/.dotfiles.local"
  mv "$disk" "$disk.offline"
  run "$mac" check --json
  printf '%s' "$output" | jq -e '.warnings | any(contains("SSD"))'
}
@test "failed brew removal keeps the package in the manifest" {
  prepare_check
  stub brew 'exit 17'
  run "$mac" remove git
  [ "$status" -ne 0 ]
  grep -F 'brew "git"' "$HOME/dotfiles/Brewfile"
}
@test "successful removal edits only the exact tracked name" {
  prepare_check
  printf 'brew "git-annex"\n' >> "$HOME/dotfiles/Brewfile"
  run "$mac" remove git
  [ "$status" -eq 0 ]
  grep -Fx 'brew uninstall git' "$TRACE"
  grep -Fx 'brew "git-annex"' "$HOME/dotfiles/Brewfile"
  ! grep -F 'brew "git"' "$HOME/dotfiles/Brewfile"
}

@test "profile recovery rejects a mismatched configured volume before prerequisites" {
  prepare_check
  export ACTUAL=WRONG
  stub gh 'exit 11'
  stub age 'exit 11'
  stub xcode-select 'exit 12'
  run "$mac" sync --profile test/recovery
  [[ "$output" == *UUID* ]]
  ! grep -E '^(xcode-select|gh|brew) ' "$TRACE"
}
@test "wrong disk cannot supply shims or validation commands to zsh" {
  cp "$root/.zshenv" "$HOME/"
  mkdir -p "$HOME/dotfiles/scripts"
  cp "$root/scripts/storage.sh" "$HOME/dotfiles/scripts/"
  run env -i HOME="$HOME" TRACE="$TRACE" disk="$disk" PATH="$HOME/bin:/usr/bin:/bin" /bin/zsh -c 'print "$PATH"'
  if grep -Fq "/SSD test/mise/shims" <<< "$output"; then return 1; fi
  ! grep -E '^(diskutil|plutil) ' "$TRACE"
}
@test "a mismatched mount prevents tool probes in check mode" {
  prepare_check
  export ACTUAL=WRONG
  run "$mac" check --json
  [ "$status" -ne 0 ]
  ! grep -E '^(brew|mise|npm) ' "$TRACE"
}

@test "a stale PATH cannot select bash or probe disk usage before volume validation" {
  prepare_check
  export ACTUAL=WRONG
  stub bash 'exit 41'
  stub df 'exit 42'
  run "$mac" status
  [ "$status" -eq 1 ]
  grep -F 'UUID' <<< "$output"
  run "$HOME/dotfiles/bootstrap.sh" --check
  [ "$status" -eq 2 ]
  ! grep -E '^(bash|df) ' "$TRACE"
}
