#!/usr/bin/env python3
"""Converge the agent configuration owned by the selected bundles and work contexts."""
import argparse
import copy
import fnmatch
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from typing import NamedTuple, Tuple

import contexts as registry

try:
    import tomllib
except ImportError:  # Apple Command Line Tools ship Python 3.9.
    from pip._vendor import tomli as tomllib

HERE = Path(__file__).resolve().parent
DOTFILES = HERE.parents[1]
ROOT = DOTFILES / "target/home"
HOME = Path.home()
SHARED = Path(".agents/skills")
CLAUDE = Path(".claude/skills")
MANIFEST_FILE = ".skills-compose.json"
# Per-skill links that the retired linker created point here.
RETIRED_SOURCE = ROOT / SHARED
CONFIGS = (".claude/settings.json", ".codex/config.toml", ".pi/agent/settings.json",
           ".pi/agent/mcp.json", ".pi/agent/models.json", ".pi/agent/claude-bridge.json")
# A work context's agent homes link the shared instructions; ~/.claude and
# ~/.codex get theirs from mise.toml.
INSTRUCTIONS = {"claude_home": ".claude/CLAUDE.md", "codex_home": ".codex/AGENTS.md"}
SKILLS = json.loads((HERE / "agent-skills.json").read_text())
MANIFEST = json.loads((HERE / "agent-plugins.json").read_text())


def corpus_source():
    """The public corpus checkout: DOTFILES_SKILLS_SOURCE, else the vendor/skills submodule."""
    source = Path(os.environ.get("DOTFILES_SKILLS_SOURCE") or DOTFILES / "vendor/skills").expanduser()
    if not (source / "scripts/skills_cli.py").is_file():
        raise ValueError(f"skills corpus not found at {source}; run: git -C {DOTFILES} submodule update --init vendor/skills")
    return source


def corpus_overlays():
    """Private overlays: DOTFILES_SKILLS_OVERLAY (colon-separated), else vendor/skills-private when checked out."""
    configured = os.environ.get("DOTFILES_SKILLS_OVERLAY")
    if configured is not None:
        return [Path(p).expanduser() for p in configured.split(os.pathsep) if p]
    private = DOTFILES / "vendor/skills-private"
    return [private] if (private / "skills").is_dir() else []


class Niche(NamedTuple):
    """Niche skills a view composes even when their CLI is missing, and those it never composes."""
    selected: Tuple[str, ...]
    excluded: Tuple[str, ...]


class View(NamedTuple):
    """One composed skill directory: where, for which harness, with which niche skills."""
    path: Path
    harness: str
    niche: Niche


def niche_names(roots):
    return sorted({p.parent.name for root in roots for p in (root / "skills/niche").glob("*/SKILL.md")})


def corpus_roots():
    return [corpus_source(), *corpus_overlays()]


def matching(patterns):
    available = niche_names(corpus_roots())
    return {name for name in available for pattern in patterns if fnmatch.fnmatchcase(name, pattern)}


def selected_niche(ctx):
    """Niche skills a context composes even when their CLI is not on PATH."""
    return matching([pattern for bundle in ctx.bundles for pattern in SKILLS.get(bundle, [])] + list(ctx.skills))


def claimed_niche(contexts):
    """Niche skills a catalog bundle or a work context claims. A context composes a
    claimed skill only when it selects it; an unclaimed one follows PATH. Without
    work contexts nothing is claimed, so the personal view composes as it did before
    contexts existed."""
    if len(contexts) == 1:
        return set()
    bundles = ["essentials", *registry.catalog()]
    return matching([pattern for bundle in bundles for pattern in SKILLS.get(bundle, [])] +
                    [pattern for ctx in contexts for pattern in ctx.skills])


def niche(selected, contexts):
    return Niche(tuple(sorted(selected)), tuple(sorted(claimed_niche(contexts) - selected)))


def skill_views(contexts):
    """Codex, Pi and OpenCode read the shared ~/.agents/skills, which holds every
    context's skills; each Claude Code home gets only its own context's view."""
    union = {name for ctx in contexts for name in selected_niche(ctx)}
    return [View(HOME / SHARED, "codex", niche(union, contexts))] + [
        View(ctx.claude_home / "skills", "claude-code", niche(selected_niche(ctx), contexts)) for ctx in contexts]


def corpus_python():
    """An interpreter for the corpus toolchain, which needs Python 3.11 or newer."""
    if sys.version_info >= (3, 11):
        return [sys.executable]
    for minor in range(15, 10, -1):
        found = shutil.which(f"python3.{minor}")
        if found:
            return [found]
    mise = shutil.which("mise") or str(HOME / ".local/bin/mise")
    # Setup runs mise locked, and the lockfile only knows the pinned Python. Read
    # the pin from the source config: on a fresh machine this runs before
    # ~/.config/mise/config.toml is deployed, and an unpinned request is "latest".
    config = HERE.parents[1] / "target/home/.config/mise/config.toml"
    return ["env", f"MISE_GLOBAL_CONFIG_FILE={config}", f"MISE_TRUSTED_CONFIG_PATHS={config.parent}",
            mise, "exec", "python", "--", "python3"]


PLANS = {}


def compose(view, dry_run):
    if dry_run and view in PLANS:
        return PLANS[view]
    source = corpus_source()
    overlays = corpus_overlays()
    command = [*corpus_python(), "-B", str(HERE / "compose-skills.py"), "--root", str(source)]
    for overlay in overlays:
        command += ["--overlay", str(overlay)]
    command += ["--harness", view.harness, "--out", str(view.path)]
    for name in sorted(set(SKILLS["excludedSkills"]) | set(view.niche.excluded)):
        command += ["--exclude-skill", name]
    for name in SKILLS["excludedNicheClis"]:
        command += ["--exclude-niche-cli", name]
    if view.niche.selected:
        command += ["--with-niche", *view.niche.selected]
    if dry_run:
        command.append("--dry-run")
    result = subprocess.run(command, stdin=subprocess.DEVNULL, capture_output=True, text=True)
    if result.returncode != 0:
        raise ValueError(f"composing {view.harness} skills into {view.path} failed: {result.stderr.strip()}")
    plan = json.loads(result.stdout)
    if dry_run:
        PLANS[view] = plan
    return plan


def composed_manifest(view):
    try:
        return json.loads((view / MANIFEST_FILE).read_text())
    except (OSError, ValueError):
        return None


def retired_link(rel, path):
    """A per-skill link the retired linker owned: same name, into the old source tree.

    A Claude link into the shared view is retired only when what it points at is
    gone, was itself a retired link, or is now a composed copy. A link to a
    host-owned skill there (one another tool installed) stays.
    """
    if not path.is_symlink():
        return False
    target = immediate_link_target(path)
    if target == RETIRED_SOURCE / path.name:
        return True
    shared = HOME / SHARED / path.name
    if rel != CLAUDE or target != shared:
        return False
    composed = (composed_manifest(HOME / SHARED) or {}).get("skills", [])
    return not shared.exists() or retired_link(SHARED, shared) or path.name in composed


def selected_skills(ctx, contexts):
    plan = compose(View(HOME / SHARED, "codex", niche(selected_niche(ctx), contexts)), dry_run=True)
    return sorted(entry["name"] for entry in plan["placed"])


def hidden_skills(contexts):
    """Per context, the SKILL.md paths in the shared view that its Codex home disables."""
    shared = skill_views(contexts)[0]
    union = compose(shared, dry_run=True)["placed"]
    hidden = {}
    for ctx in contexts:
        own = set(selected_skills(ctx, contexts))
        hidden[ctx.name] = sorted(str(shared.path / e["dest"] / "SKILL.md") for e in union if e["name"] not in own)
    return hidden


def command_available(name):
    executable = shutil.which(name)
    if not executable:
        return False
    # A rustup or mise shim can exist when the toolchain lacks rust-analyzer.
    # Both LSP servers support a local --version probe without starting a service.
    try:
        return subprocess.run([executable, "--version"], stdin=subprocess.DEVNULL,
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                              timeout=3).returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


def selected_plugins(ctx):
    result = MANIFEST.copy()
    requirements = result.pop("pluginRequirements")
    def enabled(name):
        entry = requirements.get(name, {})
        return (entry.get("bundle", "essentials") in ctx.bundles and
                ("command" not in entry or command_available(entry["command"])))
    result["plugins"] = [name for name in result["plugins"] if enabled(name)]
    markets = {name.split("@", 1)[1] for name in result["plugins"]}
    result["marketplaces"] = [m for m in result["marketplaces"] if m["name"] in markets]
    return result


def immediate_link_target(path):
    return Path(os.path.abspath(path.parent / os.readlink(path)))


def check_parents(path):
    for parent in path.relative_to(HOME).parents:
        candidate = HOME / parent
        if candidate.is_symlink() or (candidate.exists() and not candidate.is_dir()):
            raise ValueError(f"host-owned parent of {path}: {candidate}")


def skill_changes(contexts):
    for skill_view in skill_views(contexts):
        view = skill_view.path
        rel = view.relative_to(HOME)
        check_parents(view)
        legacy = view.is_symlink()
        if legacy:
            allowed = [RETIRED_SOURCE] + ([HOME / SHARED] if rel == CLAUDE else [])
            if immediate_link_target(view) not in allowed:
                raise ValueError(f"host-owned skill directory link: {view}")
        elif view.exists() and not view.is_dir():
            raise ValueError(f"expected skill directory at {view}")
        pending = legacy or not view.is_dir()
        if pending:
            yield ("directory", view, None, os.readlink(view) if legacy else None)
        else:
            for path in sorted(view.iterdir()):
                if retired_link(rel, path):
                    pending = True
                    yield ("unlink", path, None, os.readlink(path))
        if not pending:
            plan = compose(skill_view, dry_run=True)
            current = composed_manifest(view) or {}
            placed = sorted(entry["dest"] for entry in plan["placed"])
            if current.get("fingerprint") == plan["fingerprint"] and current.get("skills") == placed:
                continue
        yield ("compose", view, skill_view, None)


def fill_defaults(local, defaults):
    """Add missing dictionary entries while retaining machine-owned preferences."""
    for key, value in defaults.items():
        if key not in local:
            local[key] = copy.deepcopy(value)
        elif isinstance(value, dict) and isinstance(local[key], dict):
            fill_defaults(local[key], value)


# The impeccable skill and its design-detector hooks were retired.
RETIRED_DESCRIPTION = ("Impeccable design detector: immediate-tier checks after Edit/Write on UI files, "
                       "full-rule deep pass on Stop.")


def retired_design_hook(group):
    return any("/impeccable/scripts/impeccable" in hook.get("command", "") for hook in group.get("hooks", []))


def claude_settings(local, defaults, fresh, ctx):
    enabled = selected_plugins(ctx)["plugins"]
    plugins = local.setdefault("enabledPlugins", {})
    for name in defaults.pop("enabledPlugins"):
        if name in enabled:
            plugins[name] = True
        elif name in plugins:
            plugins[name] = False
    skill_overrides = defaults.pop("skillOverrides", {})
    if skill_overrides:
        fill_defaults(local.setdefault("skillOverrides", {}), skill_overrides)
    hooks = local.setdefault("hooks", {})
    managed = defaults.pop("hooks")
    for event in sorted(set(hooks) | set(managed)):
        current = [group for group in hooks.get(event, []) if not retired_design_hook(group)]
        for group in managed.get(event, []):
            if group not in current:
                current.append(copy.deepcopy(group))
        if current:
            hooks[event] = current
        else:
            hooks.pop(event, None)
    if local.get("description") == RETIRED_DESCRIPTION:
        local.pop("description")
    # A GUI-launched agent can lack activation and mise does not always create
    # shims. mise exec supplies PATH to ccstatusline and its ccusage widget.
    status = defaults["statusLine"]
    if local.get("statusLine") == status:
        local.pop("statusLine")
    status["command"] = '"$HOME/.local/bin/mise" exec -- ccstatusline'
    # An existing host keeps its model, permissions and prompt preferences.
    if fresh:
        fill_defaults(local, defaults)
    elif "statusLine" not in local:
        local["statusLine"] = defaults["statusLine"]


def selected_pi_packages(packages, ctx):
    return [package for package in packages
            if package != "npm:pi-web-access" or "web" in ctx.bundles]


def pi_settings(local, defaults, fresh, ctx):
    packages = local.setdefault("packages", [])
    managed = defaults.pop("packages")
    selected = selected_pi_packages(managed, ctx)
    for package in managed:
        configured_source = any(isinstance(entry, dict) and entry.get("source") == package
                                for entry in packages)
        if package not in selected:
            if configured_source:
                raise ValueError(f"review the host's customized Pi package {package} in ~/.pi/agent/settings.json")
            if package in packages:
                packages.remove(package)
        elif package not in packages and not configured_source:
            packages.append(package)
    if fresh:
        fill_defaults(local, defaults)


def skill_block(path):
    return f"[[skills.config]]\npath = {json.dumps(path)}\nenabled = false\n"


def codex_settings(content, source, ctx, hidden, managed):
    # Bootstrap from the curated base. Existing preferences and project tables
    # belong to Codex; only the named managed MCP server tables and the
    # [[skills.config]] entries that hide other contexts' shared skills change.
    text = source if content is None else content
    current = tomllib.loads(text)
    expected = copy.deepcopy(current)
    servers = expected.setdefault("mcp_servers", {})
    for name, entry in tomllib.loads(source)["mcp_servers"].items():
        header = f"[mcp_servers.{name}]"
        block = header + "\n" + "\n".join(f"{k} = {json.dumps(v)}" for k, v in entry.items()) + "\n"
        if name == "lean-lsp" and "system-engineering" not in ctx.bundles:
            if name not in servers:
                continue
            if servers[name] != entry or block not in text:
                raise ValueError("review host-owned [mcp_servers.lean-lsp] before switching profiles")
            text = text.replace(block, "", 1)
            del servers[name]
        elif name not in servers:
            text = text.rstrip() + "\n\n" + block
            servers[name] = entry
    skills = expected.get("skills", {})
    entries = skills.get("config", []) if isinstance(skills, dict) else []
    present = set()
    for entry in list(entries):
        path = entry.get("path") if isinstance(entry, dict) else None
        if path not in managed or entry.get("enabled") is not False:
            continue
        if path in hidden:
            present.add(path)
            continue
        if entry != {"path": path, "enabled": False} or skill_block(path) not in text:
            raise ValueError(f"review host-owned [[skills.config]] for {path} in the Codex config")
        text = text.replace(skill_block(path), "", 1)
        entries.remove(entry)
    for path in hidden:
        if path not in present:
            text = text.rstrip() + "\n\n" + skill_block(path)
            entries.append({"path": path, "enabled": False})
    if entries:
        expected.setdefault("skills", {})["config"] = entries
    elif "config" in skills:
        del skills["config"]
        if not skills and "[skills]" not in text:
            del expected["skills"]
    if tomllib.loads(text) != expected:
        raise ValueError("cannot edit managed Codex entries without altering host TOML")
    return text


def config_targets(contexts):
    """(path, tracked source relative to target/home, owning context) per managed config."""
    for ctx in contexts:
        yield ctx.claude_home / "settings.json", CONFIGS[0], ctx
        yield ctx.codex_home / "config.toml", CONFIGS[1], ctx
    for relative in CONFIGS[2:]:
        yield HOME / relative, relative, contexts[0]


def config_changes(contexts):
    hidden = hidden_skills(contexts)
    # Only niche skills differ between contexts. Host entries for other skills stay.
    managed = {str(HOME / SHARED / name / "SKILL.md") for name in niche_names(corpus_roots())}
    managed.update(path for paths in hidden.values() for path in paths)
    for path, relative, ctx in config_targets(contexts):
        check_parents(path)
        if path.is_symlink() and immediate_link_target(path) != ROOT / relative:
            raise ValueError(f"host-owned config link: {path}")
        if path.exists() and not path.is_file():
            raise ValueError(f"expected a regular file at {path}")
        content = path.read_text() if path.is_file() else None
        source = (ROOT / relative).read_text()
        if path.suffix == ".toml":
            updated = codex_settings(content, source, ctx, hidden[ctx.name], managed)
        else:
            local = json.loads(content) if content is not None else {}
            before = copy.deepcopy(local)
            defaults = json.loads(source)
            if not isinstance(local, dict):
                raise ValueError(f"expected a configuration object at {path}")
            if relative == ".claude/settings.json":
                claude_settings(local, defaults, content is None, ctx)
            elif relative == ".pi/agent/settings.json":
                pi_settings(local, defaults, content is None, ctx)
            else:
                fill_defaults(local, defaults)
            if not path.is_symlink() and content is not None and local == before:
                continue
            updated = json.dumps(local, indent=2, ensure_ascii=False) + "\n"
        if content != updated or path.is_symlink():
            yield ("configure", path, (content, updated), os.readlink(path) if path.is_symlink() else None)


def link_changes(contexts):
    """Instruction links in work context homes. A file or other link there is the host's."""
    for ctx in contexts[1:]:
        for home_field, relative in INSTRUCTIONS.items():
            path = getattr(ctx, home_field) / Path(relative).name
            check_parents(path)
            if not path.exists() and not path.is_symlink():
                yield ("link", path, ROOT / relative, None)


def apply_change(action, path, value, expected_link):
    check_parents(path)
    if (os.readlink(path) if path.is_symlink() else None) != expected_link:
        raise ValueError(f"link changed during apply; review {path}")
    path.parent.mkdir(parents=True, exist_ok=True)
    if action == "configure":
        # Preserve an existing restrictive mode. A legacy link is replaced at
        # the destination, never followed for writes.
        before, updated = value
        if (path.read_text() if path.exists() else None) != before:
            raise ValueError(f"configuration changed during apply; retry {path}")
        with tempfile.NamedTemporaryFile(dir=path.parent, mode="w", delete=False) as tmp:
            temp_path = Path(tmp.name)
            try:
                tmp.write(updated)
                if path.is_file() and not path.is_symlink():
                    os.fchmod(tmp.fileno(), path.stat().st_mode & 0o777)
                tmp.flush()
                os.replace(temp_path, path)
            finally:
                if temp_path.exists():
                    temp_path.unlink()
    elif action == "directory":
        if path.is_symlink():
            path.unlink()
        path.mkdir()
    elif action == "unlink":
        path.unlink()
    elif action == "link":
        path.symlink_to(value)
    elif action == "compose":
        compose(value, dry_run=False)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    for name in ("plan", "check", "list", "list-configs", "plugins", "pi-packages"):
        mode.add_argument("--" + name, action="store_true")
    parser.add_argument("--context", default=registry.PERSONAL,
                        help="context for --list and --plugins (default: personal)")
    args = parser.parse_args()
    contexts = registry.load(HOME, os.environ["DOTFILES_BUNDLES"].split())
    chosen = {ctx.name: ctx for ctx in contexts}.get(args.context)
    if chosen is None:
        raise ValueError(f"unknown context {args.context}")
    if args.list:
        print("\n".join(selected_skills(chosen, contexts)))
        return 0
    if args.list_configs:
        print("\n".join(CONFIGS))
        return 0
    if args.pi_packages:
        defaults = json.loads((ROOT / ".pi/agent/settings.json").read_text())
        print("\n".join(selected_pi_packages(defaults["packages"], contexts[0])))
        return 0
    if args.plugins:
        print(json.dumps(selected_plugins(chosen)))
        return 0
    changes = list(skill_changes(contexts)) + list(config_changes(contexts)) + list(link_changes(contexts))
    for action, path, value, expected_link in changes:
        print(f"{action} ~/{path.relative_to(HOME)}", file=sys.stderr)
        if not args.check and not args.plan:
            apply_change(action, path, value, expected_link)
    return int(args.check and bool(changes))


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, TypeError, AttributeError, KeyError) as exc:
        # A malformed document may contain secrets; report its location/type,
        # never dump configuration values.
        sys.exit(f"agent profile: {exc}")
