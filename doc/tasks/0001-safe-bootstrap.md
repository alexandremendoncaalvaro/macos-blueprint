# Task 0001 — Make Mac provisioning safe to repeat

**Status:** done
**Created:** 2026-12-12
**Scope ref:** README.md#scope
**Evidence ref:** doc/research/0001-ground-safe-bootstrap.md
**Owner:** Codex
**Execution:** AFK
**Spec ref:**
**Board ref:**

## Context

A second setup can overwrite an existing external copy. A failed dependency query can report a healthy machine. Preserve the current Mac and make uncertainty observable.

## Target State

Sync preserves data. Diagnostics distinguish drift from errors. A normal update uses the native verification path. The same policy holds in the menu and terminal.

## Uncertainty Register

- Safe merging of user directories | gates A | insufficient evidence for automatic migration. Retire by excluding data transfer and reporting conflicts.
- Volume recognition | gates A | diskutil reports the exact mount point and UUID on this Mac. Fail closed on lookup failure. No disk query on each Zsh startup.
- Registry verification | gates C | native mise path only. TLS failures remain visible. No automatic trust exceptions.
- Exact multi-platform restore | gates C | Brew inventory only. Defer global mise locking until a clean restore proves backend support.

## Acceptance Criteria

- [x] A. Existing local directories and wrong links survive. Wrong disks block apply. The effective mise shims lead system tools in a clean Zsh.
- [x] B. Failed mise queries, empty dependency trees, missing configured storage and inactive agents cannot yield a clean report. Plan is read-only. Strict and JSON checks are scriptable.
- [x] C. Sync avoids Brew upgrades. Codex keeps native provenance defaults. No automatic Git commits or hidden cleanup failures. Unchanged inventory is byte stable.
- [x] D. Regression suite, documentation and working-tree review cover A through C. No user data migration, package upgrades or remote writes during validation.

## Plan

- [x] A. Storage and shell
  - Done when temporary homes prove preservation, disk mismatch rejection, and effective shims. Validate the real volume read-only.
- [x] B. Diagnosis
  - Done when injected errors and warnings have distinct outcomes, the agent is user-specific and verified, and the weekly check cannot silently swallow a failed run.
- [x] C. Maintenance
  - Done when command traces prove update policy, lockfile-based TUI installation and cleanup error propagation. Verify inventory stability.
- [x] D. Delivery
  - Done when the frozen criteria match, shell lint, regression and dev tests run, and the installed commands are checked without applying provisioning.

## Notes

### 2026-12-12

Working tree on 9ff2b2c, including existing uncommitted edits. No PR or prior review receipts. Compare the frozen portion after normalizing checkbox state. No independent reviewer requested.

### 2026-12-12

A. Reproduced missing shims and wrong disk acceptance in disposable homes. Removed transfer and deletion from sync. Verified the live mount and links. No automatic migration or checksum claim.

B. Injected a failed query, empty dependency tree, inactive agent, offline conditional export and interrupted weekly report. The check distinguishes failure and drift. The local strict run used the existing macOS SSH agent socket and returned empty warnings and errors. Login shell setup is path-based. The UUID check runs in the maintenance commands.

C. Simulated failures stopped upgrades, removal and pruning. A failed uninstall previously dropped the manifest entry. Added an exact-name success test as well. No live package changes. The native Codex dry run found no eligible update. TLS verification on a future download remains untested.

D. ShellCheck, JavaScript syntax, module imports, plist lint, Zsh syntax, git diff --check and the ground checker passed. Count successful TAP lines with grep -c '^ok ' in each output. bats tests/kit/ ran 18, bats tests/dev/ excluding images.bats ran 66 and bats tests/dev/images.bats ran 2 online. No skipped cases. The installed sources matched the tested copy. The two-axis review was inline, without an independent reviewer. This closes the bounded implementation. Full machine recovery and interactive application of system settings remain untested.

### 2026-12-12 — Independent review

The follow-up review identified two blockers in A. Check the SSD before activating shims and before profile recovery. This supersedes the startup optimization in the uncertainty register. Validate the archived binding before restoring. Use the local restore helper, anchor provisioning to this checkout and require a nonempty SSH fingerprint. Tests exercise wrong-disk startup, early termination, isolation and restoration refusal. The original criteria remain unchanged.

## Definition of Done

- [x] Local tests pass
- [x] Two-axis review recorded
- [x] No orphan TODO or FIXME introduced
- [x] Notes close the implementation
