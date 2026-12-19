# AGENTS.md

## Repository Context

- This repository stores jkomyno's personal dotfiles and local agent assets.
- Dotfiles are managed through mise `[dotfiles]`; edit files under `target/home` in this checkout rather than deployed files in `$HOME`.
- Supported targets are Apple Silicon macOS, Debian 12, and Ubuntu 24.04. Linux supports x64 and arm64.

## Where to Look

- `README.md` explains the intended dotfiles layout and setup assumptions.
- Agent skills come from the `vendor/skills` submodule (public jkomyno/skills) and the optional `vendor/skills-private` overlay. `scripts/dotfiles/claude-skill-links.sh` composes them into `~/.agents/skills` and `~/.claude/skills`. Edit skills in those repositories, never here or in `$HOME`.
- `scripts/dotfiles/private.sh` (`just private`, the `install:common:private` setup step) checks out the optional private submodules only when GitHub serves them without a prompt, and skips them otherwise, so the repository works without access to them.
- `scripts/dotfiles/agent-skills.json` maps each bundle to the niche skills it composes even when their CLI is not on `PATH`. Its `excludedSkills` and `excludedNicheClis` keys drop skills from every composed view.
- `scripts/dotfiles/compose-skills.py` wraps the corpus composer and applies those exclusions; `agent-profile.py` calls it.
- `scripts/dotfiles/contexts.py` owns work contexts and resolves their files for every caller: `DOTFILES_CONTEXTS_FILE` alone when set, else `vendor/dotfiles-private/contexts.toml` (private jkomyno/dotfiles-private, which follows its `origin/main`) plus the machine-local `~/.config/dotfiles/contexts.toml`, whose tables replace same-named private ones. Never track contexts here. Checks pin `DOTFILES_CONTEXTS_FILE` to their temporary home. Use the placeholder `acme` in docs, tests and examples; never write a real employer or client name.
- `target/home/.local/bin/pstack-skill` loads the pinned pstack collection on demand; the corpus's explicit-only `pstack`, `bro`, and `potetomode` skills call it. Both ship in every profile: the command is mapped in `mise.toml` and the skills sit in the `essentials` bundle.
- `scripts/dotfiles/update.sh` (`just update`) is the single interface for updating every managed layer.

## Tool Ownership

- Put language runtimes and CLI developer tools in the bundle fragments included by `target/home/.config/mise/config.toml`.
- `mise.toml` contains shared mappings. `mise.macos.toml` and `mise.linux.toml` contain platform-specific mappings. Optional mappings belong in `mise.df-<bundle>[-<os>].toml`.
- Declare Linux-only mise tools in `config.linux.toml` or its bundle-specific includes.
- Put GUI apps and fonts in `install/macos/common/nanobrew-casks.Brewfile`.
- Keep `install/macos/common/nanobrew-formulae.Brewfile` empty unless a required package has no practical mise backend.
- Do not duplicate a CLI between mise and nanobrew.
- Declare Claude Code marketplaces and plugins in `scripts/dotfiles/agent-plugins.json`; keep `settings.json` `enabledPlugins` ids in sync with it.
- Declare VS Code extensions in the `DEFAULT_VSCODE_EXTENSIONS` list in `install/common/vscode-extensions.sh`.

## Working Rules

- Keep changes small and scoped to the user's request.
- Work only on `main`. Never create a branch, worktree or PR for this repository, even when a task asks to work locally first. Verify local and remote `main` after a push.
- Do not add secrets, tokens, private machine state, or unrelated local artifacts.
- Use `rg` for repository search.
- Before finishing, run `git status --short`.
