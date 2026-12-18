#!/usr/bin/env python3
"""Render the README inventory tables from the files that own each fact.

Each generated section sits between <!-- inventory:NAME:start --> and
<!-- inventory:NAME:end --> in README.md. The default mode rewrites those
sections; --check prints a diff and exits 1 when README.md is stale.
"""
import argparse
import difflib
import importlib.util
import json
from pathlib import Path
import re
import subprocess
import sys

try:
    import tomllib
except ImportError:  # Apple Command Line Tools ship Python 3.9.
    from pip._vendor import tomli as tomllib

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
MISE = ROOT / "target/home/.config/mise"
README = ROOT / "README.md"
MARKER = re.compile(r"<!-- inventory:([a-z-]+):start -->\n.*?<!-- inventory:\1:end -->", re.S)
OS_NAMES = {"macos": "macOS", "linux": "Linux"}
PROFILES = ("essentials", "work", "full")

sys.path.insert(0, str(HERE))
_spec = importlib.util.spec_from_file_location("agent_profile", HERE / "agent-profile.py")
agents = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(agents)
registry = agents.registry


def read(path):
    return (ROOT / path).read_text()


def toml(path):
    return tomllib.loads(read(path))


def cell(text):
    return str(text).replace("|", "\\|")


def code(text):
    return "`" + text + "`"


def table(header, rows):
    lines = ["| " + " | ".join(header) + " |", "|" + " --- |" * len(header)]
    lines += ["| " + " | ".join(cell(value) for value in row) + " |" for row in rows]
    return "\n".join(lines)


def home_path(path):
    return "~/" + str(Path(path).relative_to(agents.HOME))


# Profiles, bundles and setup-step selection come from running the real shell code.

def catalog():
    return registry.catalog()


def profile_bundles(selection):
    result = subprocess.run(
        ["bash", str(MISE / "dotfiles-profile.sh"), "bundles"], env={"PATH": "/usr/bin:/bin", "HOME": "/nonexistent",
                                                                     "DOTFILES_SELECTION": selection},
        capture_output=True, text=True, check=True)
    return result.stdout.split()


def shell_function(text, name):
    match = re.search(r"^" + name + r"\(\) \{.*?^\}$|^" + name + r"\(\) \{.*\}$", text, re.S | re.M)
    if not match:
        raise ValueError(f"{name} not found")
    return match.group(0)


STAGED = read("scripts/dotfiles/mise-setup-staged.sh")
LIB = read("scripts/dotfiles/lib.sh")


def setup_plan():
    block = re.search(r"^setup_plan=\(\n(.*?)^\)$", STAGED, re.S | re.M).group(1)
    return [line.strip().strip('"').split("|") for line in block.splitlines() if line.strip()]


def selection_matrix():
    """Every host shape the selection code distinguishes: OS, profile, bundles, opt-in variables."""
    variables = sorted(set(re.findall(r"\$\{(DOTFILES_[A-Z_]+):-0\}\" == 1",
                                      shell_function(STAGED, "step_selected") + shell_function(LIB, "profile_identity"))))
    shapes = []
    for os_name in OS_NAMES:
        for profile in PROFILES:
            extras = [()] + [(b,) for b in catalog() if profile != "full" and b != "personal-extras"]
            for extra in extras:
                bundles = profile_bundles(" ".join((profile,) + extra))
                for mask in range(1 << len(variables)):
                    on = tuple(v for i, v in enumerate(variables) if mask & (1 << i))
                    shapes.append((os_name, profile, tuple(bundles), on))
    return variables, shapes


VARIABLES, SHAPES = selection_matrix()


def evaluate(predicates):
    """Run each bash predicate on every shape; {predicate: [bool per shape]}."""
    script = "\n".join([
        'is_linux() { [[ "$OS" == linux ]]; }',
        'is_macos() { [[ "$OS" == macos ]]; }',
        'profile_has() { [[ " ${DOTFILES_BUNDLES} " == *" $1 "* ]]; }',
        shell_function(LIB, "profile_identity"),
        "filter_from_index=1; filter_until_index=999; only_filters=(); skip_filters=()",
        shell_function(STAGED, "step_selected"),
        'while IFS="|" read -r OS DOTFILES_PROFILE DOTFILES_BUNDLES on predicate; do',
        '  for v in $on; do export "$v=1"; done',
        '  if eval "$predicate"; then echo 1; else echo 0; fi',
        '  for v in $on; do unset "$v"; done',
        "done",
    ])
    lines = [f"{s[0]}|{s[1]}|{' '.join(s[2])}|{' '.join(s[3])}|{p}" for p in predicates for s in SHAPES]
    env = {"PATH": "/usr/bin:/bin"}
    result = subprocess.run(["bash", "-c", script], input="\n".join(lines) + "\n", env=env,
                            capture_output=True, text=True, check=True)
    flags = [line == "1" for line in result.stdout.split()]
    return {p: flags[i * len(SHAPES):(i + 1) * len(SHAPES)] for i, p in enumerate(predicates)}


def describe(flags, what):
    """(platforms, condition) in words for one predicate's truth table."""
    systems = [os_name for os_name in OS_NAMES if any(f for f, s in zip(flags, SHAPES) if s[0] == os_name)]
    if not systems:
        raise ValueError(f"{what} never runs")
    rows = [(f, s) for f, s in zip(flags, SHAPES) if s[0] in systems]
    templates = [("every profile", lambda s: True), (code("full"), lambda s: s[1] == "full")]
    for v in VARIABLES:
        templates.append((f"{code('full')}, or {code(v + '=1')}", lambda s, v=v: s[1] == "full" or v in s[3]))
        templates.append((f"{code('full')} with {code(v + '=1')}", lambda s, v=v: s[1] == "full" and v in s[3]))
    templates += [(f"{code(b)} bundle", lambda s, b=b: b in s[2]) for b in catalog()]
    for label, test in templates:
        if all(f == test(s) for f, s in rows):
            return ", ".join(OS_NAMES[o] for o in systems), label
    raise ValueError(f"cannot describe when {what} runs; extend describe() in {Path(__file__).name}")


def step_descriptions():
    result = {}
    for path in (ROOT / "tasks").rglob("*"):
        if path.is_file():
            match = re.search(r'^#MISE description="(.*)"$', path.read_text(), re.M)
            if match:
                name = ":".join(path.relative_to(ROOT / "tasks").with_suffix("").parts)
                result[name] = match.group(1)
    return result


STEPS = setup_plan()
STEP_FLAGS = evaluate([f"step_selected 1 {name}" for _, name, *_ in STEPS] + ["profile_identity"])


def step_condition(name):
    return describe(STEP_FLAGS[f"step_selected 1 {name}"], name)


def section_profiles():
    rows = [(code(p), ", ".join(code(b) for b in profile_bundles(p))) for p in PROFILES]
    return table(["Profile", "Bundles"], rows)


def section_setup():
    descriptions = step_descriptions()
    optional = re.search(r"^optional_steps=\(\n(.*?)^\)$", STAGED, re.S | re.M).group(1).split()
    optional = {name.strip('"') for name in optional}
    rows = []
    for index, (kind, name, hook, *source) in enumerate(STEPS, 1):
        platforms, condition = step_condition(name)
        if kind == "dotfiles":
            about = f"Apply the {code(hook)} dotfile mappings from {code(source[0])}"
        else:
            about = descriptions[name]
        failure = "warns, continues" if name in optional else "stops setup"
        rows.append((str(index), code(name), platforms, condition, failure, about))
    return table(["#", "Step", "OS", "Runs for", "On failure", "What it does"], rows)


# Tools: config.toml includes each bundle fragment through dotfiles-profile.sh.

def includes(config_text):
    """(fragment path, bundle, Linux-only) for each include line of a mise config."""
    profile_script = (MISE / "dotfiles-profile.sh").read_text()
    splash_bundle = re.search(r'"\$2" == splash \]\] && profile_has ([a-z-]+)', profile_script).group(1)
    result = []
    for entry in tomllib.loads(config_text).get("include", []):
        literal = re.search(r"/bundles/([a-z-]+)\.toml$", entry)
        name = literal.group(1) if literal else re.search(r"include ([a-z.-]+)'", entry).group(1)
        if name == "splash":
            result.append(("splash-enabled.toml", splash_bundle, False))
        else:
            result.append((f"bundles/{name}.toml", name.split(".")[0], name.endswith(".linux")))
    return result


def tool_comments(text):
    """{tool key: (url, summary)} from the comment line above each [tools] entry."""
    found, comment = {}, None
    for line in text.splitlines():
        url = re.match(r"#\s*(https?://\S+)(?:\s+(?:\(\S+\)\s+)?-\s+(.*))?$", line)
        if url:
            comment = (url.group(1), (url.group(2) or "").split("; ")[0].rstrip(";,. "))
            continue
        entry = re.match(r'^"?([^"=\s]+)"?\s*=', line)
        if entry:
            if comment:
                found[entry.group(1)] = comment
            comment = None
        elif not line.startswith("#"):
            comment = None
    return found


def locked(lock, key, requested):
    entries = lock.get("tools", {}).get(key, [])
    for entry in entries:
        if requested in entry.get("specifiers", []):
            return entry["version"]
    return entries[0]["version"] if len(entries) == 1 else "not locked"


def platforms(spec, linux_only):
    systems = spec.get("os") if isinstance(spec, dict) else None
    if systems:
        return ", ".join(" ".join([OS_NAMES[s.split("/")[0]]] + s.split("/")[1:]) for s in systems)
    return "Linux" if linux_only else "macOS, Linux"


def section_tools():
    shared = tomllib.loads((MISE / "mise.lock").read_text())
    linux = tomllib.loads((MISE / "mise.linux.lock").read_text())
    sources = [(f, b, l, shared) for f, b, l in includes((MISE / "config.toml").read_text())]
    linux_config = (MISE / "config.linux.toml").read_text()
    sources.append(("config.linux.toml", "essentials", True, linux))
    sources += [(f, b, True, linux) for f, b, _ in includes(linux_config)]
    order = ["essentials"] + catalog()
    rows = []
    for fragment, bundle, linux_only, lock in sources:
        text = (MISE / fragment).read_text()
        comments = tool_comments(text)
        for key, spec in tomllib.loads(text).get("tools", {}).items():
            requested = spec.get("version") if isinstance(spec, dict) else spec
            versions = requested if isinstance(requested, list) else [requested]
            url, about = comments.get(key, (None, ""))
            name = f"[{code(key)}]({url})" if url else code(key)
            rows.append((order.index(bundle), key, name, ", ".join(versions),
                         ", ".join(locked(lock, key, v) for v in versions), code(bundle),
                         platforms(spec, linux_only), about))
    rows.sort(key=lambda r: (r[0], r[1].lower()))
    return table(["Tool", "Requested", "Locked", "Bundle", "OS", "About"], [r[2:] for r in rows])


def section_linux_packages():
    packages = sorted(k.split(":", 1)[1] for k in toml("mise.linux.toml")["bootstrap"]["packages"])
    _, condition = step_condition("install:linux:packages")
    return (f"{code('install:linux:packages')} installs these {code('apt')} packages for {condition}: "
            + ", ".join(code(p) for p in packages) + ".")


def brewfile(path, keyword):
    """[(name, kind)] from a Brewfile; kind is the heading comment right above an entry."""
    entries, heading, previous = [], None, ""
    for line in read(path).splitlines():
        match = re.match(keyword + r'\s+"([^"]+)"', line)
        if match:
            if previous.startswith("# ") and not previous.startswith("# http"):
                heading = previous[2:]
            entries.append((match.group(1), heading))
        previous = line.strip() if line.strip() else ""
    return entries


def section_apps():
    rows = []
    for step, path, keyword, fixed_kind in (
            ("install:macos:nanobrew-casks", "install/macos/common/nanobrew-casks.Brewfile", "cask", None),
            ("install:macos:nanobrew-formulae", "install/macos/common/nanobrew-formulae.Brewfile", "brew", "Formula")):
        _, condition = step_condition(step)
        for name, kind in brewfile(path, keyword):
            rows.append((fixed_kind or kind or "Cask", code(name), code(step), condition))
    for key in toml("mise.macos.toml").get("bootstrap", {}).get("packages", {}):
        steps = [n for _, n, h, *_ in STEPS if (ROOT / h).is_file() and key in read(h)]
        if len(steps) != 1:
            raise ValueError(f"expected one setup step to install {key}, found {steps}")
        step = steps[0]
        rows.append(("mise " + key.split(":")[0], code(key.split(":", 1)[1]), code(step), step_condition(step)[1]))
    fairy = read("tasks/install/macos/fairy-cursor")
    version = re.search(r'^VERSION = "([^"]+)"', fairy, re.M).group(1)
    rows.append(("Signed release", f"{code('fairy-cursor')} {version}", code("install:macos:fairy-cursor"),
                  step_condition("install:macos:fairy-cursor")[1]))
    rows.sort(key=lambda r: (r[0].lower(), r[1].lower()))
    return table(["Kind", "Name", "Installed by", "Profile"], rows)


def section_vscode():
    text = read("install/common/vscode-extensions.sh")
    ids = re.search(r'^readonly DEFAULT_VSCODE_EXTENSIONS="([^"]*)"', text, re.M).group(1).split()
    _, condition = step_condition("install:common:vscode-extensions")
    return table(["Extension", "Installed by", "Profile"],
                 [(f"[{code(i)}](https://marketplace.visualstudio.com/items?itemName={i})",
                   code("install:common:vscode-extensions"), condition) for i in sorted(ids)])


# Coding agents: evaluate the reconciler's own selection functions on sample contexts.

def sample_context(name, bundles):
    home = agents.HOME
    if name == registry.PERSONAL:
        return registry.personal(home, tuple(bundles))
    return registry.Context(name, home / "work" / name, home / f".claude-{name}", home / f".codex-{name}",
                            home / "work" / name / ".worktrees", tuple(bundles))


def bundle_requirement(present):
    """Words for which bundles select an item, given {bundle: selected with essentials + bundle}."""
    if present["essentials"]:
        return "every profile"
    chosen = [b for b in catalog() if present[b]]
    if len(chosen) != 1:
        raise ValueError(f"cannot describe a requirement on {chosen}")
    return f"{code(chosen[0])} bundle"


def per_bundle(select):
    """{bundle: result of select(context with essentials plus that bundle)}."""
    result = {"essentials": select(sample_context(registry.PERSONAL, ["essentials"]))}
    for bundle in catalog():
        result[bundle] = select(sample_context(registry.PERSONAL, ["essentials", bundle]))
    return result


def section_plugins():
    manifest = agents.MANIFEST
    requirements = manifest["pluginRequirements"]
    rows = []
    for agent, data in (("Claude Code", manifest), ("Codex", manifest["codex"])):
        sources = {m["name"]: m["source"] for m in data["marketplaces"]}
        for plugin in data["plugins"]:
            name, market = plugin.split("@", 1)
            need = requirements.get(plugin, {}) if agent == "Claude Code" else {}
            bundle = need.get("bundle", "essentials")
            words = "every profile" if bundle == "essentials" else f"{code(bundle)} bundle"
            if "command" in need:
                words += f" and {code(need['command'])} on {code('PATH')}"
            rows.append((agent, code(name), f"[{code(market)}](https://github.com/{sources[market]})", words))
    defaults = json.loads((agents.ROOT / ".pi/agent/settings.json").read_text())
    selected = per_bundle(lambda ctx: agents.selected_pi_packages(defaults["packages"], ctx))
    for package in defaults["packages"]:
        rows.append(("Pi", code(package), "Pi package", bundle_requirement(
            {b: package in chosen for b, chosen in selected.items()})))
    rows.sort(key=lambda r: (r[0], r[1].lower()))
    return table(["Agent", "Plugin or package", "Source", "Installed for"], rows)


def section_mcp():
    rows = []
    for server in agents.MANIFEST["mcpServers"]:
        rows.append(("Claude Code", code(server["name"]), server.get("transport", "http") + " " + code(server["url"]),
                     "every profile"))
    source = (agents.ROOT / ".codex/config.toml").read_text()
    servers = per_bundle(lambda ctx: tomllib.loads(agents.codex_settings(None, source, ctx, [], set()))
                         .get("mcp_servers", {}))
    for name, entry in tomllib.loads(source)["mcp_servers"].items():
        where = ("http " + code(entry["url"])) if "url" in entry else ("command " + code(entry["command"]))
        rows.append(("Codex", code(name), where, bundle_requirement({b: name in s for b, s in servers.items()})))
    rows.sort(key=lambda r: (r[0], r[1]))
    return table(["Agent", "Server", "Transport", "Configured for"], rows)


def section_skills():
    skills = agents.SKILLS
    rows = [(code(b), ", ".join(code(s) for s in sorted(skills[b])))
            for b in ["essentials"] + catalog() if skills.get(b)]
    text = table(["Bundle", "Niche skills composed even without their CLI"], rows)
    text += "\n\nExcluded from every view: " + ", ".join(code(s) for s in sorted(skills["excludedSkills"])) + "."
    text += ("\nNiche skills for these CLIs are never composed: "
             + ", ".join(code(s) for s in sorted(skills["excludedNicheClis"])) + ".")
    return text


def section_agent_homes():
    contexts = [sample_context(registry.PERSONAL, ["essentials"]), sample_context("acme", ["essentials"])]
    original = agents.matching
    agents.matching = lambda patterns: set()
    try:
        views = agents.skill_views(contexts)
    finally:
        agents.matching = original
    owner = {ctx.claude_home / "skills": ctx.name for ctx in contexts}
    rows = [(code(home_path(v.path)), "skill view", code(v.harness),
             code(owner[v.path]) if v.path in owner else "every context") for v in views]
    for path, relative, ctx in agents.config_targets(contexts):
        rows.append((code(home_path(path)), "merged settings", code("target/home/" + relative), code(ctx.name)))
    for field, relative in agents.INSTRUCTIONS.items():
        path = getattr(contexts[1], field) / Path(relative).name
        rows.append((code(home_path(path)), "link", code("target/home/" + relative), code(contexts[1].name)))
    rows.sort(key=lambda r: r[0])
    return table(["Path", "Kind", "Source or harness", "Context"], rows)


# Managed files: every [dotfiles] mapping, with the mise environment that loads it.

def mapping_files():
    names = ["mise.toml", "mise.macos.toml", "mise.linux.toml"]
    names += sorted(p.name for p in ROOT.glob("mise.df-*.toml"))
    return names


def mapping_condition(name):
    """(bundle or condition, OS) for a mapping file, following scripts/dotfiles/dotfiles.sh."""
    match = re.match(r"mise(?:\.df-([a-z-]+?))?(?:-?\.?(macos|linux))?\.toml$", name)
    env, os_name = match.group(1), match.group(2)
    systems = OS_NAMES[os_name] if os_name else "macOS, Linux"
    if env is None:
        return "every profile", systems
    if env in catalog():
        return f"{code(env)} bundle", systems
    gate = re.search(r"if (\w+); then envs\+=\(df-" + re.escape(env) + r"\)", read("scripts/dotfiles/dotfiles.sh"))
    if not gate:
        raise ValueError(f"{name}: no bundle or gate selects df-{env}")
    return describe(STEP_FLAGS[gate.group(1)], name)[1], systems


def section_files():
    rows = []
    for name in mapping_files():
        condition, systems = mapping_condition(name)
        for target, entry in toml(name).get("dotfiles", {}).items():
            rows.append((code(target), code(entry["source"]), entry["mode"], condition, systems,
                         f"[{code(name)}](./{name})"))
    rows.sort(key=lambda r: r[0].lower())
    return table(["Path", "Source", "Mode", "Selected by", "OS", "Mapping"], rows)


def section_recipes():
    rows, comment = [], None
    for line in read("Justfile").splitlines():
        if line.startswith("# "):
            comment = line[2:]
            continue
        recipe = re.match(r"^([a-z][a-z0-9-]*)([^:=]*):(?!=)", line)
        if recipe:
            if comment is None and recipe.group(1) != "default":
                raise ValueError(f"Justfile recipe {recipe.group(1)} has no description comment")
            if comment:
                args = recipe.group(2).strip()
                rows.append((code("just " + recipe.group(1)), code(args) if args else "", comment))
        comment = None
    rows.sort(key=lambda r: r[0].strip("`"))
    return table(["Recipe", "Arguments", "What it does"], rows)


def section_update():
    block = re.search(r"^# Components:\n(.*?)^#\n", read("scripts/dotfiles/update.sh"), re.S | re.M).group(1)
    rows = []
    for line in block.splitlines():
        name, about = re.match(r"#\s+(\S+)\s+(.*)$", line).groups()
        rows.append((code("just update" + ("" if name == "all" else " " + name)), about))
    rows.sort(key=lambda r: r[0] != code("just update"))
    return table(["Command", "Updates"], rows)


SECTIONS = {
    "profiles": section_profiles,
    "setup": section_setup,
    "tools": section_tools,
    "linux-packages": section_linux_packages,
    "apps": section_apps,
    "vscode": section_vscode,
    "plugins": section_plugins,
    "mcp": section_mcp,
    "skills": section_skills,
    "agent-homes": section_agent_homes,
    "files": section_files,
    "recipes": section_recipes,
    "update": section_update,
}


def render(text):
    found = MARKER.findall(text)
    missing = sorted(set(SECTIONS) - set(found))
    unknown = sorted(set(found) - set(SECTIONS))
    if missing or unknown:
        raise ValueError(f"README markers: missing {missing}, unknown {unknown}")

    def replace(match):
        name = match.group(1)
        return f"<!-- inventory:{name}:start -->\n{SECTIONS[name]()}\n<!-- inventory:{name}:end -->"
    return MARKER.sub(replace, text)


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--check", action="store_true", help="exit 1 with a diff when README.md is stale")
    args = parser.parse_args(argv)
    current = README.read_text()
    updated = render(current)
    if updated == current:
        return 0
    if args.check:
        sys.stdout.writelines(difflib.unified_diff(current.splitlines(True), updated.splitlines(True),
                                                   "README.md", "README.md (rendered)"))
        print("README.md inventory is stale; run: just readme", file=sys.stderr)
        return 1
    README.write_text(updated)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as exc:
        sys.exit(f"readme-inventory: {exc}")
