#!/usr/bin/env bats
setup() {
  root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  export HOME="$BATS_TEST_TMPDIR/user space" disk="$BATS_TEST_TMPDIR/SSD test"
  mkdir -p "$HOME" "$disk" "$HOME/bin"
  export PATH="$HOME/bin:$PATH"
  unset HOMEBREW_BUNDLE_BREW_SKIP
  export DOTFILES_MIN_FREE_GIB=1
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
  cp "$HOME/.local/share/dotfiles/Brewfile.lock.json" "$HOME/first"
  sleep 1
  run "$mac" lock
  [ "$status" -eq 0 ]
  cmp "$HOME/first" "$HOME/.local/share/dotfiles/Brewfile.lock.json"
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
@test "successful removal survives a new checkout without editing shared packages" {
  prepare_check
  printf 'brew "git-annex"\n' >> "$HOME/dotfiles/Brewfile"
  run "$mac" remove git
  [ "$status" -eq 0 ]
  grep -Fx 'brew uninstall git' "$TRACE"
  grep -F 'brew "git"' "$HOME/dotfiles/Brewfile"
  run "$mac" manifest
  [ "$status" -eq 0 ]
  grep -Fx 'brew "git-annex"' <<< "$output"
  ! grep -F 'brew "git"' <<< "$output"
  run "$mac" add git
  [ "$status" -eq 0 ]
  run "$mac" manifest
  grep -F 'brew "git"' <<< "$output"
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
@test "CLT-only checks skip swiftlint and keep existing Bundle exclusions" {
  prepare_check
  export HOMEBREW_BUNDLE_BREW_SKIP=existing
  stub brew 'case "$1" in --prefix) echo /opt/homebrew;; bundle) echo "skip=$HOMEBREW_BUNDLE_BREW_SKIP" >> "$TRACE";; esac'
  run "$mac" check
  grep -Fx 'skip=existing swiftlint' "$TRACE"
}
@test "full active Xcode keeps swiftlint enabled" {
  prepare_check
  mkdir -p "$HOME/Xcode.app/Contents/Developer/usr/bin"
  touch "$HOME/Xcode.app/Contents/Developer/usr/bin/xcodebuild"
  chmod +x "$HOME/Xcode.app/Contents/Developer/usr/bin/xcodebuild"
  stub xcode-select 'echo "$HOME/Xcode.app/Contents/Developer"'
  stub brew 'case "$1" in --prefix) echo /opt/homebrew;; bundle) echo "skip=$HOMEBREW_BUNDLE_BREW_SKIP" >> "$TRACE";; esac'
  run "$mac" check
  grep -Fx 'skip=' "$TRACE"
}
@test "insufficient free space stops before mutating operations" {
  prepare_check
  stub df 'printf "Filesystem blocks used available\\ndisk 100 99 1\\n"'
  run "$mac" update
  [ "$status" -ne 0 ]
  ! grep -E 'brew (update|upgrade)|mise upgrade' "$TRACE"
}
@test "inventory never changes the shared checkout" {
  prepare_check
  printf '{}' > "$HOME/dotfiles/Brewfile.lock.json"
  run "$mac" lock
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/dotfiles/Brewfile.lock.json")" = '{}' ]
  [ -f "$HOME/.local/share/dotfiles/Brewfile.lock.json" ]
}

prepare_rollout() {
  unset GIT_DIR GIT_WORK_TREE
  export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$HOME/git-test"
  export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.org
  export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.org
  cd "$HOME/dotfiles"
  cp "$root/scripts/update-kit.sh" scripts/
  git init -q -b main
  git add scripts
  git commit -qm base
  git clone -q . "$HOME/upstream"
  git remote add origin https://github.com/alexandremendoncaalvaro/macos-blueprint.git
  git config url."$HOME/upstream".insteadOf https://github.com/alexandremendoncaalvaro/macos-blueprint.git
  printf '#!/bin/bash\necho "$*" >> "$TRACE"\n' > "$HOME/upstream/scripts/dotfiles.sh"
  git -C "$HOME/upstream" commit -qam new
}
@test "update all reloads the new CLI and kit updates repeat on internal storage" {
  prepare_rollout
  : > "$HOME/.dotfiles.local"
  run "$mac" update all
  [ "$status" -eq 0 ]
  [ "$(cat "$TRACE")" = $'sync\nupdate\ncheck --strict' ]
  run /bin/bash scripts/update-kit.sh kit
  [ "$status" -eq 0 ]
  [ "$(git rev-parse HEAD)" = "$(git -C "$HOME/upstream" rev-parse HEAD)" ]
}
@test "kit preserves untracked files and divergent history" {
  prepare_rollout
  echo local > local.txt
  run "$mac" update kit
  [ "$status" -ne 0 ]
  git add local.txt
  git commit -qm local
  before=$(git rev-parse HEAD)
  run "$mac" update kit
  [ "$status" -ne 0 ]
  [ "$(git rev-parse HEAD)" = "$before" ]
  [ "$(cat local.txt)" = local ]
}

@test "remember keeps installed casks and core tools without adopting other Macs' apps" {
  prepare_check
  stub brew 'case "$*" in "list --cask -1") printf "webtorrent\nprivate-app\n";; "list --formula --installed-on-request -1") echo ffmpeg;; bundle*) cat > "$HOME/selected";; esac'
  run "$mac" remember
  [ "$status" -eq 0 ]
  echo 'cask "future-app"' >> "$HOME/dotfiles/Brewfile"
  run "$mac" check
  grep -Fx 'brew "gh"' "$HOME/selected"
  grep -Fx 'brew "ffmpeg"' "$HOME/selected"
  grep -Fx 'cask "private-app"' "$HOME/selected"
  grep -Fx 'cask "webtorrent"' "$HOME/selected"
  if grep -E 'future-app|blender|^vscode ' "$HOME/selected"; then return 1; fi
  stub brew 'exit 13'
  run "$mac" remember
  [ "$status" -ne 0 ]
  run "$mac" manifest
  grep -Fx 'cask "private-app"' <<< "$output"
}

private_repo() {
  mkdir -p "$HOME/remote"
  cat > "$HOME/bin/gh" <<'PY'
#!/usr/bin/python3
import os, sys, json, pathlib, hashlib
home = pathlib.Path.home()
path = sys.argv[2]
with (home / "trace").open("a") as log:
    print(*sys.argv[1:], file=log)
if path == "user":
    print("owner")
elif path == "repos/owner/mac-recovery":
    print(os.getenv("VISIBILITY", "private"))
elif path.startswith("repos/owner/mac-recovery/contents/apps/"):
    file = home / "remote" / path.split("/")[-1]
    if "PUT" in sys.argv:
        data = json.load(sys.stdin)
        old = json.loads(file.read_text()) if file.exists() else {}
        assert old.get("sha") == data.get("sha")
        obj = dict(content=data["content"], sha=hashlib.sha1(data["content"].encode()).hexdigest())
        file.write_text(json.dumps(obj))
        print(json.dumps(dict(content=obj)))
    elif file.exists():
        print(file.read_text())
    else:
        print('{"status":"404"}')
        sys.exit(1)
else:
    sys.exit(44)
PY
  chmod +x "$HOME/bin/gh"
}
@test "public repositories cannot receive machine apps" {
  prepare_check
  private_repo
  export VISIBILITY=public
  run "$mac" remember m5
  [ "$status" -ne 0 ]
  grep -F "must be private" <<< "$output"
  ! grep 'PUT' "$TRACE"
}
@test "private defaults travel, machine apps stay separate and a name cannot be claimed twice" {
  prepare_check
  private_repo
  "$mac" remember m5
  "$mac" add private-app --cask
  "$mac" add common-app --cask --global
  mv "$HOME/.config/macos-blueprint" "$HOME/first"
  run "$mac" remember m5
  [ "$status" -ne 0 ]
  "$mac" remember
  "$mac" remember m1
  run "$mac" manifest
  grep -Fx 'cask "common-app"' <<< "$output"
  if grep -F 'private-app' <<< "$output"; then return 1; fi
  "$mac" remove common-app
  "$mac" apps refresh
  run "$mac" manifest
  if grep -F 'common-app' <<< "$output"; then return 1; fi
  mv "$HOME/.config/macos-blueprint" "$HOME/second"
  "$mac" apps restore m5
  run "$mac" manifest
  grep -Fx 'cask "private-app"' <<< "$output"
  grep -Fx 'cask "common-app"' <<< "$output"
  cmp "$HOME/dotfiles/Brewfile" "$root/Brewfile"
}
@test "promote an existing cask without reinstalling, unshare without uninstalling" {
  prepare_check
  private_repo
  stub brew 'if [[ "$*" == "list --cask -1" ]]; then echo blender; fi'
  "$mac" remember studio
  "$mac" apps share blender
  run "$mac" apps
  grep -Fx 'shared: cask blender' <<< "$output"
  "$mac" apps unshare blender
  run "$mac" manifest
  grep -Fx 'cask "blender"' <<< "$output"
  ! grep -E 'brew (install|uninstall)' "$TRACE"
}
@test "a changed private file cannot be overwritten by a stale Mac" {
  prepare_check
  private_repo
  "$mac" remember mini
  sed -i '' 's/"sha": "[a-f0-9]*"/"sha": "changed"/' "$HOME/remote/mini.json"
  run "$mac" add example --cask
  [ "$status" -ne 0 ]
  grep -F 'Remote changes' <<< "$output"
  grep changed "$HOME/remote/mini.json"
  run "$mac" manifest
  grep -Fx 'cask "example"' <<< "$output"
}

@test "malformed choices cannot be evaluated as Brewfile code or fall back to all apps" {
  prepare_check
  mkdir -p "$HOME/.config/macos-blueprint"
  echo '{"personal":true,"include":["cask bad\""],"exclude":[],"shared":[]}' > "$HOME/.config/macos-blueprint/packages.json"
  run "$mac" check --json
  [ "$status" -ne 0 ]
  ! grep 'brew bundle' "$TRACE"
}
