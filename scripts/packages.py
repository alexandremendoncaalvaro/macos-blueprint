"""Resolve a shared base, optional private defaults and per-Mac selections."""
import base64
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
FILE = Path.home() / ".config/macos-blueprint/packages.json"
CORE = {"brew " + name for name in ("git", "gh", "age", "mise", "fzf", "starship")}
PACKAGE = re.compile(r"(brew|cask|vscode) ([a-zA-Z0-9][a-zA-Z0-9+._@/-]*)")


def require(ok, message):
    if not ok:
        raise ValueError(message)


def items(values):
    require(isinstance(values, list) and all(
        isinstance(v, str) and PACKAGE.fullmatch(v) and ".." not in v for v in values
    ), "Invalid package selection")
    return set(values)


def catalog():
    result = []
    for line in (ROOT / "Brewfile").read_text().splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        match = re.fullmatch(r'(brew|cask|vscode)\s+"([^"]+)"\s*(?:#.*)?', line)
        require(match, "Unsupported Brewfile entry: " + line)
        result.append(" ".join(match.groups()))
    items(result)
    return result


def load():
    require(not FILE.is_symlink(), "Refusing a symlinked package profile")
    if not FILE.exists():
        return dict(personal=False, include=[], exclude=[], shared=[])
    state = json.loads(FILE.read_text())
    require(isinstance(state, dict) and type(state.get("personal")) is bool,
            "Invalid local package profile")
    for key in ("include", "exclude", "shared"):
        items(state[key])
    return state


def save(state):
    FILE.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile("w", dir=FILE.parent, delete=False) as f:
        json.dump(state, f, indent=2, sort_keys=True)
        f.write("\n")
    os.replace(f.name, FILE)


def manifest(state):
    defaults = catalog()
    base = CORE if state["personal"] else set(defaults)
    selected = (base | items(state["include"]) | items(state["shared"])) - items(state["exclude"])
    if "cask visual-studio-code" not in selected:
        selected = {v for v in selected if not v.startswith("vscode ")}
    for value in dict.fromkeys(defaults + sorted(selected)):
        if value in selected:
            kind, name = value.split()
            print(f'{kind} "{name}"')


def remember(state, linking=False):
    # Record apps and known optional tools, never all transitive dependencies.
    def installed(kind, *flags):
        names = subprocess.check_output(["brew", "list", *flags, "-1"], text=True)
        return items([kind + " " + name for name in names.splitlines()])
    casks = installed("cask", "--cask")
    formulae = installed("brew", "--formula", "--installed-on-request")
    known = set(catalog()) | items(state["include"]) | items(state["shared"])
    selected = casks | formulae
    if "cask visual-studio-code" in casks:
        if not state["personal"]:
            selected.update(v for v in known if v.startswith("vscode "))
        else:
            selected.update(v for v in items(state["include"]) | items(state["shared"]) if v.startswith("vscode "))
    first = not state["personal"]
    state["personal"] = True
    shared = items(state["shared"])
    state["include"] = sorted(selected - shared - CORE - items(state["exclude"]))
    if not first and not linking:
        state["exclude"] = sorted(items(state["exclude"]) | (shared - selected - CORE))
    publish(state)
    print(f"Saved {len(casks)} Homebrew casks for this Mac.")


def machine(value):
    require(isinstance(value, str) and re.fullmatch("[a-z0-9][a-z0-9-]{0,47}", value)
            and value != "global", "Use a machine name such as macbook-m5")
    return value


def api(path, *args, data=None, quiet=False):
    cmd = ["gh", "api", path, "--hostname", "github.com", *args]
    return subprocess.check_output(cmd, input=data, text=True,
                                   stderr=subprocess.PIPE if quiet else None).strip()


def connect(state):
    login = api("user", "--jq", ".login")
    require(re.fullmatch("[a-zA-Z0-9-]+", login), "Invalid GitHub account")
    repo = f"repos/{login}/mac-recovery"
    require(state.get("repo", repo) == repo, "GitHub account changed")
    require(api(repo, "--jq", ".visibility") == "private", "mac-recovery must be private")
    state["repo"] = repo
    return repo + "/contents/apps/"


def read(path):
    try:
        obj = json.loads(api(path, quiet=True))
    except subprocess.CalledProcessError as exc:
        if exc.returncode == 1 and str(json.loads(exc.output or "{}").get("status")) == "404":
            return None, None
        raise
    payload = json.loads(base64.b64decode(obj["content"]))
    require(isinstance(payload, dict), "Invalid remote profile")
    return payload, obj["sha"]


def write(path, payload, sha):
    raw = json.dumps(payload, sort_keys=True, indent=2).encode()
    body = dict(message="Update private package choices", content=base64.b64encode(raw).decode())
    if sha:
        body["sha"] = sha
    result = json.loads(api(path, "--method", "PUT", "--input", "-", data=json.dumps(body)))
    return result["content"]["sha"]


def shared_state(state, prefix):
    value, sha = read(prefix + "global.json")
    state["shared"] = sorted(items(value["packages"])) if value is not None else []
    return sha


def publish(state):
    save(state)  # Keep the local decision even if the network fails.
    if "machine" not in state:
        return
    prefix = connect(state)
    path = prefix + machine(state["machine"]) + ".json"
    payload = {key: state[key] for key in ("include", "exclude")}
    previous, sha = read(path)
    require(sha == state.get("sha"), "Remote changes detected. Local choices preserved.")
    if previous != payload:
        state["sha"] = write(path, payload, sha)
    save(state)


def link(state, name, restore=False):
    name = machine(name)
    require("machine" not in state, "Already linked to a Mac")
    prefix = connect(state)
    remote, sha = read(prefix + name + ".json")
    if restore:
        require(not FILE.exists(), "Local choices exist. Restore only on an unconfigured Mac.")
        require(remote is not None, "No such machine")
        state.update(sha=sha, include=sorted(items(remote["include"])),
                     exclude=sorted(items(remote["exclude"])), personal=True)
    else:
        require(remote is None, "Name already in use. Choose another name or use mac apps restore.")
    shared_state(state, prefix)
    state["machine"] = name
    if restore:
        save(state)


def change_shared(state, entry, remove=False):
    require("machine" in state, "Run mac remember <machine> first")
    prefix = connect(state)
    sha = shared_state(state, prefix)
    current = items(state["shared"])
    updated = current - entry if remove else current | entry
    if current != updated:
        write(prefix + "global.json", {"packages": sorted(updated)}, sha)
    state["shared"] = sorted(updated)
    save(state)


def main(action, *args):
    state = load()
    if action == "validate":
        if args == ("global",):
            require("machine" in state, "Run mac remember <machine> first")
            connect(state)
    elif action == "manifest" and not args:
        manifest(state)
    elif action == "remember" and len(args) <= 1:
        linking = bool(args and args[0] != state.get("machine"))
        if linking:
            link(state, args[0])
        remember(state, linking)
    elif action == "apps" and args == ("refresh",):
        if "machine" in state:
            shared_state(state, connect(state))
            save(state)
    elif action == "apps" and args == ("push",):
        require("machine" in state, "Run mac remember <machine> first")
        publish(state)
    elif action == "apps" and len(args) == 2 and args[0] == "restore":
        link(state, args[1], restore=True)
    elif action == "apps" and len(args) == 2 and args[0] in ("share", "unshare"):
        remove = args[0] == "unshare"
        local = items(state["include"])
        choices = items(state["shared"]) if remove else local
        entry = {v for v in choices if v.split()[1] == args[1]}
        require(len(entry) == 1, "Check the package name and scope in mac apps")
        change_shared(state, entry, remove)
        retained = local | (entry - items(state["exclude"])) if remove else local - entry
        state["include"] = sorted(retained)
        publish(state)
    elif action == "apps" and not args:
        print("Mac:", state.get("machine", "local only"))
        print("Base:", ", ".join(sorted(CORE)) if state["personal"] else "Brewfile")
        for key in ("shared", "include", "exclude"):
            print(key + ":", ", ".join(state[key]) or "-")
    elif action in ("add", "remove", "global") and len(args) == 2:
        entry = items([" ".join(args)])
        include, exclude = items(state["include"]), items(state["exclude"])
        if action == "global":
            state.update(include=sorted(include | entry), exclude=sorted(exclude - entry))
            save(state)
            change_shared(state, entry)
            state.update(include=sorted(include - entry), exclude=sorted(exclude - entry))
        elif action == "add":
            state.update(include=sorted(include | entry), exclude=sorted(exclude - entry))
        else:
            state.update(include=sorted(include - entry), exclude=sorted(exclude | entry))
        publish(state)
    else:
        raise ValueError("Use mac remember [machine] or mac apps [refresh|push|restore NAME|share APP|unshare APP]")


if __name__ == "__main__":
    try:
        main(*sys.argv[1:])
    except (OSError, ValueError, KeyError, TypeError, subprocess.CalledProcessError) as exc:
        sys.exit(f"Packages: {exc}")
