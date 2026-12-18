#!/usr/bin/env python3
"""Check profile-to-profile agent migration with existing host-owned state."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import contexts  # noqa: E402


def write(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content)


def check(home):
    aws = home / "bin/aws"
    write(aws, "#!/bin/sh\nexit 0\n")
    aws.chmod(0o755)

    def run(profile, *options, ok=True):
        env = dict(os.environ, HOME=str(home), DOTFILES_SELECTION=profile, DOTFILES_SKILLS_OVERLAY="",
                   DOTFILES_CONTEXTS_FILE=str(home / ".config/dotfiles/contexts.toml"))
        env["PATH"] = os.pathsep.join((str(aws.parent), env["PATH"]))
        result = subprocess.run(["bash", str(HERE / "claude-skill-links.sh"), *options],
                                capture_output=True, text=True, env=env)
        if (result.returncode == 0) != ok:
            raise AssertionError(result.stderr)
        return result

    shared = home / ".agents/skills"
    claude = home / ".claude/settings.json"
    pi = home / ".pi/agent/settings.json"
    codex = home / ".codex/config.toml"
    private = home / ".pi/agent/models.json"
    full = set(run("full", "--list").stdout.splitlines())
    # modal-serverless-gpu comes from the machine-learning bundle; modal is not expected on PATH.
    assert {"build", "review", "write", "modal-serverless-gpu"} <= full, full
    assert not any(name.startswith("aws-") for name in full)
    retired_skills = ["amazon-bedrock", "aws-compute", "skill-corpus", "author-skill", "ingest-skill", "retune"]
    assert "ml" in full and not (set(retired_skills) & full)
    for view in (shared, home / ".claude/skills"):
        write(view / ".skills-compose.json", json.dumps({"skills": retired_skills}))
        for name in retired_skills:
            write(view / name / "SKILL.md", name)
    write(shared / "local/SKILL.md", "local skill\n")
    retired = {"hooks": [{"type": "command", "command": "~/.claude/skills/impeccable/scripts/impeccable hook"}]}
    write(claude, json.dumps({"model": "host", "enabledPlugins": {"local@host": True},
                              "skillOverrides": {"host-skill": "name-only", "rmc-call-graph": "on"},
                              "hooks": {"Stop": [{"hooks": [{"type": "command", "command": "host-hook"}]}, retired],
                                        "SessionStart": [retired]},
                              "description": "Impeccable design detector: immediate-tier checks after Edit/Write "
                                             "on UI files, full-rule deep pass on Stop."}))
    write(pi, '{"defaultProvider":"host","packages":["npm:host-extension"]}')
    write(private, '{"providers":{"openrouter":{"apiKey":"fixture-provider"}}}')
    project = '[projects."/host/project"]\ntrust_level = "trusted"\n'
    write(codex, 'model = "host"\n' + project + '\n[mcp_servers.host]\nurl = "http://localhost"\n')
    run("full")
    run("full", "--check")
    for view in (shared, home / ".claude/skills"):
        assert all(not (view / name).exists() for name in retired_skills)
    assert (shared / "modal-serverless-gpu/SKILL.md").is_file() and not (shared / "modal-serverless-gpu").is_symlink()
    assert (home / ".claude/skills/review/SKILL.md").is_file()
    assert "[mcp_servers.lean-lsp]" in codex.read_text()
    switch = run("essentials", "--plan").stderr
    # Skills now compose identically across profiles; only settings change here.
    assert "~/.claude/settings.json" in switch
    assert (shared / "modal-serverless-gpu").is_dir()
    run("essentials")
    run("essentials", "--check")
    # Niche skills compose identically across profiles now; only settings change.
    assert (shared / "modal-serverless-gpu").is_dir()
    assert all((shared / name / "SKILL.md").is_file() for name in ("pstack", "bro", "potetomode"))
    assert (shared / "review/SKILL.md").is_file()
    assert (shared / "local/SKILL.md").read_text() == "local skill\n"
    assert project in codex.read_text() and "[mcp_servers.host]" in codex.read_text()
    assert "[mcp_servers.lean-lsp]" not in codex.read_text()
    settings = json.loads(claude.read_text())
    assert settings["model"] == "host" and settings["enabledPlugins"]["local@host"]
    assert settings["skillOverrides"]["host-skill"] == "name-only"
    assert settings["skillOverrides"]["rmc-call-graph"] == "on"
    assert settings["skillOverrides"]["rmc-find-symbol"] == "user-invocable-only"
    assert "host-hook" in json.dumps(settings["hooks"])
    assert "impeccable" not in json.dumps(settings) and "SessionStart" not in settings["hooks"]
    assert settings["enabledPlugins"]["frontend-design@claude-plugins-official"] is False  # web bundle only
    assert json.loads(pi.read_text())["defaultProvider"] == "host"
    assert "npm:host-extension" in json.loads(pi.read_text())["packages"]
    assert json.loads(private.read_text())["providers"]["openrouter"]["apiKey"] == "fixture-provider"
    before_pi = pi.read_text()
    settings = json.loads(before_pi)
    settings["packages"].append({"source": "npm:pi-web-access", "extensions": ["*"]})
    write(pi, json.dumps(settings))
    assert "customized Pi package" in run("essentials", ok=False).stderr
    assert json.loads(pi.read_text()) == settings
    write(pi, before_pi)
    manifest_path = home / ".claude/skills/.skills-compose.json"
    manifest = json.loads(manifest_path.read_text())
    manifest["skills"] = [name for name in manifest["skills"] if name != "review"]
    manifest_path.write_text(json.dumps(manifest))
    write(home / ".claude/skills/review/SKILL.md", "host-owned collision\n")
    before = claude.read_bytes()
    assert "review" in run("full", ok=False).stderr
    assert claude.read_bytes() == before
    assert (home / ".claude/skills/review/SKILL.md").read_text() == "host-owned collision\n"


def isolated(home, **extra):
    """An environment whose HOME, XDG state (mise trust included) and contexts file live under HOME."""
    env = {k: v for k, v in os.environ.items()
           if k not in ("CLAUDE_CONFIG_DIR", "CODEX_HOME", "DOTFILES_CONTEXT", "GIT_CONFIG_GLOBAL")}
    env.update(HOME=str(home), XDG_CONFIG_HOME=str(home / ".config"), XDG_STATE_HOME=str(home / ".local/state"),
               XDG_DATA_HOME=str(home / ".local/share"), XDG_CACHE_HOME=str(home / ".cache"),
               GIT_CONFIG_NOSYSTEM="1", DOTFILES_CONTEXTS_FILE=str(home / ".config/dotfiles/contexts.toml"), **extra)
    return env


def rejects(home, text):
    try:
        contexts.parse(contexts.tomllib.loads(text), home)
    except ValueError as exc:
        return str(exc)
    raise AssertionError(f"accepted invalid contexts: {text}")


def check_resolver(home):
    work = home / "work"
    loaded = contexts.parse(contexts.tomllib.loads(
        '[contexts.acme]\nroot = "~/work/acme"\nbundles = ["web"]\n'
        '[contexts.beta]\nroot = "~/work/beta"\n'), home, ["essentials", "go"])
    names = lambda path: contexts.resolve(loaded, path).name
    (work / "acme/team/repo/src").mkdir(parents=True)
    (work / "acme2/repo").mkdir(parents=True)
    (home / "link").symlink_to(work / "acme/team")
    assert names(work / "acme") == "acme"
    assert names(work / "acme/team/repo/src") == "acme"
    assert names(work / "acme2/repo") == "personal", "a sibling sharing the prefix is not inside the root"
    assert names(home / "link/repo") == "acme", "a symlinked path resolves through its target"
    assert names(work / "beta/not-yet-created") == "beta"
    assert names(home) == "personal"
    personal, acme = loaded[0], loaded[1]
    assert personal.bundles == ("essentials", "go") and acme.bundles == ("essentials", "web")
    assert acme.claude_home == home / ".claude-acme" and acme.codex_home == home / ".codex-acme"
    assert personal.worktrees == home / ".worktrees" and acme.worktrees == work / "acme/.worktrees"
    placed = contexts.parse(contexts.tomllib.loads(
        '[contexts.a]\nroot = "~/a"\nworktrees = "trees/x"\ngit_config = ["~/g1", "/g2"]\n'
        '[contexts.b]\nroot = "~/b"\nworktrees = "~/fast/b"\ngit_config = "~/g3"\n'), home)
    assert placed[1].worktrees == home / "a/trees/x" and placed[2].worktrees == home / "fast/b"
    assert placed[1].git_config == (home / "g1", Path("/g2")) and placed[2].git_config == (home / "g3",)
    assert "inside root" in rejects(home, '[contexts.a]\nroot = "~/a"\nworktrees = "../elsewhere"\n')
    assert "inside root" in rejects(home, '[contexts.a]\nroot = "~/a"\nworktrees = "."\n')
    assert "list of paths" in rejects(home, '[contexts.a]\nroot = "~/a"\ngit_config = []\n')
    assert "plain path" in rejects(home, '[contexts.a]\nroot = "~/a"\ngit_config = ["~/g", 1]\n')
    assert "contains or equals" in rejects(home, '[contexts.a]\nroot = "~/w"\n[contexts.b]\nroot = "~/w/b"\n')
    assert "contains or equals" in rejects(home, '[contexts.a]\nroot = "~/w"\n[contexts.b]\nroot = "~/w/"\n')
    assert "contains HOME" in rejects(home, f'[contexts.a]\nroot = "{home.parent}"\n')
    assert "invalid context name" in rejects(home, '[contexts.personal]\nroot = "~/p"\n')
    assert "invalid context name" in rejects(home, '[contexts.Acme]\nroot = "~/p"\n')
    assert "absolute" in rejects(home, '[contexts.a]\nroot = "work/a"\n')
    assert "root is required" in rejects(home, '[contexts.a]\nbundles = []\n')
    assert "unknown keys" in rejects(home, '[contexts.a]\nroot = "~/a"\nemail = "x@y"\n')
    assert "unknown bundles" in rejects(home, '[contexts.a]\nroot = "~/a"\nbundles = ["games"]\n')


def check_context_files(home):
    mise = shutil.which("mise")
    assert mise, "mise is required to check context trust"
    script = HERE / "contexts.py"
    env = isolated(home)
    git_config = home / ".config/git/config"
    git_config.parent.mkdir(parents=True)
    shutil.copy(HERE.parents[1] / "target/home/.config/git/config", git_config)
    (git_config.parent / "config.local").write_text("[user]\n\temail = me@personal.example\n")

    def run(*args, ok=True, cwd=None):
        result = subprocess.run([sys.executable, "-B", str(script), *args], capture_output=True,
                                text=True, env=env, cwd=cwd)
        if (result.returncode == 0) != ok:
            raise AssertionError(result.stderr)
        return result

    assert "mkdir ~/.worktrees" in run("--check", ok=False).stderr
    run()
    run("--check")
    assert (home / ".worktrees").is_dir(), "the personal worktree root exists after apply"
    assert not (home / ".config/dotfiles/contexts.state.json").exists(), "no contexts file writes no files"
    run("add", "acme", "~/work/acme", "--git-email", "me@acme.example", "--bundle", "web")
    signing = home / ".config/git/config-acme-signing"
    signing.write_text("[commit]\n\tgpgSign = true\n")
    with (home / ".config/dotfiles/contexts.toml").open("a") as handle:
        handle.write('git_config = ["~/.config/git/config-acme-signing"]\n')
    assert "already exists" in run("add", "acme", "~/work/other", ok=False).stderr
    assert "contains or equals" in run("add", "nested", "~/work/acme/team", ok=False).stderr
    assert run("--check", ok=False).stderr
    run()
    run("--check")
    assert (home / ".claude-acme").is_dir() and (home / ".codex-acme").is_dir()
    acme = home / "work/acme"
    assert (acme / ".worktrees").is_dir(), "apply creates the context's worktree root"
    conf = acme / ".config/mise/conf.d/dotfiles-context.toml"
    assert conf.read_text().startswith(contexts.HEADER)
    repo = acme / "team/repo"
    sibling = home / "work/acme2/repo"
    for path in (repo, sibling):
        path.mkdir(parents=True)
        subprocess.run(["git", "init", "-q", str(path)], check=True, env=env)

    def email(path):
        return subprocess.run(["git", "-C", str(path), "config", "user.email"], capture_output=True,
                              text=True, env=env).stdout.strip()

    def mise_env(path):
        return subprocess.run([mise, "env"], cwd=path, capture_output=True, text=True, env=env).stdout

    assert email(repo) == "me@acme.example", "the context identity wins over config.local"
    assert email(sibling) == "me@personal.example"
    signs = lambda path: subprocess.run(["git", "-C", str(path), "config", "commit.gpgSign"], capture_output=True,
                                        text=True, env=env).stdout.strip()
    assert signs(repo) == "true" and signs(sibling) == "", "each listed git_config applies inside the root only"
    assert f"CLAUDE_CONFIG_DIR={home}/.claude-acme" in mise_env(repo)
    assert "DOTFILES_CONTEXT=acme" in mise_env(repo) and "DOTFILES_CONTEXT" not in mise_env(sibling)
    assert run("which", cwd=repo).stdout.splitlines()[0] == "context\tacme"
    assert f"worktrees\t{acme}/.worktrees" in run("which", cwd=repo).stdout.splitlines()
    assert run("worktree-root", str(repo)).stdout == f"{acme}/.worktrees\n"
    assert run("worktree-root", str(sibling)).stdout == f"{home}/.worktrees\n"
    assert [line.split("\t")[0] for line in run("homes").stdout.splitlines()] == ["personal", "acme"]

    identity = home / ".config/git/contexts.d/acme"
    identity.write_text("[user]\n\temail = hand-edited@acme.example\n")
    assert "without the dotfiles header" in run(ok=False).stderr
    assert identity.read_text() == "[user]\n\temail = hand-edited@acme.example\n"
    identity.unlink()
    run()
    (home / ".config/dotfiles/contexts.toml").unlink()
    run()
    run("--check")
    assert not conf.exists() and not identity.exists()
    assert not (home / ".config/git/contexts.gitconfig").exists()
    assert not (home / ".config/dotfiles/contexts.state.json").exists()
    assert repo.is_dir(), "removing a context keeps its folder"


def check_context_sources(tmp):
    """DOTFILES_CONTEXTS_FILE is read alone; otherwise the local file adds to the private checkout and wins by name."""
    repo, home = tmp / "repo", tmp / "home"
    for relative in ("scripts/dotfiles/contexts.py", "scripts/dotfiles/configure.sh",
                     "target/home/.config/mise/dotfiles-profile.sh"):
        write(repo / relative, (HERE.parents[1] / relative).read_text())
    env = {k: v for k, v in isolated(home).items() if k != "DOTFILES_CONTEXTS_FILE"}
    local, private, chosen = (home / ".config/dotfiles/contexts.toml",
                              repo / "vendor/dotfiles-private/contexts.toml", tmp / "chosen.toml")

    def run(*args, **extra):
        result = subprocess.run([sys.executable, "-B", str(repo / "scripts/dotfiles/contexts.py"), *args],
                                capture_output=True, text=True, env=dict(env, **extra))
        assert result.returncode == 0, result.stderr
        return result

    def source(**extra):
        fields = dict(line.split("\t") for line in run("source", **extra).stdout.splitlines())
        picker = subprocess.run(["bash", "-c", 'source "$1"; configure_contexts_file', "-",
                                 str(repo / "scripts/dotfiles/configure.sh")],
                                capture_output=True, text=True, env=dict(env, **extra), check=True)
        assert picker.stdout.strip() == fields["file"], ("the setup picker disagrees", picker.stdout, fields)
        return fields

    def names(**extra):
        return [line.split("\t")[0] for line in run("homes", **extra).stdout.splitlines()]

    assert source() == {"file": str(local), "kind": "local"}
    write(local, '[contexts.acme]\nroot = "~/work/acme"\n')
    assert names() == ["personal", "acme"]
    write(private, '[contexts.beta]\nroot = "~/work/beta"\n')
    assert source() == {"file": str(private), "kind": "private", "overlay": str(local)}
    assert names() == ["personal", "acme", "beta"], "the local file adds to the private checkout"
    assert run("which", str(home / "work/beta/repo")).stdout.splitlines()[-1] == f"source\t{private}"
    planned = run("--plan").stderr
    assert "(private)" in planned and "also ~/.config/dotfiles/contexts.toml" in planned, planned
    write(local, '[contexts.acme]\nroot = "~/work/acme"\n\n[contexts.beta]\nroot = "~/work/beta-local"\n')
    assert run("which", str(home / "work/beta-local/repo")).stdout.splitlines()[0] == "context\tbeta", \
        "a local table replaces the private one with the same name"
    assert run("which", str(home / "work/beta/repo")).stdout.splitlines()[0] == "context\tpersonal"
    added = run("add", "gamma", "~/work/gamma").stderr
    assert f"git -C {private.parent} push origin HEAD:main" in added, added
    assert "[contexts.gamma]" in private.read_text() and "gamma" not in local.read_text()
    answers = tmp / "answers"
    answers.write_text("y\ndelta\n\n\nn\n")
    picked = subprocess.run(["bash", "-c", 'source "$1"; exec 8<"$2"; configure_contexts && configure_commit',
                             "-", str(repo / "scripts/dotfiles/configure.sh"), str(answers)],
                            capture_output=True, text=True, env=dict(env, DOTFILES_CONFIGURE_INPUT=str(answers)))
    assert picked.returncode == 0, picked.stderr
    assert "[contexts.delta]" in private.read_text() and "push origin HEAD:main" in picked.stderr, picked.stderr
    write(chosen, '[contexts.zeta]\nroot = "~/work/zeta"\n')
    assert source(DOTFILES_CONTEXTS_FILE=str(chosen)) == {"file": str(chosen), "kind": "env"}
    assert names(DOTFILES_CONTEXTS_FILE=str(chosen)) == ["personal", "zeta"]
    private.unlink()
    assert source() == {"file": str(local), "kind": "local"} and names() == ["personal", "acme", "beta"]


def corpus_path_dirs():
    """A PATH holding Python 3.11+ for the corpus but no niche skill CLIs."""
    found = sys.executable if sys.version_info >= (3, 11) else next(
        filter(None, (shutil.which(f"python3.{minor}") for minor in range(15, 10, -1))), None)
    assert found, "the corpus needs Python 3.11 or newer on PATH"
    return [str(Path(found).parent), str(Path(sys.executable).parent), "/usr/bin", "/bin"]


def check_context_views(home):
    root = HERE.parents[1] / "target/home"
    # Every claimed skill's CLI is on PATH, so only bundles and context skills can keep it out.
    clis = home / "bin"
    for name in ("lake", "pstack-skill", "modal", "wrangler", "agent-browser"):
        write(clis / name, "#!/bin/sh\nexit 0\n")
        (clis / name).chmod(0o755)
    env = isolated(home, DOTFILES_SELECTION="work system-engineering", DOTFILES_SKILLS_OVERLAY="",
                   PATH=os.pathsep.join([str(clis), *corpus_path_dirs()]))

    def run(*options):
        result = subprocess.run(["bash", str(HERE / "claude-skill-links.sh"), *options],
                                capture_output=True, text=True, env=env)
        assert result.returncode == 0, result.stderr
        return result.stdout

    def hidden(codex_home):
        config = contexts.tomllib.loads((codex_home / "config.toml").read_text())
        return {entry["path"] for entry in config.get("skills", {}).get("config", []) if entry["enabled"] is False}

    shared = home / ".agents/skills"
    path = lambda name: str(shared / name / "SKILL.md")
    personal_only = {"lean4", "proof-skills"}
    every_context = {"pstack", "bro", "potetomode"}
    acme_only = {"modal-serverless-gpu", "wrangler", "markdown-linter-fixer"}
    unclaimed = "agent-browser"
    host_entry = '[[skills.config]]\npath = "' + path("review") + '"\nenabled = false\n'
    (home / ".codex").mkdir()
    (home / ".codex/config.toml").write_text('model = "host"\n\n' + host_entry)
    (home / ".config/dotfiles").mkdir(parents=True)
    contexts_toml = home / ".config/dotfiles/contexts.toml"
    contexts_toml.write_text('[contexts.acme]\nroot = "~/work/acme"\nbundles = ["machine-learning"]\n'
                             'skills = ["wrangler", "markdown-*"]\n')
    run()
    run("--check")
    claude, claude_acme = home / ".claude/skills", home / ".claude-acme/skills"
    for name in acme_only:
        assert (claude_acme / name / "SKILL.md").is_file() and not (claude / name).exists(), name
    for name in personal_only:
        assert (claude / name / "SKILL.md").is_file() and not (claude_acme / name).exists(), name
    for name in every_context:
        assert (claude / name / "SKILL.md").is_file() and (claude_acme / name / "SKILL.md").is_file(), name
    assert all((shared / name / "SKILL.md").is_file() for name in personal_only | every_context | acme_only | {unclaimed})
    assert (claude / unclaimed).is_dir() and (claude_acme / unclaimed).is_dir(), "an unclaimed skill follows PATH"
    assert (claude_acme / "review/SKILL.md").is_file(), "core skills compose into every context"
    assert hidden(home / ".codex") == {path(name) for name in acme_only} | {path("review")}
    assert hidden(home / ".codex-acme") == {path(name) for name in personal_only}, "pstack skills stay visible"
    assert host_entry in (home / ".codex/config.toml").read_text()
    assert os.readlink(home / ".claude-acme/CLAUDE.md") == str(root / ".claude/CLAUDE.md")
    assert os.readlink(home / ".codex-acme/AGENTS.md") == str(root / ".codex/AGENTS.md")
    niche = personal_only | every_context | acme_only | {unclaimed}
    assert set(run("--list", "--context", "acme").split()) & niche == every_context | acme_only | {unclaimed}
    assert set(run("--list").split()) & niche == personal_only | every_context | {unclaimed}
    web_plugin = "frontend-design@claude-plugins-official"
    assert web_plugin in json.loads(run("--plugins"))["plugins"]
    assert web_plugin not in json.loads(run("--plugins", "--context", "acme"))["plugins"]
    assert json.loads((home / ".claude/settings.json").read_text())["enabledPlugins"][web_plugin] is True
    assert web_plugin not in json.loads((home / ".claude-acme/settings.json").read_text())["enabledPlugins"]
    for claude_home in (home / ".claude", home / ".claude-acme"):
        hooks = json.loads((claude_home / "settings.json").read_text())["hooks"]
        for event, action in (("WorktreeCreate", "create"), ("WorktreeRemove", "remove")):
            commands = [hook["command"] for group in hooks[event] for hook in group["hooks"]]
            assert commands == [f'"$HOME/.local/bin/git-wt" claude-hook {action}'], (claude_home, event, commands)

    contexts_toml.unlink()
    run()
    run("--check")
    assert not (shared / "markdown-linter-fixer").exists(), "a removed context's skills leave the union"
    assert all((home / ".claude/skills" / name).is_dir() for name in ("modal-serverless-gpu", "wrangler")), \
        "without work contexts, a skill whose CLI is on PATH composes as before contexts"
    assert hidden(home / ".codex") == {path("review")}, "only the host's own entry remains"
    assert (home / ".claude-acme/settings.json").is_file(), "removing a context keeps its agent home"


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        check_context_views(Path(tmp))
    with tempfile.TemporaryDirectory() as tmp:
        check(Path(tmp))
    with tempfile.TemporaryDirectory() as tmp:
        check_resolver(Path(tmp))
    with tempfile.TemporaryDirectory() as tmp:
        check_context_files(Path(tmp))
    with tempfile.TemporaryDirectory() as tmp:
        check_context_sources(Path(tmp).resolve())
    print("Agent profile migration passed")
