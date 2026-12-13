# GROUND-0001: Safe repeat provisioning

**Status:** recorded
**Decision:** Keep data migration outside provisioning and verify command outcomes.
**Decision ref:** doc/tasks/0001-safe-bootstrap.md
**Confidence:** Strong
**Stakes:** high × reversible

## Decision and confidence

Preserving both trees avoids ambiguity in file reconciliation. Prefer the installed manager's own validation and return status. Keep the Homebrew inventory informational and use the existing npm lock for the menu.

## Evidence

### E1 — Transfer success cannot prove both copies match

**Tier:** Primary
**Strength:** Medium
**Provenance:** A1, C1, D1

The quick check skips equal times and sizes. The current delete follows a transfer without content validation. Keep the originals.

### E2 — Changing the installer changes provenance guarantees

**Tier:** Primary
**Strength:** Medium
**Provenance:** A2, C2

The embedded installer verifies provenance. Remove the forced npm override. Shims follow the selected data directory.

### E3 — Separate synchronization from upgrading

**Tier:** Primary
**Strength:** Medium
**Provenance:** A3, A4, B1, C3

Brew supports no-upgrade. npm ci validates the lock against the ideal tree before replacing dependencies. Use it only on install or repair.

## Source register

- **A1:** https://man.openbsd.org/openrsync.1 (accessed 2026-12-12 via web)
- **A2:** https://mise.jdx.dev/dev-tools/backends/npm.html and https://mise.jdx.dev/directories.html (accessed 2026-12-12 via web)
- **A3:** https://docs.brew.sh/Brew-Bundle-and-Brewfile (accessed 2026-12-12 via web)
- **A4:** https://docs.npmjs.com/cli/v11/commands/npm-ci/ (accessed 2026-12-12 via web)
- **B1:** https://raw.githubusercontent.com/npm/cli/latest/lib/commands/ci.js validateLockfile before cleanup (accessed 2026-12-12 via web)
- **C1:** bootstrap.sh:1050 sync then delete (accessed 2026-12-12 via local read)
- **C2:** scripts/dotfiles.sh:285 forces external npm and .zshenv:4 fixes shims before loading settings (accessed 2026-12-12 via local read)
- **C3:** bootstrap.sh:157 and 725 install packages (accessed 2026-12-12 via local read)
- **D1:** git log -1 -S 'rsync -ah' -- bootstrap.sh found 0a6e662 adding migration (accessed 2026-12-12 via git)

## Limitations and reversal

No proof of a clean-machine restore. Reconsider automatic migration only after a verified backup and conflict-preserving recovery rehearsal.

## Audit path

Run the installed ad-ground validate-record.mjs on this file and reopen the sources.
