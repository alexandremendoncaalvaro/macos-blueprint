# macos-blueprint

Idempotent bootstrap for macOS development machines.
`./bootstrap.sh` inspects current state and applies only missing configuration.

## Purpose

Keep a Mac development environment reproducible from versioned config in this repository.

## Scope

- Install and validate Xcode Command Line Tools.
- Install Homebrew and reconcile packages from `Brewfile`.
- Link managed dotfiles into `$HOME`.
- Enforce Git identity split (`~/.gitconfig` + `~/.gitconfig.local`).
- Install and validate toolchains with `mise`.
- Install TUI dependencies (Node.js via mise, `@clack/prompts`).
- Configure shell integration (`mise`, `starship`, `fzf`).
- Apply macOS developer defaults.
- Verify external storage links and configure caches for an existing SSD.
- Configure `sudo` Touch ID (`pam_tid`) when available.
- Weekly drift detection with macOS notification.
- Configure SSH agent + GitHub host block so devcontainers can forward `SSH_AUTH_SOCK`.
- Generate per-project devcontainers (`mac dev`) from layered, tested templates.

## Quick start

**Fresh machine**
```bash
git clone https://github.com/alexandremendoncaalvaro/macos-blueprint ~/dotfiles
cd ~/dotfiles && ./bootstrap.sh
```

**Existing machine (diagnose only)**
```bash
./bootstrap.sh --check
```

**Apply fixes**
```bash
./bootstrap.sh
```

## Recovering a cloud profile

Store the Mac profile in a dedicated private GitHub repository with an initial commit. The backup command uploads an age-encrypted release asset. Keep the archive passphrase and the GitHub sign-in factors accessible outside the Mac.

```bash
mac profile backup OWNER/REPO
mac profile verify OWNER/REPO
```

The backup includes the local dotfiles checkout and the access files listed in [recover-access.sh](scripts/recover-access.sh). Verification downloads, decrypts and restores the profile into an isolated temporary home on the Mac's FileVault-protected Data volume. Verification uses the local restore helper and checks the archived volume settings before restoring files. The two SSD assignments must use literal double-quoted values. For a real recovery only use a trusted profile, since the restored checkout will run. Keychain items, passkeys and app data recover through their own services.

On a fresh Mac, enable FileVault and mount any data disk used by your bootstrap. Clone this public repository into `~/macos-blueprint-recovery` so the restored checkout can occupy `~/dotfiles`. Run the bootstrap before setting up local shell configuration:

```bash
~/macos-blueprint-recovery/bootstrap.sh --profile OWNER/REPO
```

The bootstrap installs the prerequisites and opens a GitHub browser login. Complete the sign-in and enter the age passphrase when prompted. If macOS prompts to install the Xcode Command Line Tools, finish the installer and run the same command again. The initial GitHub CLI configuration is temporary and kept separate from the credentials being restored. Recovery stops before copying if an existing destination differs from the profile.

After recovery, the restored checkout runs normal provisioning and exposes the `mac` alias. The same recovery entry point is available as `mac sync --profile OWNER/REPO`.


## The `mac` CLI

After bootstrap, the `mac` command (alias for `scripts/dotfiles.sh`) is available in every shell.

### Interactive TUI

Run `mac` with no arguments to open the interactive terminal interface:

```bash
mac
```

The TUI uses `@clack/prompts` (Node.js) and shows a quick status dashboard on launch, then a menu for all operations. Sub-menus group related actions (e.g. Packages > Add / Remove / List).

Built with the existing stack — Node 24 is already managed by mise, so the only extra dependencies are `@clack/prompts` and `picocolors` (4 npm packages total).

### Direct commands

All commands also work non-interactively for scripting and quick one-offs:

```bash
# Package management
mac remember [machine]                       # capture Homebrew choices for this Mac
mac apps                                     # show layers and machine name
mac add <name> [--cask|--formula|--vscode]   # install on this Mac
mac add <name> --global                      # install and share with linked Macs
mac remove <name>                            # uninstall and exclude on this Mac
mac list                                     # show tracked packages
mac update all                               # update kit, sync, upgrade packages and check
mac update kit                               # fast-forward the kit only
mac update                                   # upgrade packages and refresh inventory

# System
mac status                                   # quick health check
mac plan                                     # list drift without provisioning
mac check --strict --json                    # machine-readable diagnostics
mac storage verify                           # verify the configured SSD and links
mac check                                    # full diagnostic (no changes)
mac sync                                     # reconcile settings and missing dependencies
mac update codex                             # upgrade Codex with the configured mise installer
mac cleanup                                  # brew + mise + mole clean
mac disk                                     # analyze disk usage (mole)
mac uninstall [app]                          # remove app + leftover files (mole)

# Repo
mac lock                                     # regenerate Brewfile.lock.json
mac push                                     # push dotfiles to remote

# Devcontainers
mac dev create <name> --<stack> [--<flavor>...]   # new project from templates
mac dev init   --<stack> [--<flavor>...]          # add devcontainer to existing project
mac dev validate [path]                            # schema-ish + mounts + scripts checks
mac dev diff [path]                                # drift vs current template
mac dev upgrade [path]                             # regenerate from saved metadata
mac dev rebuild | clean [path]                     # devcontainer rebuild / remove
mac dev list | open | doctor | sync-ext            # discover / health
mac dev stacks | flavors <stack> | test            # help / regression suite
```

### Mole integration

[mole](https://github.com/nicholasgasior/mole) (`mo`) is a Go CLI for macOS maintenance. The `mac` CLI integrates it where it makes sense:

| `mac` command | What runs | Purpose |
|---------------|-----------|---------|
| `mac cleanup` | `brew cleanup` + `mise prune` + `mo clean` | Free space from caches, logs, temp files |
| `mac disk` | `mo analyze` | Interactive disk usage explorer |
| `mac uninstall` | `mo uninstall` | Remove apps with leftover files |

The TUI cleanup menu also offers `mo purge` (node_modules, target/, .build/) and `mo installer` (old .dmg/.pkg) as selectable options.

> Touch ID for sudo is handled by bootstrap step 10, not duplicated from mole.

## Devcontainers (`mac dev`)

`mac dev` scaffolds VSCode devcontainers from layered templates so a new project gets a working container without copy-pasting JSON. Templates live in `templates/devcontainers/` and merge in three tiers:

```
templates/devcontainers/
├── _base/                    # mounts, post-create runner, core extensions
├── stacks/<stack>.json       # image + features + extensions for a language
└── flavors/<stack>-<f>.json  # overlay (e.g. python-fastapi adds port 8000)
```

The merge uses `jq *` for objects and explicit dedup for the array fields (`mounts`, `forwardPorts`, `customizations.vscode.extensions`). Each layer can ship a sibling `.post.sh` that gets copied into `.devcontainer/post-create.d/` and run by `post-create.sh` in lexical order. `create` writes `.devcontainer/.mac-dev.json` so `upgrade`/`diff` can round-trip.

### Stacks and flavors

| Stack | Image | Flavors |
|-------|-------|---------|
| `python` | `mcr.microsoft.com/devcontainers/python:3-3.13-trixie` (uv pre-installed) | `vanilla`, `fastapi`, `notebooks`, `opencv`, `pytorch`, `tensorflow` |
| `node` | `javascript-node:1-22-bookworm` | `vite-ts`, `vite-js`, `astro`, `react` |
| `cpp` | `cpp:1-debian-12` (cmake + ninja + vcpkg pre-baked) | — (CMake 3.28 + C++20 + Catch2 scaffold from `cpp.post.sh`) |
| `go` | `go:1-1.23-bookworm` | — |
| `rust` | `rust:1-1-bookworm` | — |
| `csharp` | `dotnet:1-9.0-bookworm` | — |
| `java` | `java:1-21-bookworm` (Maven + Gradle) | — |

### Examples

```bash
# new FastAPI service
mac dev create api --python --fastapi
cd api && code .  # then: Cmd+Shift+P → Reopen in Container

# ML notebook + pytorch in current dir
cd existing-project && mac dev init --python --notebooks --pytorch

# health check before sharing the project
mac dev validate

# templates updated upstream → preview, then apply
mac dev diff
mac dev upgrade
```

### Host bind mounts (auto-wired by `_base`)

Each generated container mounts three host paths. Without these, the container fails to start:

| Source | Purpose |
|--------|---------|
| `~/.gitconfig.local` | git identity (read-only) |
| `~/.claude` | claude-code login persists across containers |
| `~/.ssh` | SSH keys (copied + chmod inside `00-base.sh`); requires loaded ssh-agent on host (configured by step 5b) |

`mac dev doctor` surfaces what's missing on the host before you build.

### Tests + CI

Bats covers the dev subsystem:

```bash
mac dev test              # runs tests/dev/ (68 tests, ~5s)
UPDATE_SNAPSHOTS=1 mac dev test tests/dev/snapshot.bats   # accept new shape
```

`.github/workflows/dev-tests.yml` runs the suite on macOS and `shellcheck` on Linux for every push touching `bootstrap.sh`, `scripts/*.sh`, `templates/devcontainers/**`, or `tests/dev/**`. `.shellcheckrc` documents the rationale for each disabled rule.

## Detailed Reference

This section documents what each bootstrap area configures and why it exists.

### 1) Xcode CLI Tools

- Ensures `xcode-select` points to a valid Command Line Tools installation.
- Required for core developer tooling, including Homebrew formulas that compile from source.

### 2) Homebrew

- Verifies Homebrew is installed.
- Verifies install prefix matches CPU architecture (Apple Silicon: `/opt/homebrew`, Intel: `/usr/local`).
- Prevents mixed-prefix installations on migrated machines.

### 3) Brew Bundle (`Brewfile`)

Packages default to `Brewfile` until you opt into [per-Mac choices](#per-mac-choices). The effective manifest is passed to `brew bundle` via standard input.

**CLI tools**

- `git`: source control.
- `mise`: runtime manager for language/tool versions.
- `uv`: Python package/env tooling.
- `starship`: cross-shell prompt.
- `swiftlint`: Swift static analysis.
- `fzf`: fuzzy finder for shell/search workflows.
- `ripgrep`: fast recursive code search (`rg`).
- `bat`: file viewer with syntax highlighting.
- `eza`: modern `ls` replacement with rich output.
- `ffmpeg`: video/audio processing.
- `mole`: macOS maintenance CLI (cleanup, disk analysis, app removal).

**Fonts**

- `font-meslo-lg-nerd-font`: patched glyph set used by `starship` and terminal icon themes.

**Applications (casks)**

- `orbstack`: local container and Linux VM runtime.
- `visual-studio-code`: editor/IDE.
- `google-chrome`: browser.
- `maccy`: clipboard history manager.
- `tailscale-app`: VPN / mesh networking.
- `chatgpt`, `antigravity`, `blip`, `logi-options+`, `rive`, `copilot-cli`, `claude-code`: machine-level apps/tools intentionally pinned in setup.

**VS Code extensions**

- `anthropic.claude-code`
- GitHub Copilot Chat (bundled with VS Code)
- `github.vscode-github-actions`
- `google.gemini-cli-vscode-ide-companion`
- `ms-azuretools.vscode-containers`
- `ms-vscode-remote.remote-containers`, `remote-ssh`, `remote-ssh-edit`, `remote-explorer`

### 4) Dotfiles linking

- Managed files are linked from repo to `$HOME`.
- If destination is a regular file, bootstrap moves it to `*.bak` first, then links the managed file.
- If symlink exists but points elsewhere, bootstrap re-links to repo target.
- Goal: deterministic dotfile state with safe migration.

### 5) Git Identity model

- `~/.gitconfig` stays repo-managed (shared defaults, aliases, include directives).
- Personal identity is stored in machine-local `~/.gitconfig.local` (not versioned).
- Bootstrap ensures `~/.gitconfig` includes `~/.gitconfig.local`.
- Bootstrap ensures `~/.gitconfig.local` exists.
- Bootstrap ensures `user.name` and `user.email` are present in `~/.gitconfig.local` (or placeholders are added if values cannot be resolved automatically).
- Bootstrap ensures `user.name` and `user.email` are removed from repo-managed `.gitconfig`.

### 5b) SSH (devcontainer agent forwarding)

VSCode Dev Containers forward `$SSH_AUTH_SOCK` from the host. If the host agent is empty (default after every reboot), git over SSH inside containers fails. This step:

- Detects the first available key (`id_ed25519` preferred, `id_rsa` fallback). Does **not** generate one — surfaces a hint if absent.
- Ensures `~/.ssh/config` has a `Host github.com` block with `AddKeysToAgent yes` / `UseKeychain yes` / `IdentityFile <key>` / `IdentitiesOnly yes`. After this, the agent populates lazily on first SSH after each reboot.
- Loads the key into the running agent now via `ssh-add --apple-use-keychain`, falling back to plain `ssh-add`.

All operations are idempotent and respect `--check`.

### 6) mise toolchains

- Checks `mise` availability.
- Checks the active mise shims directory is present in `PATH`.
- Runs `mise doctor` checks.
- Installs missing runtimes/tools declared in `.config/mise/config.toml`.

### 6b) TUI dependencies

- Checks `scripts/tui/node_modules` exists.
- Checks the production dependency tree with `npm ls` and restores missing dependencies with `npm ci --omit=dev`.
- Lightweight: only `@clack/prompts` + `picocolors` (4 packages total).

### 7) Shell configuration

- Verifies `.zshenv` (PATH dedup + mise shims) is correctly linked or equivalent.
- Ensures `.zshrc` has `eval "$(mise activate zsh)"`.
- Ensures `.zshrc` has `eval "$(starship init zsh)"`.
- Ensures `.zshrc` has `source <(fzf --zsh)` when `fzf` is installed.

### 8) macOS defaults (developer-oriented decisions)

The script enforces the following defaults:

| Area | Setting | Value | Why |
|------|---------|-------|-----|
| Keyboard | `KeyRepeat` | `2` | faster key repetition |
| Keyboard | `InitialKeyRepeat` | `15` | shorter delay before repeat starts |
| Keyboard | `ApplePressAndHoldEnabled` | `false` | enables repeat behavior instead of accent popup |
| Dock | `autohide` | `true` | maximize screen space |
| Dock | `autohide-delay` | `0` | remove dock show latency |
| Dock | `show-recents` | `false` | reduce visual noise |
| Finder | `ShowPathbar` | `true` | faster path awareness |
| Finder | `ShowStatusBar` | `true` | file/folder context visibility |
| Finder | `AppleShowAllFiles` | `true` | expose hidden files for dev workflows |
| Finder | `FXDefaultSearchScope` | `SCcf` | search current folder by default |
| Finder | `AppleShowAllExtensions` | `true` | avoid extension ambiguity |
| Screenshots | `disable-shadow` | `true` | cleaner captures |
| Screenshots | `type` | `png` | predictable lossless image format |
| Input | `NSAutomaticSpellingCorrectionEnabled` | `false` | avoid code/text mutation |
| Input | `NSAutomaticQuoteSubstitutionEnabled` | `false` | avoid smart quote corruption |
| Input | `NSAutomaticDashSubstitutionEnabled` | `false` | avoid smart dash substitution |
| System | `DSDontWriteNetworkStores` | `true` | avoid `.DS_Store` on network mounts |
| System | `DSDontWriteUSBStores` | `true` | avoid `.DS_Store` on USB volumes |

### 9) External SSD storage

To keep local files safe during reinstall, bootstrap never migrates, merges, removes or replaces personal folders. Arrange links separately after verifying both copies and your backup. Leave the SSD settings unset for an internal-only setup.

For an existing disk, inspect `diskutil info /Volumes/MacMini` and confirm its identity before setting both entries in the machine-local `~/.dotfiles.local`. Replace the example values with the actual mount point and volume UUID.

```sh
DOTFILES_EXTERNAL_SSD="/Volumes/MacMini"
DOTFILES_EXTERNAL_SSD_UUID="<verified volume UUID>"
```

Run `mac storage verify`. It checks the exact mount point and UUID, then requires Dev, Documents, Downloads, Desktop, Pictures, Movies and Music to link to corresponding folders under `$DOTFILES_EXTERNAL_SSD/Home`. It checks `~/.npm` against the disk's `npm-cache`. This checks paths, not file content. A mismatch leaves both trees untouched. Provisioning refuses an unverified volume. Missing home links produce warnings and skip pnpm and Xcode settings.

Zsh checks the configured mount and UUID before adding SSD tools. If validation is unavailable, Zsh uses a separate offline mise directory. Open a fresh login shell after reconnecting the disk. Run verification after reconnecting or restoring a profile.

### 10) sudo authentication

Bootstrap configures this behavior:

- `pam_tid` integration in `/etc/pam.d/sudo_local` (when module exists) for biometric approval.
- If admin credentials are not cached, bootstrap requests `sudo -v` interactively in a TTY.
- In non-interactive runs, pre-cache credentials with `sudo -v` before running bootstrap.

Status is always reported in `--check` mode for PAM module presence and `sudo_local` state.

### 11) Drift check

A per-user launchd agent runs `bootstrap.sh --check --json` every Monday at 10:00 and sends a macOS notification if drift is detected.

## Structure

```
dotfiles/
├── bootstrap.sh                 # check+apply provisioner (12 steps)
├── Brewfile                     # packages, casks, VS Code extensions
├── Brewfile.lock.json           # historical inventory snapshot
├── .zshenv                      # PATH dedup + mise shims + SSD env vars
├── .gitconfig                   # shared git defaults + includes ~/.gitconfig.local
├── .gitignore_global            # global ignore: .DS_Store, secrets, build artifacts
├── .shellcheckrc                # rationale-driven shellcheck disables
├── .config/
│   ├── mise/
│   │   └── config.toml          # runtimes: node, python, go, rust, ruby, dotnet, java
│   └── starship.toml            # prompt theme
├── scripts/
│   ├── dotfiles.sh              # mac CLI entry point (alias: mac)
│   ├── dev.sh                   # `mac dev` subsystem (devcontainer scaffolding)
│   ├── brew-lock.py             # generates Brewfile.lock.json
│   ├── drift-check.sh           # weekly drift detection + notification
│   ├── com.dotfiles.drift-check.plist  # launchd agent definition
│   └── tui/                     # interactive terminal UI
│       ├── package.json         # @clack/prompts + picocolors
│       └── src/
│           ├── app.js           # main menu loop
│           ├── config.js        # paths (DOTFILES, BREWFILE)
│           ├── exec.js          # shell helpers (run, runAsync, runLive)
│           ├── status.js        # quick status dashboard
│           ├── packages.js      # add / remove / list sub-menu
│           ├── dev.js           # mac dev menu (create/init/validate/...)
│           ├── cleanup.js       # cleanup with mole integration
│           └── update.js        # upgrade through the CLI
├── templates/
│   └── devcontainers/           # layered devcontainer templates
│       ├── _base/               # name placeholder, mounts, post-create runner
│       ├── stacks/              # python|node|go|rust|cpp|csharp|java
│       └── flavors/             # python-fastapi, node-vite-ts, ...
├── tests/
│   └── dev/                     # bats test suite (68 tests + JSON snapshots)
└── .github/
    └── workflows/
        └── dev-tests.yml        # CI: shellcheck (ubuntu) + bats (macos)
```

> **Note:** personal Git identity is stored in `~/.gitconfig.local` (non-versioned, machine-local).
> `bootstrap.sh` ensures `~/.gitconfig` includes it and keeps `user.name`/`user.email` out of repo-managed config.
> ```bash
> git config --file ~/.gitconfig.local user.name "Your Name"
> git config --file ~/.gitconfig.local user.email "you@example.com"
> ```

Repo-managed config files are symlinked from this repo into `$HOME`. Machine-local files (for example `~/.gitconfig.local`) stay outside the repo.

## Toolchain

Managed by [mise](https://mise.jdx.dev/). Declared in `.config/mise/config.toml`:

| Tool | Version |
|------|---------|
| Node | 24 |
| Python | 3.13 |
| Go | latest |
| Rust | latest |
| Ruby | latest |
| .NET | latest |
| Java | temurin-21 |
| Maven | 3.9 |
| pnpm | latest |
| GitHub CLI | Homebrew (gh) |
| Gemini CLI | latest (npm) |
| Codex CLI | latest (npm) |

Java is managed via the `java` plugin with Temurin (`java = "temurin-21"`).
To customize versions, edit `.config/mise/config.toml` and run `mise install` (or `./bootstrap.sh`).

Python environments and dependencies are handled by [uv](https://docs.astral.sh/uv/).

## Customization

### Per-Mac choices

On an existing Mac, update only the kit before capturing the apps you want to keep. Uninstall unwanted Homebrew casks with `mac remove NAME` or `brew uninstall --cask NAME`. Moving an app to Trash may leave its Homebrew record intact.

```bash
mac update kit
mac remember macbook-m5
mac apps
```

Use a different short label for each Mac. The named command requires GitHub CLI access to your own private `mac-recovery` repository. It saves package names and exclusions to `apps/<machine>.json`. Sharing writes `apps/global.json`. These lists are readable to private repository collaborators. They are separate from encrypted recovery releases. Nothing is uploaded by a first `mac remember` without a name. Once linked, future captures and package changes also update that Mac's private file.

- **Common** — Git, GitHub CLI, age, mise, fzf and Starship plus the private shared list.
- **Personal** — Homebrew casks, explicitly requested formulae and managed VS Code extensions when the editor is selected. Local exclusions take precedence over both lists. The shared mise configuration still controls runtimes.
- **Before opting in** — the full original Brewfile remains the default. Local add and remove decisions already take precedence. They never edit the public checkout.

```bash
mac add blender                 # only here
mac apps share blender          # share an existing personal choice
mac add firefox --cask --global # install here and share
mac remove firefox              # exclude here even if shared
mac add firefox                 # undo this Mac's exclusion
mac apps unshare blender        # keep here, stop requiring it elsewhere
mac manifest                    # inspect the resolved Brewfile
mac sync                        # refresh shared choices and install missing items
```

Sharing takes effect on each linked Mac during its next sync or `mac update all`. Unsharing never uninstalls apps elsewhere. If you change Homebrew directly, run `mac remember` before syncing. Use `mac add` to reverse explicit exclusions. Apps outside Homebrew are not captured. Use `mac add ID --vscode` or `mac remove ID` for individual managed editor extensions.

Local policy lives in `~/.config/macos-blueprint/packages.json`, included in the next encrypted profile backup. Checks use cached choices and never contact GitHub for app lists. A linked sync stops if it cannot verify the private repository. Run `mac apps push` after a failed upload. A remote revision conflict requires review. On an unconfigured replacement Mac use `mac apps restore macbook-m5` followed by `mac sync` to reuse a saved profile. The generic `mac push` still pushes the public kit only.

**Add a package (recommended: use `mac` CLI):**
```bash
mac add ripgrep              # auto-detects type
mac add visual-studio-code   # auto-detects as cask
mac add github.copilot --vscode  # explicit type
```

**Change the public default for unconfigured machines (maintainers only):**
```bash
# 1. install it
brew install <package>

# 2. add to Brewfile
echo 'brew "<package>"' >> Brewfile

# 3. commit
git add Brewfile && git commit -m "feat(brew): add <package>"
```

**Add a runtime:**
```bash
# 1. edit .config/mise/config.toml
# 2. mise install
# 3. commit
```

**Add a dotfile:**
```bash
# 1. add the file to the repo
# 2. add the path to the managed=() array in bootstrap.sh
# 3. commit
```

## Maintenance

### Existing Macs

For the first upgrade from a release without `mac update all`, run this in Terminal on each Mac with the original clone in `~/dotfiles`.

```bash
cd ~/dotfiles && git status --short --branch &&
  test "$(git branch --show-current)" = main &&
  test -z "$(git status --porcelain)" &&
  git pull --ff-only --no-autostash origin main &&
  ./scripts/dotfiles.sh update all
```

After this, open a new Terminal and use **`mac update all`**. It fetches the kit from the official origin, applies the bootstrap, upgrades Homebrew packages and mise tools, then runs `mac check --strict`. Use `mac update kit` for code only. The menu Update action still upgrades packages only.

If Git shows changed files or local commits, stop and review `git status` and `git log --oneline HEAD...origin/main`. Older releases could commit inventories automatically. Keep those changes until reviewed. If a later stage fails, earlier changes stay in place. Resolve the reported issue and repeat the command.

Keep each Mac's own `~/.dotfiles.local`. An internal-only Mac needs no SSD settings. For an existing external setup, verify its mount and volume UUID with `diskutil info` and the storage instructions before updating. Profile recovery is separate.

SwiftLint is skipped by Bundle until full Xcode is active. Run `mac sync` after selecting Xcode. Large installs and upgrades check for 25 GiB free on the startup disk and 5 GiB on a configured SSD. These are operating margins. To tune the startup margin, set `DOTFILES_MIN_FREE_GIB` to a positive integer in `~/.dotfiles.local`.

### Checks and packages

`mac plan` runs the same read-only checks as `mac check`. It lists detected discrepancies, including items that require manual attention. It does not simulate every command. Tools can refresh local caches. With `--json`, read the `warnings` and `errors` arrays. A completed check exits 0 unless there are errors (1), or `--strict` finds warnings only (2). If the configured volume cannot be verified, checks stop early with code 2 even without strict mode. Treat missing or malformed output as failure.

`mac sync` uses Brew Bundle with `--no-upgrade`. Use `mac update` for upgrades. Each Mac writes its inventory to `~/.local/share/dotfiles/Brewfile.lock.json`. The old snapshot in the repository does not pin versions. Review and commit manifest changes explicitly. The kit never commits them automatically. Cleanup is a separate operation. It no longer deletes DerivedData directly.

`mac update codex` uses mise without changing the installer. If verification fails, resolve the reported cause before retrying. The command does not reverify a previously installed version.

```bash
# interactive — opens TUI with status dashboard
mac

# check state anytime
mac check

# upgrade packages and refresh the local inventory
mac update

# free disk space (brew + mise + mole)
mac cleanup

# analyze disk usage
mac disk

# update runtimes only
mise upgrade

# update uv itself
uv self update
```
