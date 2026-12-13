# Task 0002 — Update existing Macs safely

**Status:** done
**Scope ref:** README.md#maintenance
**Evidence ref:** doc/research/0002-ground-distribution.md
**Execution:** AFK
**Owner:** Codex

## Context

Installed copies have different package inventories, disks, Git histories and Xcode installations. They must receive the same code without sharing local state.

## Target State

Existing main checkouts can advance to upstream, reconcile dependencies and validate the result. No profile transfer or destructive Git recovery is implicit.

## Uncertainty Register

- Xcode selection | A | The previous VM run and SwiftLint formula establish the missing dependency.
- Capacity | A | Free space is only a guardrail. Use conservative documented operating thresholds for setup and upgrades.
- Diverged clones | B | Protect local work. Stop and explain rather than force the branch.

## Acceptance Criteria

- [x] A. Xcode controls SwiftLint. Low disk blocks heavy operations. Local inventories leave versioned files alone.
- [x] B. Clean checkouts advance, dirty and divergent copies stop, the new code runs after the update.
- [x] C. Document the first upgrade and subsequent maintenance. Verify prior and current checkouts.

## Plan

- [x] A. Adapt provisioning and inventory to each Mac.
  - Done when tests cover both Xcode states, disk failures and inventory isolation.
- [x] B. Add a fast-forward updater.
  - Done when disposable remotes prove progress, repeatability and safe refusal.
- [x] C. Confirm distribution.
  - Done when tests and rollout instructions cover a previous checkout without requiring personal credentials.

## Notes

### 2026-12-12

Do not auto-approve a disk identity. Do not contact unspecified machines or copy credentials.

## Definition of Done

- [x] Tests, review and documentation complete

Local verification on 2026-12-12 passed ShellCheck and 96 offline tests.
Disposable copies of 6a7722e and 950ccc8 advanced to the candidate with
clean worktrees. The full sequence used stubbed package commands. Physical
MacBooks remain to be updated by their owner.
