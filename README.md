# jkomyno's dotfiles

[![CI](https://github.com/jkomyno/.dotfiles/actions/workflows/ci.yml/badge.svg)](https://github.com/jkomyno/.dotfiles/actions/workflows/ci.yml)

My ([jkomyno](https://x.com/jkomyno)) personal development environment for Apple Silicon Macs, Debian 12, and Ubuntu 24.04. Linux supports x64 and arm64. `setup.sh` provisions a machine, `just doctor` runs diagnostics, and `just update` updates managed tools and configuration.

Mise manages both the toolchain and dotfiles. Edit files under [`target/home`](./target/home), which mirrors `$HOME`. The [`mise.toml`](./mise.toml) mappings deploy them as symlinks, copies, or templates. Nanobrew manages macOS GUI apps and fonts. Claude Code, Codex, and pi share the instructions and skills under [`target/home/.agents`](./target/home/.agents).

Use `just audit-home` to review home configuration coverage and `just prune-tools`
to preview obsolete managed tool versions. See [local software maintenance](./docs/maintenance.md)
for storage policy, cleanup, and configuration ownership.

## Start Here

On a fresh Apple Silicon Mac, Debian 12 host, or Ubuntu 24.04 host, start with
`curl` and a working CA certificate store. Then run:

```sh
dotfiles_setup="$(curl -fsSL https://raw.githubusercontent.com/jkomyno/.dotfiles/main/setup.sh)" &&
  /bin/bash -c "$dotfiles_setup"
```

That command downloads [`setup.sh`](./setup.sh), creates `~/work/me`, fetches this repository, installs the pinned `mise` binary into `~/.local/bin`, and runs the staged setup. If `git` is unavailable, setup starts from a temporary GitHub archive. On macOS, it installs Xcode Command Line Tools before replacing that archive with a Git checkout. On Linux, it installs the required `apt` packages before the same replacement.

On Linux, install `curl` and `ca-certificates` through `apt` if they are missing. Set up `sudo` for a non-root account before starting. The bootstrap asks for your password when `apt` or the login-shell change needs it. The `full` profile sets zsh as your login shell at `/usr/bin/zsh`.

The repository checkout lands at:

```sh
~/work/me/.dotfiles
```

The mise-managed target-shaped source tree is:

```sh
~/work/me/.dotfiles/target/home
```

To customize the first run, use one of these commands in place of `/bin/bash -c "$dotfiles_setup"` above:

```sh
# Bootstrap a headless work machine with Go.
/bin/bash -c "$dotfiles_setup" -- --profile work --with go

# Do not rename this Mac during bootstrap.
DOTFILES_SKIP_COMPUTER_NAME=1 /bin/bash -c "$dotfiles_setup"

# Use a specific machine name.
DOTFILES_COMPUTER_NAME="Alberto's MacBook Pro" /bin/bash -c "$dotfiles_setup"

# Keep Linux packages or the login shell under machine-local control.
DOTFILES_SKIP_LINUX_PACKAGES=1 /bin/bash -c "$dotfiles_setup"
DOTFILES_SKIP_LOGIN_SHELL=1 /bin/bash -c "$dotfiles_setup"
```

After setup finishes, open a new terminal so the managed shell environment is loaded, then run:

```sh
cd ~/work/me/.dotfiles
just doctor
```

`just doctor` checks the source checkout, staged mise setup, target-shaped dotfiles entries, package ownership, the mise lock refresh path, and whether `gh`, `codex`, and `claude` are authenticated.

Setup signs in to GitHub itself when it runs in a terminal: `gh` prints a one-time code and waits for you to confirm it in the browser. Once signed in, setup uploads this machine's SSH key for authentication and signing, and sets the Git identity from your account when the machine has none. Set `DOTFILES_SKIP_GH_LOGIN=1` to skip the sign-in.

Then sign in to the remaining CLIs (these credentials are never tracked, so setup cannot do it for you):

```sh
just auth
```

This drives the interactive login for `gh`, `codex`, and `claude`, skipping any that are already authenticated. See [Authentication](#authentication) for details.

The Git identity lives in an unmanaged file that the tracked Git config includes. The tracked config carries none, and Git refuses to commit until one is set. To set or change it by hand:

```sh
git config --file ~/.config/git/config.local user.name "Your Name"
git config --file ~/.config/git/config.local user.email "you@example.com"
```

## What Setup Does

The root [`setup.sh`](./setup.sh) is intentionally small:

1. Requires `curl`.
2. On macOS, keeps sudo alive for the first run and optionally sets the computer name.
3. Fetches this repository into `~/work/me/.dotfiles`.
4. Installs or finds the pinned standalone `mise` binary.
5. Runs the staged mise setup order from `scripts/dotfiles/mise-setup-staged.sh`.

The staged setup starts with platform prerequisites, generates an SSH key, applies the platform-specific mise dotfile profile, sets the Linux login shell, installs the complete mise toolchain, starts the paseo user service, and runs the shared Git and agent setup. In the full profile the Git setup signs in to GitHub when a terminal is attached, then sets the Git identity and uploads the SSH key. macOS then completes its existing nanobrew, Tailscale, and defaults work; the nanobrew step runs `sudo nb init` when the `/opt/nb` link that relocated bottles need is missing. Linux skips those macOS-only steps.

On Linux, `apt` owns OS prerequisites such as zsh, system Python 3 for the bootstrap helpers, build libraries, SSH, and `trash-cli`. Mise owns development runtimes and portable CLI tools, including `fish`, `ffmpeg`, and `ttyd`. If you skip the Linux package step, provide its prerequisites yourself. Desktop Linux configuration, GUI application installation, Tailscale provisioning, and package managers other than Debian `apt` are outside this repository's scope.

## Authentication

Setup never stores CLI credentials: `gh` keeps its token in the system keyring, while `codex` and `claude` use browser OAuth tied to a subscription. None of that belongs in a git checkout, so signing in happens on each machine. Setup signs in to `gh` itself when it runs in a terminal (skip with `DOTFILES_SKIP_GH_LOGIN=1`). [`scripts/dotfiles/auth.sh`](./scripts/dotfiles/auth.sh) covers `codex`, `claude`, and a `gh` sign-in that was skipped:

```sh
just auth          # log in to gh, codex, and claude (skips any already authenticated)
just auth-check    # report status only; never launches a login flow
```

`just auth` is idempotent — an already-authenticated tool is left untouched, and a tool not installed yet is skipped. `just doctor` reports the same status as warnings (authentication is a manual step, never a hard failure). Once `gh` is authenticated, re-running the GitHub setup step (`mise run install:common:gh`, part of staged setup) sets the Git identity, uploads your SSH key for authentication and signing, and installs the configured `gh` extensions.

## Remote Machines: TouchID SSH and Passwordless Sudo

Two optional conveniences for driving another Mac (for example over `ssh`):

- **TouchID for SSH.** [Secretive](https://github.com/maxgoedjen/secretive) stores an SSH key in the Secure Enclave and gates every use behind TouchID. Only the `secretive` cask is tracked; the per-host wiring lives in the unmanaged `~/.ssh/config.local` (a global `IdentityAgent` would hijack every host), so a fresh machine is unaffected until you opt a host in. Full walkthrough in [`docs/touchid-ssh.md`](./docs/touchid-ssh.md).
- **Passwordless sudo.** To stop `sudo` prompting on a machine you administer often, [`install/macos/common/sudoers-nopasswd.sh`](./install/macos/common/sudoers-nopasswd.sh) installs a `visudo`-validated `/etc/sudoers.d` drop-in:

  ```sh
  just nopasswd-sudo            # enable for the current user (needs your password once)
  just nopasswd-sudo --check    # report whether it is active
  just nopasswd-sudo --remove   # undo
  ```

  This is a deliberate security trade-off — anyone with a shell as your user then has root without a password — so it is strictly opt-in. It stays a no-op inside staged setup unless `DOTFILES_ENABLE_NOPASSWD_SUDO=1` is set. Note that macOS TouchID (`pam_tid`) cannot authorize `sudo` inside an SSH session, so passwordless sudo — not TouchID — is the way to silence remote sudo prompts.

## Remote Access: Tailscale, Screen Sharing, and Paseo

Three layers for reaching a Mac you drive remotely (the intended combination is Tailscale for private connectivity, then Screen Sharing and Paseo reachable over the tailnet — nothing is exposed publicly):

- **Tailscale (headless daemon).** The `tailscale` Homebrew formula ships `tailscale` and `tailscaled`; it lives in [`nanobrew-formulae.Brewfile`](./install/macos/common/nanobrew-formulae.Brewfile) rather than mise because it needs a root LaunchDaemon, not just a versioned CLI. Staged setup runs [`install/macos/common/tailscale.sh`](./install/macos/common/tailscale.sh), which installs the `tailscaled` system daemon (`install-system-daemon`, needs sudo once) and then guides joining your tailnet. Authentication is interactive by design (browser SSO), so — like `just auth` — it is the one manual step: run `tailscale up` (or set `TAILSCALE_AUTHKEY` to join non-interactively). Re-run any time with `just tailscale`; skip in setup with `DOTFILES_SKIP_TAILSCALE=1`.

  ```sh
  just tailscale        # (re)install the daemon and guide `tailscale up`
  tailscale up          # join the tailnet (opens a browser login URL)
  ```

- **Screen Sharing (native mac-to-mac VNC, opt-in).** [`install/macos/common/screen-sharing.sh`](./install/macos/common/screen-sharing.sh) uses Apple's `kickstart` to activate the Remote Management agent (which serves Screen Sharing) and grant access to all local users, so another Mac connects over `vnc://` and signs in with this machine's account password. It is Apple-to-Apple only — legacy (plaintext) VNC stays disabled. `kickstart` (not a bare `launchctl` load) is required so access is actually configured; enable runs a clean deactivate→activate cycle, which is the headless form of Apple's "disable and re-enable" recovery. Because remote screen access widens the attack surface, it is strictly opt-in and never runs during staged setup:

  ```sh
  just screen-sharing            # enable (needs sudo once)
  just screen-sharing --check    # report whether it is enabled
  just screen-sharing --remove   # disable
  ```

  Then, from another Mac: Finder → Go → Connect to Server → `vnc://<tailscale-ip>` and log in. **macOS 14+ caveat:** the Screen Recording/Control entitlement is TCC-gated and cannot be granted from the CLI — if a client connects but the screen is black or refused, toggle Screen Sharing ON once in System Settings → General → Sharing on the target Mac. That one grant is GUI/MDM-only; everything else the script handles.

- **Paseo (drive local agents from your phone).** [Paseo](https://paseo.sh) runs your local coding agents (Claude Code, Codex, and pi) and lets the phone or web app control them. The CLI is a mise tool (`npm:@getpaseo/cli`). The always-on daemon uses a tracked LaunchAgent on macOS and a systemd user unit on Linux. Both launch it through the explicit `mise exec npm:@getpaseo/cli` backend and bind it to `127.0.0.1:6767` by default.

  ```sh
  just paseo            # start / restart the daemon user service
  just paseo --pair     # print the pairing QR/link for the phone app
  just paseo --status   # show agent + daemon status and the connect URL
  just paseo --remove   # disable the user service
  ```

  Pairing is one-time. Run `just paseo --pair`, then approve the connection. For access from another machine, forward the loopback listener over SSH:

  ```sh
  ssh -N -L 6767:127.0.0.1:6767 <host>
  ```

  Linux hosts can override the listener with an untracked `~/.config/paseo/environment` file containing `PASEO_LISTEN=<address>:6767`. Keep the loopback default unless you explicitly need a network listener.

## Always-on Background Services

A few tools need a long-lived process that survives logout and reboot. On macOS, the repository uses launchd. On Linux, it uses systemd user services with lingering. Each service definition is tracked, and the same `just` command manages it on both platforms.

| Service | Kind | Started at setup by | Manage | Bound to |
| --- | --- | --- | --- | --- |
| **tailscaled** | system LaunchDaemon (root) | `install:macos:tailscale` | `just tailscale` | tailnet |
| **paseo** | user LaunchAgent / systemd user unit | `install:common:paseo` | `just paseo` | `127.0.0.1:6767` |
| **Rust cache maintenance** | scheduled user job | `install:common:rust-cache` | `just rust-cache` | managed mbx cache |

- **tailscaled** is a root system daemon installed by Homebrew (`tailscaled install-system-daemon`); it needs sudo once and is not a mise tool. See [Remote Access](#remote-access-tailscale-screen-sharing-and-paseo).
- **paseo** uses [`sh.paseo.daemon.plist`](./target/home/Library/LaunchAgents/sh.paseo.daemon.plist) on macOS and [`paseo.service`](./target/home/.config/systemd/user/paseo-mise.service) on Linux. See [Remote Access](#remote-access-tailscale-screen-sharing-and-paseo).
- **Rust cache maintenance** uses Mr Boxington (`mbx`) to share compilations and manage workspace `target` symlinks. It collects inactive build data by age, storage budget, and free disk space. A daily native trigger also runs `mbx gc` between builds. Inspect usage with `mise exec -- mbx cache stats` and policy with `mise exec -- mbx settings ls`; preview collection before changing budgets. Never delete a managed `target` directly or run `cargo clean`; use `mbx clean` for one workspace. macOS uses [`com.jkomyno.rust-cache-maintenance.plist`](./target/home/Library/LaunchAgents/com.jkomyno.rust-cache-maintenance.plist); Linux uses [`rust-cache-maintenance.timer`](./target/home/.config/systemd/user/rust-cache-maintenance.timer).

  ```sh
  just rust-cache --dry-run   # preview eligible Cargo targets
  just rust-cache --run       # clean eligible targets now
  just rust-cache --status    # report scheduler state
  just rust-cache --remove    # disable scheduled cleanup
  ```

On macOS, the template-mode plists use `RunAtLoad`; daemon jobs also use `KeepAlive`. They require an active desktop login before they can be bootstrapped from SSH. On Linux, daemon units use `Restart=on-failure`, while scheduled work uses a persistent user timer. Setup enables systemd lingering so both survive logout. If lingering can't be enabled automatically, setup prints the exact `sudo loginctl enable-linger <name>` command. Containers and minimal hosts without a user systemd manager still receive packages, tools, and dotfiles, but service setup warns and skips.

Inspect Linux logs with:

```sh
journalctl --user -u paseo.service
journalctl --user -u rust-cache-maintenance.service
```

On macOS, logs remain under `~/Library/Logs/`.


## Repository Layout

Shell scripts live in three trees, and each tree has one job:

- [`install/`](./install) holds first-run provisioning scripts and package bundles. Scripts can be invoked directly, though some require tools installed by earlier setup steps.
- [`tasks/`](./tasks) holds thin [mise task](https://mise.jdx.dev/tasks/) wrappers, a few lines each, that `exec` into `install/` or `scripts/dotfiles/`. They exist only to give scripts stable task names (`install:common:git`, `setup:staged`), declared dependencies, and a place in the staged setup order. No logic lives here.
- [`scripts/dotfiles/`](./scripts/dotfiles) holds repeatable maintenance and diagnostics (`doctor.sh`, `update.sh`, `versions.sh`), each exposed as a `Justfile` recipe. These run for the life of the machine, not just at first setup.

## Tool Ownership

[`target/home/.config/mise/config.toml`](./target/home/.config/mise/config.toml) is the shared source of truth for language runtimes and command-line development tools, including the prebuilt Conda ffmpeg package. [`config.linux.toml`](./target/home/.config/mise/config.linux.toml) adds Linux-only fish and ttyd tools. The staged setup uses the profile-aware dotfiles helper to expose the active profile under `~/.config/mise/`.

Git and GitHub configuration lives under [`target/home/.config/git`](./target/home/.config/git) and [`target/home/.config/gh/config.yml`](./target/home/.config/gh/config.yml). GitHub CLI authentication state is intentionally not tracked; `gh` stores tokens in the system credential store and `~/.config/gh/hosts.yml`. The commit identity is not tracked either: the tracked Git config sets `user.useConfigOnly` and includes the unmanaged `~/.config/git/config.local`, which the GitHub setup script fills in from the signed-in account when the machine has no identity. Bootstrap generates an Ed25519 SSH key labelled `user@host` when no keypair exists (override with `SSH_KEY_COMMENT`), and the GitHub setup script uploads the public key for authentication and signing once `gh` is signed in.

[`install/macos/common/nanobrew-casks.Brewfile`](./install/macos/common/nanobrew-casks.Brewfile) owns GUI apps and fonts. [`install/macos/common/nanobrew-formulae.Brewfile`](./install/macos/common/nanobrew-formulae.Brewfile) should stay empty unless a required package has no practical mise backend.

Do not install the same CLI in both mise and nanobrew.

On macOS, mise installs GNU coreutils (`conda:coreutils`) and exposes only `timeout`, preserving the system's other utilities. It works in scripts as `timeout 30s command`; use `timeout -k 5s 30s command` to force termination if the command ignores the initial signal. Linux uses its system GNU `timeout`. The default timeout exit code is 124 (137 if the kill-after signal is needed).

## Agent Configuration

Coding-agent configuration follows a shared-canonical-plus-adapters layout inspired by [shunk031/dotfiles](https://github.com/shunk031/dotfiles):

- [`target/home/.agents`](./target/home/.agents) contains the shared instructions (`AGENTS.md`) and trait seeds. Skills are not vendored here; see [Agent skills](#agent-skills).
- Antigravity CLI (`agy`) and OpenCode (`opencode`) are mise tools. Their global `AGENTS.md` files at `~/.gemini/AGENTS.md` and `~/.config/opencode/AGENTS.md` link to the shared instructions.
- [`target/home/.claude`](./target/home/.claude) supplies the selected fields for Claude Code’s global `settings.json`, plus `CLAUDE.md` (which imports `~/.agents/AGENTS.md`), and hooks. Claude's `~/.claude/skills` remains a real, host-owned directory because plugins and local tools install their own skills there; the composed skills are added beside those entries without replacing them. The plugins that `settings.json` enables are made reproducible by [`install/common/agents.sh`](./install/common/agents.sh), which reads [`scripts/dotfiles/agent-plugins.json`](./scripts/dotfiles/agent-plugins.json) and registers each marketplace and installs each plugin. It runs during staged setup and on `just update plugins`, and skips gracefully when the `claude` CLI is not installed yet.
- [`target/home/.codex`](./target/home/.codex) supplies the initial `~/.codex/config.toml`, reconciles managed MCP servers on later applies, and deploys `AGENTS.md` (which defers to `~/.agents/AGENTS.md`). The Codex CLI itself is provisioned via mise (`npm:@openai/codex`). Codex scans `~/.agents/skills/` natively (its own `~/.codex/skills/` location is deprecated upstream). Codex plugins declared in [`scripts/dotfiles/agent-plugins.json`](./scripts/dotfiles/agent-plugins.json) are also converged by `install/common/agents.sh`.
- [`target/home/.pi`](./target/home/.pi) supplies Pi’s managed package sources and a first-party `subagent` extension (`~/.pi/agent/extensions/subagent`) whose agents are the markdown files in `~/.pi/agent/agents`; mise installs the standalone pi release (`github:earendil-works/pi`), which includes its runtime and works independently of project Node versions. Pi auto-discovers `~/.agents/skills`.

### Agent skills

Every skill comes from two repositories, pinned as submodules:

| Submodule | Repository | Holds |
| --- | --- | --- |
| [`vendor/skills`](./vendor/skills) | [jkomyno/skills](https://github.com/jkomyno/skills), public | All personal skills, plus third-party skills condensed into them or carried as tool-specific `niche/` skills with their attribution |
| `vendor/skills-private` | jkomyno/skills-private, private, optional | Skills that stay private (Composio work skills), layered on the public corpus as an overlay |

Five general-purpose routers are globally available (`build`, `review`, `write`, `think`, and `ml`). Each router loads an atomic skill for the task. `skill-corpus` and its maintenance routes live in the skills checkout. Tool-specific niche skills appear when their CLI is on `PATH` or a selected bundle asks for them in the [niche catalog](./scripts/dotfiles/agent-skills.json). Dotfiles excludes AWS skills and keeps the AWS CLI in the system-engineering bundle. Loaders such as `pstack`, `bro`, `potetomode`, and `lean4` stay explicit-only.

[`scripts/dotfiles/claude-skill-links.sh`](./scripts/dotfiles/claude-skill-links.sh) invokes the corpus composer with the dotfiles selection once per harness. The Codex view goes to `~/.agents/skills`, which Codex, Pi, and OpenCode read. The Claude Code view goes to `~/.claude/skills`. Compose writes copies with each harness's hide flags and addenda applied, records what it wrote in `.skills-compose.json`, and replaces only directories it created. It stops if a host-owned skill has the same name as a corpus skill. The first apply checks out `vendor/skills` if it is missing and removes the per-skill links that the earlier linker created.

| Task | Command |
| --- | --- |
| Use the private overlay on this machine | `just skills-private` |
| Move both submodules to their latest `main` and recompose | `just update skills` (then commit the submodule pointers) |
| Preview drift without changing anything | `just update-check` |
| Compose from a working checkout instead of the submodule | `DOTFILES_SKILLS_SOURCE=~/work/me/skills scripts/dotfiles/claude-skill-links.sh` |

Edit skills in the corpus repositories, never in the composed copies under `$HOME`. Each repository has its own lint, evals, and attribution checks (`mise run check`). To bring in a third-party skill, use the corpus's `add` command, which stages it with its attribution and an overlap report. Plugin-delivered skills stay host-specific.

The [`traits-review`](https://github.com/jkomyno/skills) skill checks history-derived coding preferences in the current agent session, with no separate model API. See [Traits from coding history](./docs/traits.md) for the shared seeds, subscription-based workflow, and review limits.

[pstack](https://github.com/backnotprop/pstack) is available through a small explicit-only loader skill from the corpus: `$pstack how Explain the auth flow` in Codex, `/pstack how Explain the auth flow` in Claude Code, or `/skill:pstack how Explain the auth flow` in pi. With no skill name, it opens pstack's help skill. The `bro` and `potetomode` shortcuts load upstream `bro` and `poteto-mode` directly:

| Agent | Plain-language rewrite | Poteto mode |
| --- | --- | --- |
| Claude Code | `/bro` | `/potetomode <task>` |
| pi | `/bro` or `/skill:bro` | `/potetomode <task>` or `/skill:potetomode <task>` |
| Codex | `$bro` | `$potetomode <task>` |

Codex also lists both shortcuts in `/skills`. Pi's bare slash commands are prompt templates managed individually under `~/.pi/agent/prompts`. Only the three small loaders are discoverable at startup; the 57 upstream skills and their instructions stay outside discovery until requested. All loaders remain explicit-only. The complete collection is downloaded at a pinned revision on first use and cached with its bundled dependencies. Later uses work offline.

The managed `pstack-skill` command can also launch a fresh agent session or print a prompt for an existing chat:

```sh
pstack-skill list                                  # list the available skills
pstack-skill codex how "Explain this project's auth flow"
pstack-skill pi architect "Design the import pipeline"
pstack-skill claude poteto-mode "Implement the requested change"
pstack-skill prompt how "Explain the auth flow"     # paste into an existing chat
pstack-skill path how                              # locate the skill file
```

`just update skills` also reports pstack upstream drift without changing its pin. To accept an update, review the upstream changes and update `REVISION` in [`pstack-skill`](./target/home/.local/bin/pstack-skill). The cached upstream checkout is machine state under `${XDG_CACHE_HOME:-~/.cache}/pstack`, outside this repository; no pstack plugin or rule is enabled globally. Verify the loader command with `bash scripts/dotfiles/pstack-skill-check.sh`.

Only curated configuration is tracked. Runtime state in `~/.claude` (sessions, history, caches, host-specific skills) and `~/.codex` (the `[projects.*]` trust list, `rules/`, sqlite databases) stays unmanaged. Mise only applies explicit entries from [`mise.toml`](./mise.toml) and the active platform profile. Skill directories the corpus did not compose (for example one-off installs by other tooling) are left alone. To take a previously installed skill under management, add it to jkomyno/skills (or skills-private) and remove the local copy.

Per-idea reference corpora (pinned shallow clones of upstream repositories, blog-post snapshots, and agent-written digests) live under `~/.jk/ideas/<name>` and are managed by the `jk-cli` skill. Projects opt in through an `AGENTS.local.md` at the repository root (hidden by the global gitignore and read by every harness via the shared `AGENTS.md`), so reference material never appears in a project's git history. `~/.jk` is machine state owned by the `jk` CLI and is not managed by these dotfiles.

macOS user preferences live in [`install/macos/common/defaults.sh`](./install/macos/common/defaults.sh) and are applied through the staged setup task `install:macos:defaults`. The script handles repeatable user-level defaults by default, including a Dock that shows only running applications; clearing saved Dock pins and sudo-backed power/login settings are explicit opt-ins. Per-device machine identity is set once by [`setup.sh`](./setup.sh), defaulting to `Alberto's MacBook Pro`.

## API Keys and Environment Variables

I keep API keys and tokens in Keyshroud’s encrypted vault. Mise installs the CLI. I use `keyshroud env` to see which variable names are available, then give each trusted command only the keys it needs. See the [Keyshroud documentation](https://github.com/dinhkarate/keyshroud).

```sh
keyshroud env
keyshroud run --only EXAMPLE_API_KEY -- ./scripts/sync-data
```

For a project with its own `.env.refs`, I run the command from that project directory. The file maps environment variable names to vault references, for example `EXAMPLE_API_KEY=keyshroud://example-api-key`. I review the mappings before using them and commit only names and references.

```sh
keyshroud run --no-auth --refs .env.refs --only EXAMPLE_API_KEY -- ./scripts/sync-data
```

`--no-auth` skips my globally wired variables, leaving the project's mappings as the source for injection. The child command receives the actual key in its environment, and Keyshroud masks the resolved value in stdout and stderr.

I enter new keys in my own terminal or a masked Keyshroud dialog. Raw keys stay out of shell startup files, plaintext `.env` files, and agent prompts. Agents work with names and references and use the same command-scoped workflow. See the [shared agent instructions](./target/home/.agents/AGENTS.md#keyshroud).

Projects that use mise's `age` support for encrypted `mise.toml` values still have the [mise setup and portability guide](./docs/encrypted-secrets.md).

## Shortcuts

Every keybinding and shell shortcut this repo configures — tmux, Neovim/LazyVim, Ghostty, and zsh/fish — is catalogued in [`docs/shortcuts.md`](./docs/shortcuts.md).

## Changing These Dotfiles

Most changes touch three things: the tracked source, the ownership manifest, and
the check that proves the manifest still works. Keep those in the same change.

- **Managed dotfiles:** edit files under [`target/home`](./target/home), then add or update the matching `[dotfiles]` entry in [`mise.toml`](./mise.toml), [`mise.macos.toml`](./mise.macos.toml), or [`mise.linux.toml`](./mise.linux.toml). Use `mise.df-<bundle>.toml` and `mise.df-<bundle>-<os>.toml` for optional targets. For copy or template targets, update [`scripts/dotfiles/mise-dotfiles-check.sh`](./scripts/dotfiles/mise-dotfiles-check.sh) when the rendered content matters. Verify with `just dotfiles-check`; use `just diff` to preview the current `$HOME`.
- **Setup steps:** put first-run machine logic in [`install/`](./install), add a thin wrapper under [`tasks/`](./tasks), and wire the order in [`scripts/dotfiles/mise-setup-staged.sh`](./scripts/dotfiles/mise-setup-staged.sh). Inspect it with `just setup-plan`. Document new prerequisites or options, then verify with `just tasks-check` and `just setup-smoke`.
- **Tools and apps:** put portable language runtimes and CLI tools in [`target/home/.config/mise/config.toml`](./target/home/.config/mise/config.toml). Use its bundle fragments for declarations. Put Linux-only tools in the platform config or its includes in [`config.linux.toml`](./target/home/.config/mise/config.linux.toml). Put macOS GUI apps and fonts in [`install/macos/common/nanobrew-casks.Brewfile`](./install/macos/common/nanobrew-casks.Brewfile). Use [`install/macos/common/nanobrew-formulae.Brewfile`](./install/macos/common/nanobrew-formulae.Brewfile) only when mise has no practical backend. Verify ownership with `just packages`; use `just versions` or `just versions-update` for lockfiles.
- **Agent configuration:** put shared instructions under [`target/home/.agents`](./target/home/.agents) and skills in jkomyno/skills (or skills-private), then move the `vendor/` submodule pointer. Declare Claude and Codex plugin installation in [`scripts/dotfiles/agent-plugins.json`](./scripts/dotfiles/agent-plugins.json), and keep Claude's enabled plugin IDs in [`target/home/.claude/settings.json`](./target/home/.claude/settings.json) synchronized. Verify with `just dotfiles-check`, `just update-check plugins`, and JSON validation for edited JSON files.
- **Bootstrap and machine state:** treat [`setup.sh`](./setup.sh), [`install/common/mise.sh`](./install/common/mise.sh), and [`install/macos/common/defaults.sh`](./install/macos/common/defaults.sh) as real machine mutators. Start with non-mutating proof: `just setup-plan`, `just setup-smoke`, `just git-signing-check`, and `bash -n` for changed shell scripts. Use a separate macOS account or VM for a full first-run bootstrap.

Before committing, run `git diff --check` and `git status --short`. For
provisioning changes, run `just doctor` when the local machine has the required
tools. Stage only the intended files; this repo often has unrelated local tool
or lockfile drift.

CI also runs the package and dotfile setup stages in fresh Debian 12 and Ubuntu
24.04 containers on x64 and arm64, then installs and runs selected locked tools.

## Maintenance

Repeatable operator tasks live in the root [`Justfile`](./Justfile). After `setup.sh` has installed the managed mise toolchain, run:

```sh
just doctor             # non-mutating repository, setup, package, and toolchain checks
just status             # source git status
just diff               # mise bootstrap dotfiles dry-run against the current HOME
just packages           # validate package ownership and report installed/missing macOS packages
just versions           # check third-party mise versions and lock refreshes without writing
just skills-private     # opt this machine into the private skills overlay
just dotfiles-check     # validate the active mise dotfiles profile in a temporary HOME
just setup-smoke        # run the safe staged setup subset in a temporary HOME
```

### Select a machine profile

A machine with no saved selection uses `full`. On a headless work machine, preview and apply from the checkout:

```sh
just setup-plan --profile work --with go
bash setup.sh --profile work --with go
```

| Profile | Included bundles |
| --- | --- |
| `essentials` | Shell and development basics, Claude Code, Codex, Pi, Paseo, and shared coding skills |
| `work` | Essentials and web development |
| `full` | Every bundle and the personal workstation setup |

Repeat `--with` to add `web`, `go`, `system-engineering`, or `machine-learning`. The `full` profile also includes `personal-extras`.
After the managed files apply, explicit setup saves the selection in `~/.config/dotfiles/profile`. Run setup again to switch.
SSH shells, services and updates use that file. Projects can still use `mise -E ci` and local version pins.
Selecting fewer bundles narrows future installs and the managed skill view. Installed tools and optional files stay on disk.
On macOS 26 and newer, `essentials` installs [Fairy Cursor](https://github.com/Rrrima/fairy-cursor) from its signed release. Open it from Applications to grant Accessibility and Screen Recording permissions. The other desktop apps, fonts, extensions and defaults are part of `full`.

The macOS `full` profile installs [Grok Build](https://cursor.com/download) via mise's `brew-cask` manager. `just update casks` also installs it if missing. Grok Build handles its own app updates.

Use `just diff`, `just update self`, or the staged setup to select optional native mise maps and reconcile agent settings.
A raw mise apply loads only the base and automatic OS maps. Maintain shared versions with `just versions-update` on a full-catalog checkout.
See [the work VM rollout and rollback procedure](docs/maintenance.md#work-vm-rollout).

Every recipe is backed by a plain script under [`scripts/dotfiles`](./scripts/dotfiles), so a fresh machine without `just` can run the same checks directly, for example:

```sh
bash scripts/dotfiles/doctor.sh
bash scripts/dotfiles/versions.sh --check
```

Mutating maintenance commands are explicit:

```sh
just versions-update
bash scripts/dotfiles/versions.sh --write
```

`versions-update` preserves configured version ranges such as `node = "24"` and refreshes the shared [`mise.lock`](./target/home/.config/mise/mise.lock) for Linux and macOS, x64 and arm64. It also refreshes [`mise.linux.lock`](./target/home/.config/mise/mise.linux.lock). Use `scripts/dotfiles/versions.sh --write --bump` only when you intentionally want to change requested versions.

### Updating everything

One command updates every managed layer, or just one component:

```sh
just update              # pull, install locked tools, update apps and plugins, and apply dotfiles and pinned skills
just update-check        # non-mutating preview of the same

just update mise         # install selected CLIs/runtimes from the pulled locks
just update casks        # converge macOS apps and fonts (mise and nanobrew)
just update plugins      # update Claude/Codex plugins and Pi extensions
just update vscode       # install managed VS Code extensions that are missing
just update skills       # move vendor/skills* to origin/main and recompose the skill views
just update codex        # upgrade just the Codex CLI (subset of `just update mise`)
just update self         # pull, re-apply dotfiles, then restore agent adapters
```

Like every recipe, the updater is backed by a plain script so a machine without
`just` can run it directly: `bash scripts/dotfiles/update.sh [--check] [component ...]`.
The default `all` run pulls the checkout first, updates tools and apps, moves the
skills submodules, then applies dotfiles and restores agent plugins. The `self`
component runs only the pull, apply, and agent-adapter steps. Mise refuses to
overwrite existing whole-file targets without `--force`. The one exception is
the default `config.fish` that fish writes on its first run, which the apply
step replaces.

To pull repo changes on an already-provisioned machine:

```sh
cd ~/work/me/.dotfiles
just update self
```

The managed [`mise.toml`](./mise.toml) uses mise's stable `dotfiles` commands
without an experimental opt-in. `setup.sh` marks this repo's config as trusted
so these commands work directly. If mise ever reports the config is not trusted
(for example on a machine provisioned before this was added), run `mise trust`
once from the checkout.

## Testing Changes Safely

Use the dotfiles checks for managed-file work; they apply only to temporary homes:

```sh
just dotfiles-check
just setup-smoke
```

To inspect what mise bootstrap dotfiles would do against the current `$HOME` without applying:

```sh
scripts/dotfiles/dotfiles.sh status
just diff
```

For end-to-end bootstrap testing (`setup.sh`, staged setup tasks, package bundles, and SSH key generation), use an isolated environment. A second macOS account or VM covers macOS. A disposable Debian 12 or Ubuntu 24.04 VM covers Linux.

## License

First-party content is released under the [MIT License](./LICENSE). Third-party
material vendored here remains under its upstream license; see
[THIRD-PARTY-NOTICES.md](./THIRD-PARTY-NOTICES.md). Agent skills, including adapted
third-party ones, live in the `vendor/skills` submodule and carry their own attribution.
These are personal dotfiles shared as a reference: they encode one person's
preferences and machine identity, and are not affiliated with any tool they
configure. Read what a script does before running it,
and adapt rather than adopt wholesale: the bootstrap one-liner runs remote code and
`setup.sh` changes system settings.
