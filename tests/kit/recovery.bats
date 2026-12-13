#!/usr/bin/env bats
setup() {
  root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  export HOME="$BATS_TEST_TMPDIR/user" disk="$BATS_TEST_TMPDIR/disk"
  mkdir -p "$HOME" "$disk" "$HOME/bin" "$HOME/kit" "$HOME/saved/dotfiles/scripts"
  export PATH="$HOME/bin:$PATH"
  cp "$root"/scripts/{storage,recover-access,mac-profile}.sh "$HOME/kit/"
  sed -i '' 's|/usr/sbin/diskutil|"$HOME/bin/diskutil"|g; s|/usr/bin/plutil|"$HOME/bin/plutil"|g' "$HOME/kit/"{storage,mac-profile}.sh
  touch "$HOME/saved/.complete"
  printf 'exit 81\n' > "$HOME/saved/dotfiles/scripts/recover-access.sh"
  printf 'DOTFILES_EXTERNAL_SSD="%s"\nDOTFILES_EXTERNAL_SSD_UUID="EXPECTED"\n' "$disk" > "$HOME/saved/.dotfiles.local"
  printf '#!/bin/bash\necho disk\n' > "$HOME/bin/diskutil"
  printf '#!/bin/bash\ncat >/dev/null; case "$2" in FileVault) echo true;; MountPoint) echo "$disk";; VolumeUUID) echo "${ACTUAL:-EXPECTED}";; esac\n' > "$HOME/bin/plutil"
  printf '#!/bin/bash\nif [[ $1 == repo ]]; then echo PRIVATE; fi\n' > "$HOME/bin/gh"
  printf '#!/bin/bash\ntar -czf - -C "$HOME/saved" .\n' > "$HOME/bin/age"
  chmod +x "$HOME"/bin/*
}
@test "verification restores only into scratch without running archived helper code" {
  run /bin/bash "$HOME/kit/mac-profile.sh" verify test/profile
  [ "$status" -eq 0 ]
  [[ "$output" == *"isolated home"* ]]
  [ ! -e "$HOME/dotfiles" ]
}
@test "profile sync refuses to publish any entries to a mismatched volume" {
  export ACTUAL=WRONG GH_CONFIG_DIR="$HOME/gh"
  run /bin/bash "$HOME/kit/mac-profile.sh" sync test/profile
  [ "$status" -ne 0 ]
  [[ "$output" == *UUID* ]]
  [ ! -e "$HOME/dotfiles" ]
  [ ! -e "$HOME/.dotfiles.local" ]
}
