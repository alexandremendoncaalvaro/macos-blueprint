#!/usr/bin/env python3
"""Generate Brewfile.lock.json with exact installed versions."""
import json
import subprocess
import datetime
import tempfile
from pathlib import Path


def get_versions(cmd):
    result = subprocess.run(cmd, stdout=subprocess.PIPE, text=True, check=True)
    versions = {}
    for line in result.stdout.strip().split("\n"):
        if line:
            parts = line.split()
            versions[parts[0]] = parts[1] if len(parts) > 1 else ""
    return dict(sorted(versions.items()))


def main():
    lock = {
        "generated": datetime.datetime.now(datetime.timezone.utc).strftime(
            "%Y-%m-%dT%H:%M:%SZ"
        ),
        "formulae": get_versions(["brew", "list", "--formula", "--versions"]),
        "casks": get_versions(["brew", "list", "--cask", "--versions"]),
    }

    dotfiles = Path.home() / ".local/share/dotfiles"
    dotfiles.mkdir(parents=True, exist_ok=True)
    lockfile = dotfiles / "Brewfile.lock.json"
    if lockfile.exists():
        previous = json.loads(lockfile.read_text())
        if all(previous.get(k) == lock[k] for k in ("formulae", "casks")):
            return
    with tempfile.NamedTemporaryFile(mode="w", dir=dotfiles, delete=False) as tmp:
        tmp.write(json.dumps(lock, indent=2) + "\n")
    Path(tmp.name).replace(lockfile)
    print(f"Written {lockfile}")


if __name__ == "__main__":
    main()
