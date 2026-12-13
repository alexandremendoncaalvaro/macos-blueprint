# GROUND-0002: Preserve host-specific state during rollout

**Status:** recorded
**Decision:** Use fast-forward only, check active Xcode, isolate inventory and report resource limits.
**Decision ref:** doc/tasks/0002-update-existing-macs.md
**Confidence:** Strong
**Stakes:** medium × reversible

## Decision and confidence

Refuse divergent or edited worktrees. Preserve local storage bindings. Keep updates separate from profile recovery.

## Evidence

### E1 — Fast-forward protects history

**Tier:** Primary
**Strength:** Medium
**Provenance:** A1, C1

Require clean main and an ancestor check as well. Fast-forward alone accepts a branch ahead of the remote without updating it.

### E2 — CLT-only Macs need a SwiftLint exception

**Tier:** Primary
**Strength:** Medium
**Provenance:** B1, B2, C1, D1

The formula requires Xcode. Bundle splits the per-type skip variable on whitespace. Append only the SwiftLint entry when the full developer directory is inactive. The previous clean guest completed two such runs.

### E3 — Machine inventories must stay local

**Tier:** Primary
**Strength:** Medium
**Provenance:** C2, D2

The generator records installed versions per machine. Writing them under the checkout changes the next Git preflight.

## Source register

- **A1:** https://git-scm.com/docs/git-merge fast-forward rules (accessed 2026-12-12 via web)
- **B1:** https://github.com/Homebrew/homebrew-core/blob/HEAD/Formula/s/swiftlint.rb Xcode dependency (accessed 2026-12-12 via web)
- **B2:** Homebrew Library/Homebrew/bundle/skipper.rb lines 61–68 (accessed 2026-12-12 via local read)
- **C1:** bootstrap.sh:149 and README.md maintenance (accessed 2026-12-12 via local read)
- **C2:** scripts/brew-lock.py:26 writes to the checkout (accessed 2026-12-12 via local read)
- **D1:** git log -1 -S swiftlint -- Brewfile found e5a3239 (accessed 2026-12-12 via git)
- **D2:** git log -5 --oneline shows inventory update 9ff2b2c (accessed 2026-12-12 via git)

## Limitations and reversal

No fixed free-space limit guarantees success. The previous VM ran out of space with about 17 GiB initially free. Apply an explicit local policy before large operations and document how to tune it.

## Audit path

Validate with the installed ad-ground validate-record.mjs and rerun the rollout tests in isolated homes.
