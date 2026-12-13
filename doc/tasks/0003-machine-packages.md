# Task 0003 — Persist package decisions per Mac

**Status:** done
**Scope ref:** README.md#customization

## Acceptance criteria

- [x] A successful local remove survives sync, check and checkout updates. Add reverses it. Failed package operations leave policy unchanged.
- [x] Capture the current Homebrew casks on demand without changing the shared Brewfile or other Macs.
- [x] Use the same selection for the menu, CLI and Bundle. Include local policy in encrypted backups.

## Notes

2026-12-12 — Keep defaults on unconfigured Macs. Only enable private publishing after an explicit named capture or restore.

2026-12-12 — Shared choices and machine selections use separate JSON files in the authenticated owner's private mac-recovery repository. Verify visibility before access and use the prior blob SHA for updates. See [GitHub Contents API](https://docs.github.com/en/rest/repos/contents). Simulated GitHub tests cover a public repository, name reuse, sharing, restoration and stale writes. The public kit contains no real machine lists from this change.
