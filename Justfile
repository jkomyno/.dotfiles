set shell := ["env", "LC_ALL=C", "LANG=C", "bash", "-euo", "pipefail", "-c"]

default:
    @just --list

# Run non-mutating repository, package, and toolchain diagnostics.
doctor:
    @scripts/dotfiles/doctor.sh

# Show source git status.
status:
    @git status --short

# Inventory home configuration coverage without exporting configuration values.
audit-home *args:
    @python3 scripts/dotfiles/audit-home.py {{args}}

# Preview obsolete managed tool versions. Pass --apply to remove them.
prune-tools *args:
    @bash scripts/dotfiles/prune-tools.sh {{args}}

# Show a mise bootstrap dotfiles dry-run against the current HOME.
diff:
    @scripts/dotfiles/dotfiles.sh apply --dry-run

# Validate and report macOS package bundle ownership.
packages:
    @scripts/dotfiles/packages.sh

# Check third-party mise versions and lockfile refreshes without writing.
versions:
    @scripts/dotfiles/versions.sh --check

# Upgrade matching third-party mise versions and refresh target/home/.config/mise/mise.lock.
versions-update:
    @scripts/dotfiles/versions.sh --write

# Update every managed layer, or one component: just update [all|mise|casks|formulae|plugins|vscode|skills|codex|pi|self]
update *args:
    @scripts/dotfiles/update.sh {{args}}

# Non-mutating preview of what `just update` would change. Accepts the same components.
update-check *args:
    @scripts/dotfiles/update.sh --check {{args}}

# Register managed coding-agent marketplaces and install enabled plugins (idempotent).
plugins-install:
    @bash install/common/agents.sh

# Report configured vs installed coding-agent plugins without changing anything.
plugins-check:
    @bash install/common/agents.sh --check

# Grant the current user passwordless sudo (opt-in; needs your password once). Undo: add --remove.
nopasswd-sudo *args:
    @bash install/macos/common/sudoers-nopasswd.sh {{args}}

# Install the tailscaled system daemon and guide joining the tailnet (also part of staged setup).
tailscale *args:
    @bash install/macos/common/tailscale.sh {{args}}

# Enable native mac-to-mac Screen Sharing (opt-in; needs sudo). Status: --check. Undo: --remove.
screen-sharing *args:
    @bash install/macos/common/screen-sharing.sh {{args}}

# Keep ~/work and the pnpm store out of Spotlight (needs sudo). Status: --check. Undo: --remove.
spotlight *args:
    @bash install/macos/common/spotlight.sh {{args}}

# Manage periodic Rust target cleanup. Preview: just rust-cache --dry-run. Run now: --run.
rust-cache *args:
    @bash install/common/rust-cache.sh {{args}}

# Validate Linux user-service units and lifecycle handling without changing the real manager.
services-check:
    @scripts/dotfiles/services-check.sh

# Apply machine-local work contexts, or: just context [which [PATH] | worktree-root [PATH] | homes | add NAME ROOT | --plan | --check]
context *args:
    @cd {{quote(invocation_directory())}} && python3 -Bs {{quote(justfile_directory())}}/scripts/dotfiles/contexts.py {{args}}

# Authenticate gh, codex, and claude (interactive; skips anything already logged in).
auth:
    @scripts/dotfiles/auth.sh

# Report gh/codex/claude authentication status without launching any login flow.
auth-check:
    @scripts/dotfiles/auth.sh --check

# Adversarially review the current branch with Codex (review-only). Override base: just codex-review main
codex-review base="main":
    @scripts/dotfiles/codex-review-loop.sh --base "{{base}}"

# Check out the private skills and work contexts when GitHub access allows it, then apply contexts and recompose the skill views.
private:
    @bash scripts/dotfiles/private.sh
    @python3 -Bs scripts/dotfiles/contexts.py
    @bash scripts/dotfiles/claude-skill-links.sh

alias skills-private := private

# Benchmark interactive shell startup. Override with: just benchmark-shell zsh 20
benchmark-shell shell="zsh" runs="10":
    @scripts/dotfiles/benchmark-shell.sh --shell "{{shell}}" --runs "{{runs}}"

# Render the generated README tables. Report drift without writing: just readme --check
readme *args:
    @python3 -B scripts/dotfiles/readme-inventory.py {{args}}

# Validate the active mise dotfiles profile against a temporary HOME.
dotfiles-check:
    @scripts/dotfiles/mise-dotfiles-check.sh

# Validate mise task wrappers without running installers.
tasks-check:
    @scripts/dotfiles/mise-tasks-check.sh

# Answer the setup questions again (profile, bundles, work contexts), then run the staged setup.
configure *args:
    @scripts/dotfiles/mise-setup-staged.sh --configure {{args}}

# Print the staged mise setup order without running installers.
setup-plan *args:
    @scripts/dotfiles/mise-setup-staged.sh --plan {{args}}

# Run the safe staged setup subset against a temporary HOME.
setup-smoke:
    @scripts/dotfiles/mise-setup-staged-smoke.sh

# Validate generated Git SSH signing config in temporary homes.
git-signing-check:
    @scripts/dotfiles/git-signing-check.sh

# Exercise git wt worktree placement, removal, adoption and Claude hooks in temporary homes.
git-wt-check:
    @scripts/dotfiles/git-wt-check.sh
