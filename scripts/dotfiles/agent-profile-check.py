#!/usr/bin/env python3
"""Check profile-to-profile agent migration with existing host-owned state."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent


def write(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content)


def check(home):
    aws = home / "bin/aws"
    write(aws, "#!/bin/sh\nexit 0\n")
    aws.chmod(0o755)

    def run(profile, *options, ok=True):
        env = dict(os.environ, HOME=str(home), DOTFILES_SELECTION=profile, DOTFILES_SKILLS_OVERLAY="")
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
    # postgres-drizzle comes from the web bundle; drizzle-kit is not expected on PATH.
    assert {"build", "review", "write", "postgres-drizzle"} <= full, full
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
    assert (shared / "postgres-drizzle/SKILL.md").is_file() and not (shared / "postgres-drizzle").is_symlink()
    assert (home / ".claude/skills/review/SKILL.md").is_file()
    assert "[mcp_servers.lean-lsp]" in codex.read_text()
    switch = run("essentials", "--plan").stderr
    assert "compose ~/.agents/skills" in switch
    assert (shared / "postgres-drizzle").is_dir()
    run("essentials")
    run("essentials", "--check")
    assert not (shared / "postgres-drizzle").exists() and not (home / ".claude/skills/postgres-drizzle").exists()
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
    assert settings["enabledPlugins"]["interface-design@interface-design"] is False  # web bundle only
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
    write(home / ".claude/skills/postgres-drizzle/SKILL.md", "host-owned collision\n")
    before = claude.read_bytes()
    assert "postgres-drizzle" in run("full", ok=False).stderr
    assert claude.read_bytes() == before
    assert (home / ".claude/skills/postgres-drizzle/SKILL.md").read_text() == "host-owned collision\n"


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        check(Path(tmp))
    print("Agent profile migration passed")
