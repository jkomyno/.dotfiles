# jkomyno's dotfiles

[![CI](https://github.com/jkomyno/.dotfiles/actions/workflows/ci.yml/badge.svg)](https://github.com/jkomyno/.dotfiles/actions/workflows/ci.yml)

My ([jkomyno](https://x.com/jkomyno)) personal development environment for Apple Silicon Macs, Debian 12, and Ubuntu 24.04. Linux supports x64 and arm64. `setup.sh` provisions a machine, `just doctor` runs diagnostics, and `just update` updates managed tools and configuration.

Mise manages both the toolchain and dotfiles. Edit files under [`target/home`](./target/home), which mirrors `$HOME`. The [`mise.toml`](./mise.toml) mappings deploy them as symlinks, copies, or templates. Nanobrew manages macOS GUI apps and fonts. Claude Code, Codex, and Pi share the instructions in [`target/home/.agents/AGENTS.md`](./target/home/.agents/AGENTS.md) and the skills composed from the [`vendor/skills`](./vendor/skills) submodule.

Use `just audit-home` to review home configuration coverage and `just prune-tools`
to preview obsolete managed tool versions. See [local software maintenance](./docs/maintenance.md)
for storage policy, cleanup, and configuration ownership.

This README has three parts:

1. [Start here](#start-here) sets up a machine.
2. [What gets installed](#what-gets-installed) and [Machine-local state](#machine-local-state) list what setup puts on it and where.
3. The remaining sections explain how it works: [What setup does](#what-setup-does), [Authentication](#authentication), [Repository layout](#repository-layout), [Tool ownership](#tool-ownership), [Agent configuration](#agent-configuration) with [Work contexts](#work-contexts), [Worktrees](#worktrees) and [Agent skills](#agent-skills), [Always-on background services](#always-on-background-services), [Remote machines](#remote-machines-touch-id-ssh-and-passwordless-sudo), [Remote access](#remote-access-tailscale-and-screen-sharing), [API keys](#api-keys-and-environment-variables), [Shortcuts](#shortcuts), [Changing these dotfiles](#changing-these-dotfiles), [Maintenance](#maintenance) and [Testing changes safely](#testing-changes-safely).

## Start here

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

In a terminal, a first run with no `--profile` asks a few yes/no questions before it installs anything: whether this is your personal workstation, which optional bundles to add, and which [work contexts](#work-contexts) to create. It then prints the selection and asks before applying. CI and runs without a terminal skip the questions and use `full`.

To customize the first run, use one of these commands in place of `/bin/bash -c "$dotfiles_setup"` above:

```sh
# Bootstrap a headless work machine with Go.
/bin/bash -c "$dotfiles_setup" -- --profile work --with go

# Do not rename this Mac during bootstrap.
DOTFILES_SKIP_COMPUTER_NAME=1 /bin/bash -c "$dotfiles_setup"

# Use a specific machine name.
DOTFILES_COMPUTER_NAME="Alberto's MacBook Pro" /bin/bash -c "$dotfiles_setup"

# Name this Mac after its owner and model, such as "Ada's MacBook Air".
/bin/bash -c "$dotfiles_setup" -- --owner Ada

# Add a work context, with its Git email and an extra bundle.
/bin/bash -c "$dotfiles_setup" -- --context 'acme=~/work/acme' \
  --context-email acme=me@acme.example --context-bundle acme=web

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

In the `full` profile, setup signs in to GitHub itself when it runs in a terminal. `gh` prints a one-time code and waits for you to confirm it in the browser. Once signed in, setup uploads this machine's SSH key for authentication and signing, and sets the Git identity from your account when the machine has none. Set `DOTFILES_SKIP_GH_LOGIN=1` to skip the sign-in.

A new Mac needs neither an SSH key nor a GitHub sign-in to start. Setup clones this public repository over HTTPS, and in the `full` profile it creates the SSH key before the sign-in uploads it. The private submodules arrive after the sign-in. The `install:common:private` step runs right after `install:common:gh` on every profile. It checks out `vendor/skills-private` and `vendor/dotfiles-private` over HTTPS through the `gh` credential helper in the tracked Git config, and the next steps apply the [work contexts](#work-contexts) from the private checkout. When GitHub will not serve those repositories without a prompt, because `gh` is not signed in or the account has no access, the step logs an info line and setup continues without them. A copy of this repository without the private repositories works the same way. To pick them up after setup:

```sh
just auth           # sign in to gh if setup did not
just private        # check out the private repositories, apply contexts, recompose skills
just update self    # install plugins into the new context homes
just auth           # sign in to the new context homes
```

Then sign in to the remaining CLIs. These credentials are never tracked, so setup cannot sign in for you:

```sh
just auth
```

This drives the interactive login for `gh`, `codex`, and `claude`, skipping any that are already authenticated. Each work context has its own Claude Code and Codex homes, so `just auth` signs in to those too; run it again after adding a context. See [Authentication](#authentication) for details.

The Git identity lives in an unmanaged file that the tracked Git config includes. The tracked config carries none, and Git refuses to commit until one is set. To set or change it by hand:

```sh
git config --file ~/.config/git/config.local user.name "Your Name"
git config --file ~/.config/git/config.local user.email "you@example.com"
```

## What gets installed

The tables in this section are generated by [`scripts/dotfiles/readme-inventory.py`](./scripts/dotfiles/readme-inventory.py) from the files that own each fact. Run `just readme` after changing one of those files.

### Profiles and bundles

A profile selects bundles. Every profile includes `essentials`. Add `web`, `go`, `system-engineering` or `machine-learning` to `essentials` or `work` with `--with`. Only `full` includes `personal-extras`.

<!-- inventory:profiles:start -->
| Profile | Bundles |
| --- | --- |
| `essentials` | `essentials` |
| `work` | `essentials`, `web` |
| `full` | `essentials`, `web`, `go`, `system-engineering`, `machine-learning`, `personal-extras` |
<!-- inventory:profiles:end -->

### Setup steps

[`scripts/dotfiles/mise-setup-staged.sh`](./scripts/dotfiles/mise-setup-staged.sh) runs these steps in order. `just setup-plan` prints the steps this machine selects. Each step is a mise task under [`tasks/`](./tasks) that runs a script under [`install/`](./install) or [`scripts/dotfiles/`](./scripts/dotfiles). A step that needs a person who is not there, such as a sign-in or an approval prompt, leaves a command instead of stopping setup. So does a step marked "warns, continues" that fails. Setup prints those commands last, after its final step.

<!-- inventory:setup:start -->
| # | Step | OS | Runs for | On failure | What it does |
| --- | --- | --- | --- | --- | --- |
| 1 | `install:linux:packages` | Linux | every profile | stops setup | Install Debian/Ubuntu OS prerequisites through mise |
| 2 | `install:common:ssh` | macOS, Linux | `full`, or `DOTFILES_MIGRATE_IDENTITY=1` | stops setup | Generate an SSH keypair when no supported key exists |
| 3 | `install:macos:sudoers-nopasswd` | macOS | `full` with `DOTFILES_ENABLE_NOPASSWD_SUDO=1` | warns, continues | Enable passwordless sudo for the current user (opt-in via DOTFILES_ENABLE_NOPASSWD_SUDO) |
| 4 | `install:macos:command-line-tools` | macOS | every profile | stops setup | Install Xcode Command Line Tools when missing |
| 5 | `install:macos:nanobrew` | macOS | `full` | stops setup | Install nanobrew when missing |
| 6 | `install:macos:nanobrew-casks` | macOS | `full` | stops setup | Install GUI apps and fonts through nanobrew |
| 7 | `install:macos:grok-build` | macOS | `full` | stops setup | Install the Grok Build desktop app through mise |
| 8 | `install:macos:ghostty-terminfo` | macOS | `full` | stops setup | Install the Ghostty terminfo entry for incoming SSH sessions |
| 9 | `install:macos:nanobrew-formulae` | macOS | `full` | stops setup | Install exceptional nanobrew formulae |
| 10 | `install:macos:tailscale` | macOS | `full` | warns, continues | Install the tailscaled system daemon and guide joining the tailnet |
| 11 | `mise:bootstrap:dotfiles:apply` | macOS, Linux | every profile | stops setup | Apply the `mise.toml` dotfile mappings from `target/home` |
| 12 | `install:linux:login-shell` | Linux | `full` | stops setup | Set /usr/bin/zsh as the Linux login shell through mise |
| 13 | `install:common:mise` | macOS, Linux | every profile | stops setup | Install mise and the configured global tools |
| 14 | `install:common:rust-cache` | macOS, Linux | `system-engineering` bundle | warns, continues | Enable periodic Rust build-cache maintenance |
| 15 | `install:common:git` | macOS, Linux | `full`, or `DOTFILES_MIGRATE_IDENTITY=1` | stops setup | Migrate legacy Git dotfiles to XDG paths |
| 16 | `install:common:git-signing` | macOS, Linux | `full`, or `DOTFILES_MIGRATE_IDENTITY=1` | stops setup | Generate Git SSH signing config from local public key state |
| 17 | `install:common:gh` | macOS, Linux | `full`, or `DOTFILES_MIGRATE_IDENTITY=1` | stops setup | Sign in to GitHub, then set the Git identity, SSH keys, and gh extensions |
| 18 | `install:common:private` | macOS, Linux | every profile | warns, continues | Check out the private skills and work contexts when GitHub access allows it |
| 19 | `install:common:contexts` | macOS, Linux | every profile | stops setup | Apply machine-local work contexts: mise env, Git identity and agent homes |
| 20 | `install:common:claude` | macOS, Linux | every profile | warns, continues | Install the Claude Code CLI when it is missing |
| 21 | `install:common:agents` | macOS, Linux | every profile | warns, continues | Register coding-agent marketplaces and install enabled plugins |
| 22 | `install:common:vscode-extensions` | macOS, Linux | `full` | warns, continues | Install managed VS Code extensions when they are missing |
| 23 | `install:macos:defaults` | macOS | `full` | stops setup | Apply managed macOS defaults |
| 24 | `install:macos:fairy-cursor` | macOS | every profile | stops setup | Install Fairy Cursor on macOS 26 and newer |
| 25 | `install:macos:spotlight` | macOS | every profile | warns, continues | List just spotlight among the leftover commands until ~/work and the pnpm store are out of Spotlight |
| 26 | `install:common:portless-trust` | macOS, Linux | every profile | warns, continues | Trust the portless local CA so HTTPS .localhost dev server URLs work |
<!-- inventory:setup:end -->

### Command-line tools and runtimes

Mise installs these from [`target/home/.config/mise/config.toml`](./target/home/.config/mise/config.toml) and the bundle fragments it includes. "Requested" is the version in the fragment. "Locked" is the version in [`mise.lock`](./target/home/.config/mise/mise.lock), or [`mise.linux.lock`](./target/home/.config/mise/mise.linux.lock) for Linux-only tools, which `just update mise` installs. Splash also needs an Apple M3 or newer chip and macOS 26.4 or newer, as [`splash-profile.sh`](./target/home/.config/mise/splash-profile.sh) checks.

<!-- inventory:tools:start -->
| Tool | Requested | Locked | Bundle | OS | About |
| --- | --- | --- | --- | --- | --- |
| [`agy`](https://antigravity.google) | latest | 1.5.27 | `essentials` | macOS, Linux | Google Antigravity CLI |
| [`aqua:anomalyco/opencode`](https://github.com/anomalyco/opencode) | latest | 2.5.1 | `essentials` | macOS, Linux | OpenCode standalone CLI |
| [`aqua:fish-shell/fish-shell`](https://github.com/fish-shell/fish-shell) | latest | 4.9.3 | `essentials` | Linux | friendly interactive shell |
| [`aqua:mikefarah/yq`](https://github.com/mikefarah/yq) | latest | 4.55.1 | `essentials` | macOS, Linux | YAML/JSON processor (jq for YAML) |
| [`bat`](https://github.com/sharkdp/bat) | latest | 0.27.0 | `essentials` | macOS, Linux | cat clone with syntax highlighting and git integration |
| [`bun`](https://github.com/oven-sh/bun) | latest | 1.4.5 | `essentials` | macOS, Linux | JavaScript runtime, package manager, and bundler |
| [`conda:coreutils`](https://www.gnu.org/software/coreutils) | latest | 9.12 | `essentials` | macOS | GNU core utilities, used only for timeout |
| [`delta`](https://github.com/dandavison/delta) | latest | 0.23.0 | `essentials` | macOS, Linux | syntax-highlighting, side-by-side Git diff pager |
| [`fd`](https://github.com/sharkdp/fd) | latest | 10.5.2 | `essentials` | macOS, Linux | fast, user-friendly file search |
| [`fzf`](https://github.com/junegunn/fzf) | latest | 0.75.0 | `essentials` | macOS, Linux | command-line fuzzy finder |
| [`gh`](https://github.com/cli/cli) | latest | 2.106.1 | `essentials` | macOS, Linux | GitHub's official command-line tool |
| [`git-lfs`](https://github.com/git-lfs/git-lfs) | latest | 3.8.1 | `essentials` | macOS, Linux | Git extension for versioning large files |
| [`github:earendil-works/pi`](https://github.com/earendil-works/pi) | latest | 1.10.0 | `essentials` | macOS, Linux | Pi, a minimal extensible coding agent |
| [`github:leostera/git-twig`](https://github.com/leostera/git-twig) | latest | 0.9.0 | `essentials` | macOS, Linux | copy-on-write Git worktrees, used as `git twig` |
| [`github:rtk-ai/rtk`](https://github.com/rtk-ai/rtk) | latest | 1.3.0 | `essentials` | macOS, Linux | rewrites agent shell commands into token-efficient equivalents |
| [`hunk`](https://github.com/modem-dev/hunk) | latest | 0.25.0 | `essentials` | macOS, Linux | review-first terminal diff viewer |
| [`jq`](https://github.com/jqlang/jq) | latest | 1.8.2 | `essentials` | macOS, Linux | command-line JSON processor |
| [`just`](https://github.com/casey/just) | latest | 1.59.0 | `essentials` | macOS, Linux | command runner for project-local recipes (justfiles) |
| [`neovim`](https://github.com/neovim/neovim) | latest | 0.13.0 | `essentials` | macOS, Linux | programmable terminal editor |
| [`node`](https://nodejs.org) | 26, 24 | 26.15.1, 24.24.0 | `essentials` | macOS, Linux | JavaScript runtime |
| [`npm:@openai/codex`](https://github.com/openai/codex) | latest | 0.179.0 | `essentials` | macOS, Linux | OpenAI Codex CLI coding agent |
| [`npm:@tryglen/cli`](https://tryglen.com) | latest | 0.52.82 | `essentials` | macOS, Linux | shared team memory and transcript handoff CLI for coding agents |
| [`npm:ccstatusline`](https://github.com/sirmalloc/ccstatusline) | latest | 2.2.34 | `essentials` | macOS, Linux | Claude Code status line renderer |
| [`npm:ccusage`](https://github.com/ryoppippi/ccusage) | latest | 20.1.3 | `essentials` | macOS, Linux | Claude Code usage/cost reporter |
| [`npm:keyshroud`](https://keyshroud.dev) | latest | 0.15.0 | `essentials` | macOS, Linux | encrypted local vault and masked secret injection |
| [`npm:npm`](https://github.com/npm/cli) | 12 | 12.2.3 | `essentials` | macOS, Linux | Node.js package manager |
| [`npm:portless`](https://github.com/vercel-labs/portless) | latest | 0.19.0 | `essentials` | macOS, Linux | stable named HTTPS .localhost URLs for dev servers |
| [`python`](https://www.python.org) | 3.14 | 3.14.11 | `essentials` | macOS, Linux | Python runtime |
| [`ripgrep`](https://github.com/BurntSushi/ripgrep) | latest | 16.0.0 | `essentials` | macOS, Linux | fast recursive text search |
| [`ruff`](https://github.com/astral-sh/ruff) | latest | 0.17.6 | `essentials` | macOS, Linux | fast Python linter and formatter |
| [`starship`](https://github.com/starship/starship) | latest | 1.28.0 | `essentials` | macOS, Linux | cross-shell prompt |
| [`tmux`](https://github.com/tmux/tmux) | latest | 3.8 | `essentials` | macOS, Linux | terminal multiplexer |
| [`ty`](https://github.com/astral-sh/ty) | latest | 1.3.0 | `essentials` | macOS, Linux | Python type checker |
| [`uv`](https://github.com/astral-sh/uv) | latest | 0.13.13 | `essentials` | macOS, Linux | fast Python package and virtualenv manager |
| [`aqua:slackapi/slack-cli`](https://github.com/slackapi/slack-cli) | latest | 4.15.0 | `web` | macOS, Linux x64 | create, develop, and deploy Slack apps |
| [`npm:agent-browser`](https://github.com/vercel-labs/agent-browser) | latest | 0.45.0 | `web` | macOS, Linux | browser automation CLI for AI agents |
| [`npm:pnpm`](https://github.com/pnpm/pnpm) | 12 | 12.30.1 | `web` | macOS, Linux | fast, disk-efficient JavaScript package manager |
| [`go`](https://go.dev) | latest | 1.27.5 | `go` | macOS, Linux | Go toolchain |
| [`actionlint`](https://github.com/rhysd/actionlint) | 1.7.12 | 1.7.12 | `system-engineering` | macOS, Linux | GitHub Actions workflow linter |
| [`ast-grep`](https://github.com/ast-grep/ast-grep) | latest | 0.51.3 | `system-engineering` | macOS, Linux | AST-based code search and rewrite |
| [`aws-cli`](https://github.com/aws/aws-cli) | latest | 2.43.6 | `system-engineering` | macOS, Linux | AWS command-line interface |
| [`cargo-binstall`](https://github.com/cargo-bins/cargo-binstall) | latest | 1.29.0 | `system-engineering` | macOS, Linux | installs Rust binaries from prebuilt releases |
| [`cargo:cargo-audit`](https://github.com/rustsec/rustsec) | latest | 0.23.0 | `system-engineering` | macOS, Linux | audits Cargo.lock against the RustSec advisory database |
| [`cargo:cargo-deny`](https://github.com/EmbarkStudios/cargo-deny) | latest | 0.22.3 | `system-engineering` | macOS, Linux | lints Rust dependency graphs: advisories, licenses, bans, sources |
| [`cargo:eza`](https://github.com/eza-community/eza) | latest | 0.23.5 | `system-engineering` | macOS, Linux | modern ls replacement |
| [`cargo:mergiraf`](https://codeberg.org/mergiraf/mergiraf) | latest | 0.20.0 | `system-engineering` | macOS, Linux | syntax-aware Git merge driver |
| [`cargo:wasm-bindgen-cli`](https://github.com/wasm-bindgen/wasm-bindgen) | 0.2.130 | 0.2.130 | `system-engineering` | macOS, Linux | Rust and JavaScript WebAssembly bindings |
| [`doppler`](https://github.com/DopplerHQ/cli) | latest | 3.77.1 | `system-engineering` | macOS, Linux | secrets and environment configuration CLI |
| [`github:docker/sbx-releases`](https://github.com/docker/sbx-releases) | latest | 0.56.0 | `system-engineering` | macOS, Linux | Docker Sandboxes CLI for isolated AI agent microVMs |
| [`github:leanprover/lean4`](https://lean-lang.org) | latest | 4.36.0 | `system-engineering` | macOS, Linux | theorem prover and programming language |
| [`mr-boxington`](https://mr-boxington.jdx.dev) | latest | 2.0.1 | `system-engineering` | macOS, Linux | shared Cargo compilation cache (mbx) |
| [`pipx:lean-lsp-mcp`](https://github.com/oOo0oOo/lean-lsp-mcp) | latest | 0.33.0 | `system-engineering` | macOS, Linux | Lean language server tools for agents |
| [`pipx:nox`](https://nox.thea.codes) | latest | 2026.10.20 | `system-engineering` | macOS, Linux | Python task automation driven by noxfile.py sessions |
| [`rust`](https://www.rust-lang.org) | stable | stable | `system-engineering` | macOS, Linux | Rust toolchain |
| [`shellcheck`](https://github.com/koalaman/shellcheck) | latest | 0.12.0 | `system-engineering` | macOS, Linux | static analysis for shell scripts |
| [`shfmt`](https://github.com/mvdan/sh) | latest | 3.15.0 | `system-engineering` | macOS, Linux | shell parser, formatter, and interpreter |
| [`taplo`](https://github.com/tamasfe/taplo) | latest | 0.10.0 | `system-engineering` | macOS, Linux | TOML formatter and language server |
| [`typos`](https://github.com/crate-ci/typos) | latest | 1.53.0 | `system-engineering` | macOS, Linux | source-code spell checker |
| [`github:incoai/splash`](https://github.com/incoai/splash) | latest | 1.8.0 | `machine-learning` | macOS arm64 | local inference engine for Apple silicon |
| [`llama.cpp`](https://github.com/ggml-org/llama.cpp) | latest | 13710 | `machine-learning` | macOS, Linux | local GGUF inference server (Metal on Apple Silicon) |
| [`pipx:huggingface_hub`](https://github.com/huggingface/huggingface_hub) | latest | 2.6.0 | `machine-learning` | macOS, Linux | Hugging Face Hub CLI (`hf`) |
| [`aqua:tsl0922/ttyd`](https://github.com/tsl0922/ttyd) | latest | 1.7.7 | `personal-extras` | Linux | terminal-over-web server that vhs drives |
| [`conda:ffmpeg`](https://github.com/FFmpeg/FFmpeg) | latest | 9.1.0 | `personal-extras` | macOS, Linux | audio and video processing toolkit |
| [`github:agentstation/vhs`](https://github.com/agentstation/vhs) | latest | 0.12.1 | `personal-extras` | macOS, Linux | charmbracelet/vhs fork with SVG output |
| [`github:jkomyno/uniku`](https://github.com/jkomyno/uniku) | latest | 0.10.0 | `personal-extras` | macOS, Linux | unique ID generator CLI, compatible with every modern JS runtime |
<!-- inventory:tools:end -->

### Linux system packages

<!-- inventory:linux-packages:start -->
`install:linux:packages` installs these `apt` packages for every profile: `autoconf`, `build-essential`, `bzip2`, `ca-certificates`, `curl`, `git`, `libbz2-dev`, `libffi-dev`, `liblzma-dev`, `libncurses-dev`, `libreadline-dev`, `libsqlite3-dev`, `libssl-dev`, `m4`, `openssh-client`, `pkg-config`, `python3`, `trash-cli`, `unzip`, `xz-utils`, `zlib1g-dev`, `zsh`.
<!-- inventory:linux-packages:end -->

### macOS apps and fonts

Nanobrew installs the casks in [`nanobrew-casks.Brewfile`](./install/macos/common/nanobrew-casks.Brewfile) and the formulae in [`nanobrew-formulae.Brewfile`](./install/macos/common/nanobrew-formulae.Brewfile). Each formula is there because mise has no practical way to install it, and its Brewfile comment says why. Fairy Cursor installs only on macOS 26 or newer.

<!-- inventory:apps:start -->
| Kind | Name | Installed by | Profile |
| --- | --- | --- | --- |
| Browsers | `brave-browser` | `install:macos:nanobrew-casks` | `full` |
| Browsers | `google-chrome` | `install:macos:nanobrew-casks` | `full` |
| Core apps | `bettershot` | `install:macos:nanobrew-casks` | `full` |
| Core apps | `discord` | `install:macos:nanobrew-casks` | `full` |
| Core apps | `ghostty` | `install:macos:nanobrew-casks` | `full` |
| Core apps | `handy` | `install:macos:nanobrew-casks` | `full` |
| Core apps | `notunes` | `install:macos:nanobrew-casks` | `full` |
| Core apps | `orbstack` | `install:macos:nanobrew-casks` | `full` |
| Core apps | `qbittorrent` | `install:macos:nanobrew-casks` | `full` |
| Core apps | `rectangle` | `install:macos:nanobrew-casks` | `full` |
| Core apps | `slack` | `install:macos:nanobrew-casks` | `full` |
| Core apps | `telegram-desktop` | `install:macos:nanobrew-casks` | `full` |
| Core apps | `vlc` | `install:macos:nanobrew-casks` | `full` |
| Development tools | `secretive` | `install:macos:nanobrew-casks` | `full` |
| Development tools | `tableplus` | `install:macos:nanobrew-casks` | `full` |
| Development tools | `visual-studio-code` | `install:macos:nanobrew-casks` | `full` |
| Fonts | `font-fira-code` | `install:macos:nanobrew-casks` | `full` |
| Fonts | `font-hack-nerd-font` | `install:macos:nanobrew-casks` | `full` |
| Fonts | `font-jetbrains-mono` | `install:macos:nanobrew-casks` | `full` |
| Formula | `fish` | `install:macos:nanobrew-formulae` | `full` |
| Formula | `tailscale` | `install:macos:nanobrew-formulae` | `full` |
| Formula | `ttyd` | `install:macos:nanobrew-formulae` | `full` |
| mise brew-cask | `grok-build-app` | `install:macos:grok-build` | `full` |
| Signed release | `fairy-cursor` 0.5.0 | `install:macos:fairy-cursor` | every profile |
<!-- inventory:apps:end -->

### VS Code extensions

<!-- inventory:vscode:start -->
| Extension | Installed by | Profile |
| --- | --- | --- |
| [`ms-vscode-remote.remote-ssh`](https://marketplace.visualstudio.com/items?itemName=ms-vscode-remote.remote-ssh) | `install:common:vscode-extensions` | `full` |
<!-- inventory:vscode:end -->

### Coding agents

[`scripts/dotfiles/agent-plugins.json`](./scripts/dotfiles/agent-plugins.json) declares the Claude Code and Codex plugins and the Claude Code MCP servers. [`target/home/.codex/config.toml`](./target/home/.codex/config.toml) declares the Codex MCP servers, and [`target/home/.pi/agent/settings.json`](./target/home/.pi/agent/settings.json) the Pi packages. A work context gets the plugins of its own bundles.

<!-- inventory:plugins:start -->
| Agent | Plugin or package | Source | Installed for |
| --- | --- | --- | --- |
| Claude Code | `composio` | [`composio`](https://github.com/ComposioHQ/composio-plugin-cc) | every profile |
| Claude Code | `compound-engineering` | [`compound-engineering-plugin`](https://github.com/EveryInc/compound-engineering-plugin) | every profile |
| Claude Code | `frontend-design` | [`claude-plugins-official`](https://github.com/anthropics/claude-plugins-official) | `web` bundle |
| Claude Code | `rust-analyzer-lsp` | [`claude-plugins-official`](https://github.com/anthropics/claude-plugins-official) | `system-engineering` bundle and `rust-analyzer` on `PATH` |
| Codex | `composio` | [`composio`](https://github.com/ComposioHQ/composio-plugin-openai) | every profile |
| Codex | `compound-engineering` | [`compound-engineering-plugin`](https://github.com/EveryInc/compound-engineering-plugin) | every profile |
| Pi | `git:github.com/EveryInc/compound-engineering-plugin` | Pi package | every profile |
| Pi | `npm:@ff-labs/pi-fff` | Pi package | every profile |
| Pi | `npm:@narumitw/pi-goal` | Pi package | every profile |
| Pi | `npm:@quintinshaw/pi-dynamic-workflows` | Pi package | every profile |
| Pi | `npm:pi-ask-user` | Pi package | every profile |
| Pi | `npm:pi-claude-bridge-askclaude` | Pi package | every profile |
| Pi | `npm:pi-claude-bridge` | Pi package | every profile |
| Pi | `npm:pi-simplify` | Pi package | every profile |
| Pi | `npm:pi-web-access` | Pi package | `web` bundle |
<!-- inventory:plugins:end -->

<!-- inventory:mcp:start -->
| Agent | Server | Transport | Configured for |
| --- | --- | --- | --- |
| Claude Code | `linear` | http `https://mcp.linear.app/mcp` | every profile |
| Claude Code | `marked` | http `https://marked.dev/api/mcp` | every profile |
| Codex | `lean-lsp` | command `lean-lsp-mcp` | `system-engineering` bundle |
| Codex | `linear` | http `https://mcp.linear.app/mcp` | every profile |
| Codex | `marked` | http `https://marked.dev/api/mcp` | every profile |
<!-- inventory:mcp:end -->

Tool-specific niche skills appear in a view when their CLI is on `PATH`. [`scripts/dotfiles/agent-skills.json`](./scripts/dotfiles/agent-skills.json) also composes these for a bundle without the CLI and excludes others everywhere.

<!-- inventory:skills:start -->
| Bundle | Niche skills composed even without their CLI |
| --- | --- |
| `essentials` | `bro`, `portless`, `potetomode`, `pstack` |
| `system-engineering` | `lean4`, `proof-skills` |
| `machine-learning` | `modal-serverless-gpu` |

Excluded from every view: `author-skill`, `ingest-skill`, `jk-cli`, `postgres-drizzle`, `retune`, `skill-corpus`, `traits-review`, `wayfinder`.
Niche skills for these CLIs are never composed: `aws`.
<!-- inventory:skills:end -->

Each context gets its own Claude Code and Codex home. In this table, `acme` stands for any [work context](#work-contexts). Merged settings keep the host's own entries and change only the managed ones.

<!-- inventory:agent-homes:start -->
| Path | Kind | Source or harness | Context |
| --- | --- | --- | --- |
| `~/.agents/skills` | skill view | `codex` | every context |
| `~/.claude-acme/CLAUDE.md` | link | `target/home/.claude/CLAUDE.md` | `acme` |
| `~/.claude-acme/settings.json` | merged settings | `target/home/.claude/settings.json` | `acme` |
| `~/.claude-acme/skills` | skill view | `claude-code` | `acme` |
| `~/.claude/settings.json` | merged settings | `target/home/.claude/settings.json` | `personal` |
| `~/.claude/skills` | skill view | `claude-code` | `personal` |
| `~/.codex-acme/AGENTS.md` | link | `target/home/.codex/AGENTS.md` | `acme` |
| `~/.codex-acme/config.toml` | merged settings | `target/home/.codex/config.toml` | `acme` |
| `~/.codex/config.toml` | merged settings | `target/home/.codex/config.toml` | `personal` |
| `~/.pi/agent/claude-bridge.json` | merged settings | `target/home/.pi/agent/claude-bridge.json` | `personal` |
| `~/.pi/agent/mcp.json` | merged settings | `target/home/.pi/agent/mcp.json` | `personal` |
| `~/.pi/agent/models.json` | merged settings | `target/home/.pi/agent/models.json` | `personal` |
| `~/.pi/agent/settings.json` | merged settings | `target/home/.pi/agent/settings.json` | `personal` |
<!-- inventory:agent-homes:end -->

### Managed files

Each row is a `[dotfiles]` mapping. Mappings in a `mise.df-<bundle>.toml` file apply when the profile selects that bundle. Files ending in `-macos` or `-linux`, and `mise.macos.toml` and `mise.linux.toml`, apply only on that OS.

<details>
<summary>Every mapped file</summary>

<!-- inventory:files:start -->
| Path | Source | Mode | Selected by | OS | Mapping |
| --- | --- | --- | --- | --- | --- |
| `~/.agents/AGENTS.md` | `target/home/.agents/AGENTS.md` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.agents/trait-seeds` | `target/home/.agents/trait-seeds` | symlink | `personal-extras` bundle | macOS, Linux | [`mise.df-personal-extras.toml`](./mise.df-personal-extras.toml) |
| `~/.claude/CLAUDE.md` | `target/home/.claude/CLAUDE.md` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.claude/hooks/block-claude-attribution.sh` | `target/home/.claude/hooks/block-claude-attribution.sh` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.claude/hooks/guard-rm.py` | `target/home/.claude/hooks/guard-rm.py` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.claude/hooks/rtk-rewrite.sh` | `target/home/.claude/hooks/rtk-rewrite.sh` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.codex/AGENTS.md` | `target/home/.codex/AGENTS.md` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.codex/hooks/glen-composio.sh` | `target/home/.codex/hooks/glen-composio.sh` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/ccstatusline/settings.json` | `target/home/.config/ccstatusline/settings.json` | copy | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/fish/conf.d/00-paths.fish` | `target/home/.config/fish/conf.d/00-paths.fish` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/fish/conf.d/macos-apps.fish` | `target/home/.config/fish/conf.d/macos-apps.fish` | symlink | `personal-extras` bundle | macOS | [`mise.df-personal-extras-macos.toml`](./mise.df-personal-extras-macos.toml) |
| `~/.config/fish/conf.d/mise.fish` | `target/home/.config/fish/conf.d/mise.fish` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/fish/conf.d/nanobrew.fish` | `target/home/.config/fish/conf.d/nanobrew.fish` | symlink | `personal-extras` bundle | macOS | [`mise.df-personal-extras-macos.toml`](./mise.df-personal-extras-macos.toml) |
| `~/.config/fish/conf.d/ripgrep.fish` | `target/home/.config/fish/conf.d/ripgrep.fish` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/fish/conf.d/starship.fish` | `target/home/.config/fish/conf.d/starship.fish` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/fish/conf.d/uv.env.fish` | `target/home/.config/fish/conf.d/uv.env.fish` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/fish/config.fish` | `target/home/.config/fish/config.fish` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/fish/functions/_node_global_install_blocked.fish` | `target/home/.config/fish/functions/_node_global_install_blocked.fish` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/fish/functions/cat.fish` | `target/home/.config/fish/functions/cat.fish` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/fish/functions/ccy.fish` | `target/home/.config/fish/functions/ccy.fish` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/fish/functions/ct.fish` | `target/home/.config/fish/functions/ct.fish` | symlink | `personal-extras` bundle | macOS | [`mise.df-personal-extras-macos.toml`](./mise.df-personal-extras-macos.toml) |
| `~/.config/fish/functions/cw.fish` | `target/home/.config/fish/functions/cw.fish` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/fish/functions/cxy.fish` | `target/home/.config/fish/functions/cxy.fish` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/fish/functions/d.fish` | `target/home/.config/fish/functions/d.fish` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/fish/functions/dot.fish` | `target/home/.config/fish/functions/dot.fish` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/fish/functions/gbda.fish` | `target/home/.config/fish/functions/gbda.fish` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/fish/functions/gm.fish` | `target/home/.config/fish/functions/gm.fish` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/fish/functions/ls.fish` | `target/home/.config/fish/functions/ls.fish` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/fish/functions/npm.fish` | `target/home/.config/fish/functions/npm.fish` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/fish/functions/p.fish` | `target/home/.config/fish/functions/p.fish` | symlink | `web` bundle | macOS, Linux | [`mise.df-web.toml`](./mise.df-web.toml) |
| `~/.config/fish/functions/pb.fish` | `target/home/.config/fish/functions/pb.fish` | symlink | `web` bundle | macOS, Linux | [`mise.df-web.toml`](./mise.df-web.toml) |
| `~/.config/fish/functions/pbc.fish` | `target/home/.config/fish/functions/pbc.fish` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/fish/functions/pbp.fish` | `target/home/.config/fish/functions/pbp.fish` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/fish/functions/pnpm.fish` | `target/home/.config/fish/functions/pnpm.fish` | symlink | `web` bundle | macOS, Linux | [`mise.df-web.toml`](./mise.df-web.toml) |
| `~/.config/fish/functions/pt.fish` | `target/home/.config/fish/functions/pt.fish` | symlink | `web` bundle | macOS, Linux | [`mise.df-web.toml`](./mise.df-web.toml) |
| `~/.config/fish/functions/tempd.fish` | `target/home/.config/fish/functions/tempd.fish` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/fish/functions/trash.fish` | `target/home/.config/fish/functions/trash.fish` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/gh/config.yml` | `target/home/.config/gh/config.yml` | copy | `full`, or `DOTFILES_MIGRATE_IDENTITY=1` | macOS, Linux | [`mise.df-identity.toml`](./mise.df-identity.toml) |
| `~/.config/ghostty/config` | `target/home/.config/ghostty/config` | symlink | `personal-extras` bundle | macOS, Linux | [`mise.df-personal-extras.toml`](./mise.df-personal-extras.toml) |
| `~/.config/git/attributes` | `target/home/.config/git/attributes` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/git/config-composio` | `target/home/.config/git/config-composio` | symlink | `full`, or `DOTFILES_MIGRATE_IDENTITY=1` | macOS, Linux | [`mise.df-identity.toml`](./mise.df-identity.toml) |
| `~/.config/git/config` | `target/home/.config/git/config` | symlink | `full`, or `DOTFILES_MIGRATE_IDENTITY=1` | macOS, Linux | [`mise.df-identity.toml`](./mise.df-identity.toml) |
| `~/.config/git/ignore` | `target/home/.config/git/ignore` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/hunk/config.toml` | `target/home/.config/hunk/config.toml` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/mbx/config.toml` | `target/home/.config/mbx/config.toml` | symlink | `system-engineering` bundle | Linux | [`mise.df-system-engineering-linux.toml`](./mise.df-system-engineering-linux.toml) |
| `~/.config/mise/bundles` | `target/home/.config/mise/bundles` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/mise/config.linux.toml` | `target/home/.config/mise/config.linux.toml` | symlink | every profile | Linux | [`mise.linux.toml`](./mise.linux.toml) |
| `~/.config/mise/config.toml` | `target/home/.config/mise/config.toml` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/mise/dotfiles-profile.sh` | `target/home/.config/mise/dotfiles-profile.sh` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/mise/locks` | `target/home/.config/mise/locks` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/mise/mise.linux.lock` | `target/home/.config/mise/mise.linux.lock` | symlink | every profile | Linux | [`mise.linux.toml`](./mise.linux.toml) |
| `~/.config/mise/mise.lock` | `target/home/.config/mise/mise.lock` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/mise/miserc.toml` | `.miserc.toml` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/mise/splash-disabled.toml` | `target/home/.config/mise/splash-disabled.toml` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/mise/splash-enabled.toml` | `target/home/.config/mise/splash-enabled.toml` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/mise/splash-profile.sh` | `target/home/.config/mise/splash-profile.sh` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/nvim/.gitignore` | `target/home/.config/nvim/.gitignore` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/nvim/.neoconf.json` | `target/home/.config/nvim/.neoconf.json` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/nvim/init.lua` | `target/home/.config/nvim/init.lua` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/nvim/lazyvim.json` | `target/home/.config/nvim/lazyvim.json` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/nvim/lua/config/autocmds.lua` | `target/home/.config/nvim/lua/config/autocmds.lua` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/nvim/lua/config/keymaps.lua` | `target/home/.config/nvim/lua/config/keymaps.lua` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/nvim/lua/config/lazy.lua` | `target/home/.config/nvim/lua/config/lazy.lua` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/nvim/lua/config/options.lua` | `target/home/.config/nvim/lua/config/options.lua` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/nvim/lua/plugins/colorscheme.lua` | `target/home/.config/nvim/lua/plugins/colorscheme.lua` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/nvim/lua/plugins/diffview.lua` | `target/home/.config/nvim/lua/plugins/diffview.lua` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/nvim/lua/plugins/languages.lua` | `target/home/.config/nvim/lua/plugins/languages.lua` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/nvim/spell/custom.utf-8.add` | `target/home/.config/nvim/spell/custom.utf-8.add` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/nvim/stylua.toml` | `target/home/.config/nvim/stylua.toml` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/opencode/AGENTS.md` | `target/home/.agents/AGENTS.md` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/ripgrep/config` | `target/home/.config/ripgrep/config` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/starship.toml` | `target/home/.config/starship.toml` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/systemd/user/rust-cache-maintenance.service` | `target/home/.config/systemd/user/rust-cache-maintenance.service` | symlink | `system-engineering` bundle | Linux | [`mise.df-system-engineering-linux.toml`](./mise.df-system-engineering-linux.toml) |
| `~/.config/systemd/user/rust-cache-maintenance.timer` | `target/home/.config/systemd/user/rust-cache-maintenance.timer` | symlink | `system-engineering` bundle | Linux | [`mise.df-system-engineering-linux.toml`](./mise.df-system-engineering-linux.toml) |
| `~/.config/tmux/tmux.conf` | `target/home/.config/tmux/tmux.conf` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/zsh/aliases.d/agents.zsh` | `target/home/.config/zsh/aliases.d/agents.zsh` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/zsh/aliases.d/cat.zsh` | `target/home/.config/zsh/aliases.d/cat.zsh` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/zsh/aliases.d/clipboard.zsh` | `target/home/.config/zsh/aliases.d/clipboard.zsh` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/zsh/aliases.d/coffee.zsh` | `target/home/.config/zsh/aliases.d/coffee.zsh` | symlink | `personal-extras` bundle | macOS | [`mise.df-personal-extras-macos.toml`](./mise.df-personal-extras-macos.toml) |
| `~/.config/zsh/aliases.d/dot.zsh` | `target/home/.config/zsh/aliases.d/dot.zsh` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/zsh/aliases.d/gh-keychain.zsh` | `target/home/.config/zsh/aliases.d/gh-keychain.zsh` | symlink | every profile | macOS | [`mise.macos.toml`](./mise.macos.toml) |
| `~/.config/zsh/aliases.d/git-shortcuts.zsh` | `target/home/.config/zsh/aliases.d/git-shortcuts.zsh` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/zsh/aliases.d/ls.zsh` | `target/home/.config/zsh/aliases.d/ls.zsh` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/zsh/aliases.d/nav.zsh` | `target/home/.config/zsh/aliases.d/nav.zsh` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/zsh/aliases.d/npm-guard.zsh` | `target/home/.config/zsh/aliases.d/npm-guard.zsh` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/zsh/aliases.d/pnpm.zsh` | `target/home/.config/zsh/aliases.d/pnpm.zsh` | symlink | `web` bundle | macOS, Linux | [`mise.df-web.toml`](./mise.df-web.toml) |
| `~/.config/zsh/functions/gbda` | `target/home/.config/zsh/functions/gbda` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/zsh/functions/tempd` | `target/home/.config/zsh/functions/tempd` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/zsh/functions/trash` | `target/home/.config/zsh/functions/trash` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/zsh/plugins.zsh` | `target/home/.config/zsh/plugins.zsh` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.config/zsh/session.d/ghostty.zsh` | `target/home/.config/zsh/session.d/ghostty.zsh` | symlink | `personal-extras` bundle | macOS, Linux | [`mise.df-personal-extras.toml`](./mise.df-personal-extras.toml) |
| `~/.config/zsh/session.d/tmux.zsh` | `target/home/.config/zsh/session.d/tmux.zsh` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.gemini/AGENTS.md` | `target/home/.agents/AGENTS.md` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.handy/settings_store.json` | `target/home/.handy/settings_store.json` | copy | `personal-extras` bundle | macOS | [`mise.df-personal-extras-macos.toml`](./mise.df-personal-extras-macos.toml) |
| `~/.local/bin/antislop` | `target/home/.local/bin/antislop` | symlink | every profile | macOS | [`mise.macos.toml`](./mise.macos.toml) |
| `~/.local/bin/clipboard-copy` | `target/home/.local/bin/clipboard-copy` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.local/bin/clipboard-paste` | `target/home/.local/bin/clipboard-paste` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.local/bin/coffee` | `target/home/.local/bin/coffee` | symlink | `personal-extras` bundle | macOS | [`mise.df-personal-extras-macos.toml`](./mise.df-personal-extras-macos.toml) |
| `~/.local/bin/dsp` | `target/home/.local/bin/dsp` | symlink | `personal-extras` bundle | macOS | [`mise.df-personal-extras-macos.toml`](./mise.df-personal-extras-macos.toml) |
| `~/.local/bin/git-wt` | `target/home/.local/bin/git-wt` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.local/bin/keychain-run` | `target/home/.local/bin/keychain-run` | symlink | every profile | macOS | [`mise.macos.toml`](./mise.macos.toml) |
| `~/.local/bin/lidawake` | `target/home/.local/bin/lidawake` | symlink | every profile | macOS | [`mise.macos.toml`](./mise.macos.toml) |
| `~/.local/bin/nemochonk-serve` | `target/home/.local/bin/nemochonk-serve` | symlink | every profile | macOS | [`mise.macos.toml`](./mise.macos.toml) |
| `~/.local/bin/pstack-skill` | `target/home/.local/bin/pstack-skill` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.local/bin/rust-cache-maintenance` | `target/home/.local/bin/rust-cache-maintenance` | symlink | `system-engineering` bundle | macOS, Linux | [`mise.df-system-engineering.toml`](./mise.df-system-engineering.toml) |
| `~/.local/share/dsp/monitor.py` | `target/home/.local/share/dsp/monitor.py` | symlink | `personal-extras` bundle | macOS | [`mise.df-personal-extras-macos.toml`](./mise.df-personal-extras-macos.toml) |
| `~/.local/share/dsp/README.md` | `target/home/.local/share/dsp/README.md` | symlink | `personal-extras` bundle | macOS | [`mise.df-personal-extras-macos.toml`](./mise.df-personal-extras-macos.toml) |
| `~/.local/share/lean4-skills` | `target/home/.local/share/lean4-skills` | symlink | `system-engineering` bundle | macOS, Linux | [`mise.df-system-engineering.toml`](./mise.df-system-engineering.toml) |
| `~/.local/share/proof-skills` | `target/home/.local/share/proof-skills` | symlink | `system-engineering` bundle | macOS, Linux | [`mise.df-system-engineering.toml`](./mise.df-system-engineering.toml) |
| `~/.local/share/qBittorrent/nova3/engines/eztv.py` | `target/home/Library/Application Support/qBittorrent/nova3/engines/eztv.py` | symlink | `personal-extras` bundle | Linux | [`mise.df-personal-extras-linux.toml`](./mise.df-personal-extras-linux.toml) |
| `~/.local/share/qBittorrent/nova3/engines/jackett.py` | `target/home/Library/Application Support/qBittorrent/nova3/engines/jackett.py` | copy | `personal-extras` bundle | Linux | [`mise.df-personal-extras-linux.toml`](./mise.df-personal-extras-linux.toml) |
| `~/.local/share/qBittorrent/nova3/engines/limetorrents.py` | `target/home/Library/Application Support/qBittorrent/nova3/engines/limetorrents.py` | symlink | `personal-extras` bundle | Linux | [`mise.df-personal-extras-linux.toml`](./mise.df-personal-extras-linux.toml) |
| `~/.local/share/qBittorrent/nova3/engines/one337x.py` | `target/home/Library/Application Support/qBittorrent/nova3/engines/one337x.py` | symlink | `personal-extras` bundle | Linux | [`mise.df-personal-extras-linux.toml`](./mise.df-personal-extras-linux.toml) |
| `~/.local/share/qBittorrent/nova3/engines/piratebay.py` | `target/home/Library/Application Support/qBittorrent/nova3/engines/piratebay.py` | symlink | `personal-extras` bundle | Linux | [`mise.df-personal-extras-linux.toml`](./mise.df-personal-extras-linux.toml) |
| `~/.local/share/qBittorrent/nova3/engines/solidtorrents.py` | `target/home/Library/Application Support/qBittorrent/nova3/engines/solidtorrents.py` | symlink | `personal-extras` bundle | Linux | [`mise.df-personal-extras-linux.toml`](./mise.df-personal-extras-linux.toml) |
| `~/.local/share/qBittorrent/nova3/engines/thepiratebay.py` | `target/home/Library/Application Support/qBittorrent/nova3/engines/thepiratebay.py` | symlink | `personal-extras` bundle | Linux | [`mise.df-personal-extras-linux.toml`](./mise.df-personal-extras-linux.toml) |
| `~/.local/share/qBittorrent/nova3/engines/torlock.py` | `target/home/Library/Application Support/qBittorrent/nova3/engines/torlock.py` | symlink | `personal-extras` bundle | Linux | [`mise.df-personal-extras-linux.toml`](./mise.df-personal-extras-linux.toml) |
| `~/.local/share/qBittorrent/nova3/engines/torrentproject.py` | `target/home/Library/Application Support/qBittorrent/nova3/engines/torrentproject.py` | symlink | `personal-extras` bundle | Linux | [`mise.df-personal-extras-linux.toml`](./mise.df-personal-extras-linux.toml) |
| `~/.local/share/qBittorrent/nova3/engines/torrentscsv.py` | `target/home/Library/Application Support/qBittorrent/nova3/engines/torrentscsv.py` | symlink | `personal-extras` bundle | Linux | [`mise.df-personal-extras-linux.toml`](./mise.df-personal-extras-linux.toml) |
| `~/.pi/agent/AGENTS.md` | `target/home/.agents/AGENTS.md` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.pi/agent/agents` | `target/home/.pi/agent/agents` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.pi/agent/extensions/subagent` | `target/home/.pi/agent/extensions/subagent` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.pi/agent/prompts/bro.md` | `target/home/.pi/agent/prompts/bro.md` | symlink | `personal-extras` bundle | macOS, Linux | [`mise.df-personal-extras.toml`](./mise.df-personal-extras.toml) |
| `~/.pi/agent/prompts/potetomode.md` | `target/home/.pi/agent/prompts/potetomode.md` | symlink | `personal-extras` bundle | macOS, Linux | [`mise.df-personal-extras.toml`](./mise.df-personal-extras.toml) |
| `~/.ssh/config` | `target/home/.ssh/config` | template | `full`, or `DOTFILES_MIGRATE_IDENTITY=1` | macOS, Linux | [`mise.df-identity.toml`](./mise.df-identity.toml) |
| `~/.uv/uv.toml` | `target/home/.uv/uv.toml` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.zprofile` | `target/home/.zprofile` | template | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.zshenv` | `target/home/.zshenv` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/.zshrc` | `target/home/.zshrc` | symlink | every profile | macOS, Linux | [`mise.toml`](./mise.toml) |
| `~/Library/Application Support/com.pais.handy/settings_store.json` | `target/home/.handy/settings_store.json` | copy | `personal-extras` bundle | macOS | [`mise.df-personal-extras-macos.toml`](./mise.df-personal-extras-macos.toml) |
| `~/Library/Application Support/mbx/config.toml` | `target/home/.config/mbx/config.toml` | symlink | `system-engineering` bundle | macOS | [`mise.df-system-engineering-macos.toml`](./mise.df-system-engineering-macos.toml) |
| `~/Library/Application Support/qBittorrent/nova3/engines/eztv.py` | `target/home/Library/Application Support/qBittorrent/nova3/engines/eztv.py` | symlink | `personal-extras` bundle | macOS | [`mise.df-personal-extras-macos.toml`](./mise.df-personal-extras-macos.toml) |
| `~/Library/Application Support/qBittorrent/nova3/engines/jackett.py` | `target/home/Library/Application Support/qBittorrent/nova3/engines/jackett.py` | copy | `personal-extras` bundle | macOS | [`mise.df-personal-extras-macos.toml`](./mise.df-personal-extras-macos.toml) |
| `~/Library/Application Support/qBittorrent/nova3/engines/limetorrents.py` | `target/home/Library/Application Support/qBittorrent/nova3/engines/limetorrents.py` | symlink | `personal-extras` bundle | macOS | [`mise.df-personal-extras-macos.toml`](./mise.df-personal-extras-macos.toml) |
| `~/Library/Application Support/qBittorrent/nova3/engines/one337x.py` | `target/home/Library/Application Support/qBittorrent/nova3/engines/one337x.py` | symlink | `personal-extras` bundle | macOS | [`mise.df-personal-extras-macos.toml`](./mise.df-personal-extras-macos.toml) |
| `~/Library/Application Support/qBittorrent/nova3/engines/piratebay.py` | `target/home/Library/Application Support/qBittorrent/nova3/engines/piratebay.py` | symlink | `personal-extras` bundle | macOS | [`mise.df-personal-extras-macos.toml`](./mise.df-personal-extras-macos.toml) |
| `~/Library/Application Support/qBittorrent/nova3/engines/solidtorrents.py` | `target/home/Library/Application Support/qBittorrent/nova3/engines/solidtorrents.py` | symlink | `personal-extras` bundle | macOS | [`mise.df-personal-extras-macos.toml`](./mise.df-personal-extras-macos.toml) |
| `~/Library/Application Support/qBittorrent/nova3/engines/thepiratebay.py` | `target/home/Library/Application Support/qBittorrent/nova3/engines/thepiratebay.py` | symlink | `personal-extras` bundle | macOS | [`mise.df-personal-extras-macos.toml`](./mise.df-personal-extras-macos.toml) |
| `~/Library/Application Support/qBittorrent/nova3/engines/torlock.py` | `target/home/Library/Application Support/qBittorrent/nova3/engines/torlock.py` | symlink | `personal-extras` bundle | macOS | [`mise.df-personal-extras-macos.toml`](./mise.df-personal-extras-macos.toml) |
| `~/Library/Application Support/qBittorrent/nova3/engines/torrentproject.py` | `target/home/Library/Application Support/qBittorrent/nova3/engines/torrentproject.py` | symlink | `personal-extras` bundle | macOS | [`mise.df-personal-extras-macos.toml`](./mise.df-personal-extras-macos.toml) |
| `~/Library/Application Support/qBittorrent/nova3/engines/torrentscsv.py` | `target/home/Library/Application Support/qBittorrent/nova3/engines/torrentscsv.py` | symlink | `personal-extras` bundle | macOS | [`mise.df-personal-extras-macos.toml`](./mise.df-personal-extras-macos.toml) |
| `~/Library/LaunchAgents/com.jkomyno.rust-cache-maintenance.plist` | `target/home/Library/LaunchAgents/com.jkomyno.rust-cache-maintenance.plist` | template | `system-engineering` bundle | macOS | [`mise.df-system-engineering-macos.toml`](./mise.df-system-engineering-macos.toml) |
<!-- inventory:files:end -->

</details>

## Machine-local state

Setup and the tools it installs also write these files. None of them is tracked, so each machine keeps its own. When you delete a work context from `contexts.toml` and run `just context`, it deletes the files that [`contexts.py`](./scripts/dotfiles/contexts.py) generated for that context. The context's agent homes and worktrees stay.

| Path | Written by | Holds | To reset or remove |
| --- | --- | --- | --- |
| `~/.config/dotfiles/profile` | `setup.sh` and `just configure` | The profile on the first line, then any extra bundles | `just configure` or `bash setup.sh --profile NAME` replaces it. Without it, setup asks again in a terminal and uses `full` otherwise. |
| `~/.config/dotfiles/contexts.toml` | `just context add`, the setup questions, or you | The machine's own [work contexts](#work-contexts). They add to `vendor/dotfiles-private/contexts.toml` and replace its contexts that have the same name. | Delete a `[contexts.NAME]` table, then run `just context`. |
| `vendor/skills-private`, `vendor/dotfiles-private` in the checkout | `install:common:private`, `just private` and `just update`, when GitHub serves them | Checkouts of the private skills and the private work contexts | `git submodule deinit vendor/NAME`. Commit and push any changes there first. |
| `~/.config/dotfiles/contexts.state.json` | `contexts.py` | The files `contexts.py` generated, so it can delete them later | `just context` deletes it once no generated file is left. |
| `<root>/.config/mise/conf.d/dotfiles-context.toml` | `contexts.py`, which also trusts it in mise | `CLAUDE_CONFIG_DIR`, `CODEX_HOME` and `DOTFILES_CONTEXT` for everything under the context's root | Delete the context, then run `just context`. |
| `~/.config/git/contexts.gitconfig` | `contexts.py` | One `includeIf` per context root and Git file, included last by the tracked Git config | Delete the context, then run `just context`. |
| `~/.config/git/contexts.d/NAME` | `contexts.py`, for a context with `git_email` | That context's commit email | Delete the context, then run `just context`. |
| `~/.config/git/config.local` | `install:common:gh` from the GitHub account, or you | The commit identity and other machine-local Git settings | Edit it with `git config --file ~/.config/git/config.local`. |
| `~/.config/git/config-composio-signing`, `~/.config/git/allowed_signers` | `install:common:git-signing` | SSH commit-signing settings for this machine's public key | Run `mise run install:common:git-signing` to regenerate them. |
| `~/.ssh/id_ed25519`, `~/.ssh/id_ed25519.pub` | `install:common:ssh`, when no supported key exists | This machine's SSH key, which `install:common:gh` uploads to GitHub | Setup never removes it. |
| `~/.ssh/config.local` | You | Per-host SSH settings, included by the managed `~/.ssh/config` | Edit or delete it. |
| `~/.claude-NAME`, `~/.codex-NAME` | `contexts.py` creates them, the agent reconciler fills them, and `just auth` signs in | A work context's Claude Code and Codex settings, skills, logins and history | Deleting the context keeps them. Delete the folders by hand. |
| `~/.worktrees`, `<root>/.worktrees` | `contexts.py` creates them, and `git wt` fills them | [Worktrees](#worktrees) of personal repositories and of each work context's repositories | Remove each worktree with `git wt rm`, then delete the empty folder. |
| `.skills-compose.json` in each skill view | The skill composer | The skills it wrote, so a later compose replaces only those | Keep it. Without it, compose treats its own copies as host-owned and stops. |
| `${XDG_CACHE_HOME:-~/.cache}/pstack` | `pstack-skill`, on first use | The pinned pstack checkout | Delete it. The next use downloads it again. |

## What setup does

The root [`setup.sh`](./setup.sh) is intentionally small:

1. Requires `curl`.
2. On macOS, keeps sudo alive for the first run and optionally sets the computer name.
3. Fetches this repository into `~/work/me/.dotfiles`.
4. Installs or finds the pinned standalone `mise` binary.
5. Runs the staged mise setup order from `scripts/dotfiles/mise-setup-staged.sh`.

The staged setup runs the [setup steps](#setup-steps) in order and skips the ones this machine's profile and OS do not select. In the `full` profile, the GitHub step signs in when a terminal is attached, then sets the Git identity and uploads the SSH key. The nanobrew step runs `sudo nb init` when the `/opt/nb` link that relocated bottles need is missing.

On Linux, `apt` owns OS prerequisites such as zsh, system Python 3 for the bootstrap helpers, build libraries, SSH, and `trash-cli`. Mise owns development runtimes and portable CLI tools, including `fish`, `ffmpeg`, and `ttyd`. If you skip the Linux package step, provide its prerequisites yourself. Desktop Linux configuration, GUI application installation, Tailscale provisioning, and package managers other than Debian `apt` are outside this repository's scope.

macOS user preferences live in [`install/macos/common/defaults.sh`](./install/macos/common/defaults.sh) and are applied through the staged setup task `install:macos:defaults`. The script handles repeatable user-level defaults by default, including a Dock that shows only running applications; clearing saved Dock pins and sudo-backed power/login settings are explicit opt-ins. Per-device machine identity is set once by [`setup.sh`](./setup.sh), defaulting to `Alberto's MacBook Pro`.

## Authentication

Setup never stores CLI credentials. `gh` keeps its token in the system keyring, while `codex` and `claude` use browser OAuth tied to a subscription. None of that belongs in a git checkout, so signing in happens on each machine. In the `full` profile, setup signs in to `gh` itself when it runs in a terminal (skip with `DOTFILES_SKIP_GH_LOGIN=1`). [`scripts/dotfiles/auth.sh`](./scripts/dotfiles/auth.sh) covers `codex`, `claude`, and a `gh` sign-in that was skipped:

```sh
just auth          # log in to gh, codex, and claude (skips any already authenticated)
just auth-check    # report status only; never launches a login flow
```

`just auth` is idempotent. It leaves an authenticated tool untouched and skips a tool that is not installed yet. `just doctor` reports the same status as warnings (authentication is a manual step, never a hard failure). Once `gh` is authenticated, re-running the GitHub setup step (`mise run install:common:gh`, part of staged setup) sets the Git identity, uploads your SSH key for authentication and signing, and installs the configured `gh` extensions.

## Repository layout

Shell scripts live in three trees, and each tree has one job:

- [`install/`](./install) holds first-run provisioning scripts and package bundles. Scripts can be invoked directly, though some require tools installed by earlier setup steps.
- [`tasks/`](./tasks) holds thin [mise task](https://mise.jdx.dev/tasks/) wrappers, a few lines each, that `exec` into `install/` or `scripts/dotfiles/`. They exist only to give scripts stable task names (`install:common:git`, `setup:staged`), declared dependencies, and a place in the staged setup order. No logic lives here.
- [`scripts/dotfiles/`](./scripts/dotfiles) holds repeatable maintenance and diagnostics (`doctor.sh`, `update.sh`, `versions.sh`), each exposed as a `Justfile` recipe. These run for the life of the machine, not just at first setup.

## Tool ownership

[`target/home/.config/mise/config.toml`](./target/home/.config/mise/config.toml) is the shared source of truth for language runtimes and command-line development tools. It includes one fragment per bundle from [`bundles/`](./target/home/.config/mise/bundles). [`config.linux.toml`](./target/home/.config/mise/config.linux.toml) adds fish on Linux and includes the Linux-only `personal-extras` fragment, which adds ttyd. The staged setup uses the profile-aware dotfiles helper to expose the active profile under `~/.config/mise/`.

Git and GitHub configuration lives under [`target/home/.config/git`](./target/home/.config/git) and [`target/home/.config/gh/config.yml`](./target/home/.config/gh/config.yml). GitHub CLI authentication state is intentionally not tracked; `gh` stores tokens in the system credential store and `~/.config/gh/hosts.yml`. The commit identity is not tracked either. The tracked Git config sets `user.useConfigOnly` and includes the unmanaged `~/.config/git/config.local`, which the GitHub setup script fills in from the signed-in account when the machine has no identity. It then includes `~/.config/git/contexts.gitconfig`, which [work contexts](#work-contexts) generate. In the `full` profile, setup generates an Ed25519 SSH key labelled `user@host` when no keypair exists (override with `SSH_KEY_COMMENT`), and the GitHub setup script uploads the public key for authentication and signing once `gh` is signed in.

[`install/macos/common/nanobrew-casks.Brewfile`](./install/macos/common/nanobrew-casks.Brewfile) owns GUI apps and fonts. [`install/macos/common/nanobrew-formulae.Brewfile`](./install/macos/common/nanobrew-formulae.Brewfile) holds only packages that mise cannot install well. fish needs a stable login-shell path, ttyd has no macOS arm64 release outside Homebrew, and tailscale needs a root daemon.

Do not install the same CLI in both mise and nanobrew.

On macOS, mise installs GNU coreutils (`conda:coreutils`) and exposes only `timeout`, preserving the system's other utilities. It works in scripts as `timeout 30s command`; use `timeout -k 5s 30s command` to force termination if the command ignores the initial signal. Linux uses its system GNU `timeout`. The default timeout exit code is 124 (137 if the kill-after signal is needed).

## Agent configuration

Coding-agent configuration follows a shared-canonical-plus-adapters layout inspired by [shunk031/dotfiles](https://github.com/shunk031/dotfiles):

- [`target/home/.agents`](./target/home/.agents) contains the shared instructions (`AGENTS.md`) and trait seeds. Skills are not vendored here; see [Agent skills](#agent-skills).
- Antigravity CLI (`agy`) and OpenCode (`opencode`) are mise tools. Their global `AGENTS.md` files at `~/.gemini/AGENTS.md` and `~/.config/opencode/AGENTS.md` link to the shared instructions.
- [`target/home/.claude`](./target/home/.claude) supplies the selected fields for Claude Code's global `settings.json`, plus `CLAUDE.md` (which imports `~/.agents/AGENTS.md`), and hooks. Claude's `~/.claude/skills` remains a real, host-owned directory because plugins and local tools install their own skills there; the composed skills are added beside those entries without replacing them. The plugins that `settings.json` enables are made reproducible by [`install/common/agents.sh`](./install/common/agents.sh), which reads [`scripts/dotfiles/agent-plugins.json`](./scripts/dotfiles/agent-plugins.json) and registers each marketplace and installs each plugin. It runs during staged setup and on `just update plugins`, and skips gracefully when the `claude` CLI is not installed yet.
- [`target/home/.codex`](./target/home/.codex) supplies the initial `~/.codex/config.toml`, reconciles managed MCP servers on later applies, and deploys `AGENTS.md` (which defers to `~/.agents/AGENTS.md`). The Codex CLI itself is provisioned via mise (`npm:@openai/codex`). Codex scans `~/.agents/skills/` natively (its own `~/.codex/skills/` location is deprecated upstream). Codex plugins declared in [`scripts/dotfiles/agent-plugins.json`](./scripts/dotfiles/agent-plugins.json) are also converged by `install/common/agents.sh`.
- [`target/home/.pi`](./target/home/.pi) supplies Pi's managed package sources and a first-party `subagent` extension (`~/.pi/agent/extensions/subagent`) whose agents are the markdown files in `~/.pi/agent/agents`; mise installs the standalone pi release (`github:earendil-works/pi`), which includes its runtime and works independently of project Node versions. Pi auto-discovers `~/.agents/skills`.

### Work contexts

A work context gives one folder tree its own agent skills, plugins and Git identity. Everything outside every context's folder belongs to the implicit `personal` context, which uses the machine's bundles and the usual `~/.claude` and `~/.codex`. You can have several work contexts at once. They live in TOML files outside this public repository, which [`contexts.py`](./scripts/dotfiles/contexts.py) reads like this:

1. When `DOTFILES_CONTEXTS_FILE` is set, the file it names, and nothing else.
2. Otherwise `vendor/dotfiles-private/contexts.toml`, from the private jkomyno/dotfiles-private repository, when that submodule is checked out. Every machine with access gets the same contexts from GitHub.
3. Plus the machine-local, untracked `~/.config/dotfiles/contexts.toml`. Its contexts add to the private ones, and replace any with the same name.

Without any of them nothing changes. `just context source` prints the file in use and the local file read on top of it, and `just context which` and `just context --plan` name them too. For example, with `acme` standing in for an employer:

```toml
[contexts.acme]
root = "~/work/acme"                         # required; no root may contain another or HOME
git_config = ["~/.config/git/config-acme"]   # optional Git files included inside the root
git_email = "me@acme.example"                # optional identity inside the root
bundles = ["web"]                            # optional bundles whose skills and plugins acme gets
skills = ["acme-pr"]                         # optional extra niche skills, as patterns
worktrees = ".worktrees"                     # optional worktree root, inside root or absolute
```

[`scripts/dotfiles/contexts.py`](./scripts/dotfiles/contexts.py) applies the file. For each context it writes `<root>/.config/mise/conf.d/dotfiles-context.toml`, which sets `CLAUDE_CONFIG_DIR=~/.claude-acme`, `CODEX_HOME=~/.codex-acme` and `DOTFILES_CONTEXT=acme`, and marks it trusted in mise. A mise-activated shell in the root or any folder below it, nested repositories included, starts `claude` and `codex` with that context's homes. It also writes `~/.config/git/contexts.gitconfig`, which the tracked Git config includes after `config.local`, so the context's identity wins inside its root. Each `git_config` file gets its own `includeIf`. List every file a context needs, such as a generated signing file, rather than including one from another. git-twig creates worktrees with stock Git, without copy-on-write, in every repository while any conditional include nests another include. Every generated file starts with a header, and removing a context deletes only the files that still carry it. The agent homes stay, with their logins and history.

[`claude-skill-links.sh`](./scripts/dotfiles/claude-skill-links.sh) composes each context's Claude Code home from essentials, the context's bundles and its `skills`, and links its `CLAUDE.md`. Codex always reads the shared `~/.agents/skills`, so that view holds every context's skills, and each Codex home's `config.toml` disables the ones its context did not select. Pi and OpenCode read the shared view as is, so they see every context's skills.

Setup's `--context` options write to the local file, replacing tables with the same name, so they apply even on a machine with the private checkout. `just context add` and the setup questions write to the file in use. When that is the private checkout, they print the `git` commands that commit and push the change there. Nothing is pushed for you, and the push goes over SSH. The checkout follows `origin/main` of the private repository, not the pointer committed here, so a contexts edit never needs a commit in this repository, and `git status` here ignores that pointer. `just update` and `just private` fast-forward the checkout. They leave it alone with a warning while it has uncommitted changes or commits that `origin/main` lacks.

| Task | Command |
| --- | --- |
| Check out the private contexts on this machine | `just private` |
| Show which contexts file is in use | `just context source` |
| Add a context | `just context add acme ~/work/acme --git-email me@acme.example --bundle web` |
| Apply contexts, then the agent views and plugins | `just context && just update self` |
| Sign in to a new context's homes | `just auth` |
| Show which context, homes and worktree root a folder gets | `just context which ~/work/acme/repo` |
| Preview without changing anything | `just context --plan` |
| Answer the setup questions again | `just configure` |

The context comes from the shell's environment. Apps launched outside a mise-activated shell, such as the Claude desktop app or an editor opened from the Dock, use the personal homes.

### Worktrees

Create every worktree with `git wt new <branch> [<base>]` and remove it with `git wt rm <path>`. [`git wt`](./target/home/.local/bin/git-wt) does both with [git-twig](https://github.com/leostera/git-twig), which clones the checked-out files copy-on-write on APFS and reflink filesystems. A worktree goes to `<worktree root>/<repo>/<branch>`, where `<repo>` is the folder name of the main checkout and each `/` in the branch becomes `-`. The worktree root belongs to the context that owns the main checkout. A work context uses `<root>/.worktrees` unless its `worktrees` key says otherwise, and everything else uses `~/.worktrees`. `just context` creates the roots, and `just context worktree-root PATH` prints one.

| Task | Command |
| --- | --- |
| Create a branch and its worktree, printing only the path | `git wt new feat/x [base]` |
| Print where a branch's worktree goes | `git wt path feat/x` |
| Remove a worktree and keep its branch | `git wt rm ~/.worktrees/repo/feat-x` |
| Plan moving existing worktrees into the layout, then move them | `git wt adopt`, then `git wt adopt --yes` |

The base defaults to origin's default branch, else `HEAD`, and the new branch tracks no remote. `git wt new` refuses a branch or destination that already exists. It also sets the repository's `twig.worktreesDir`, so a plain `git twig new -b <branch>` lands in the same place. `git wt rm` leaves a worktree with changes in place, because it never passes `--force`. `git wt adopt` moves a repository's linked worktrees with `git twig move`, nested ones first. It skips locked and detached worktrees and the ones the Codex app and Claude Code manage (`$CODEX_HOME/worktrees`, `~/.codex*/worktrees` and `.claude/worktrees`) unless given `--include-app`. It never moves the main checkout.

The tracked Claude `settings.json` registers `WorktreeCreate` and `WorktreeRemove` hooks that run `git wt claude-hook`, and the agent reconciler merges them into every context's Claude home. `claude --worktree`, agents with worktree isolation and background sessions then get a `worktree-<name>` branch in the layout instead of `.claude/worktrees`. The remove hook keeps a worktree that has uncommitted changes or commits on no remote branch, and never deletes the branch. Claude Code does not copy `.worktreeinclude` files into hook-created worktrees.

The shared instructions in [`~/.agents/AGENTS.md`](./target/home/.agents/AGENTS.md) tell every agent to use `git wt` rather than `git worktree add`, including when a skill or plugin describes its own worktree steps. That covers the Codex CLI and Pi, which have no worktree command of their own. The Codex desktop app creates its worktrees under `$CODEX_HOME/worktrees` and has no hook for it. Choose its location in the app under Settings > Worktrees > Worktree root. That is one global root, not one per context, so `git wt` does not manage those worktrees.

git-twig falls back to stock Git, without copy-on-write, for Git configuration it cannot reproduce. `TWIG_TRACE=1 git wt new <branch>` prints the reason. `just git-wt-check` exercises the layout, the hooks and `adopt` in temporary homes and, on macOS, requires a native clone.

### Dev server URLs

[portless](https://github.com/vercel-labs/portless) gives each dev server a stable `https://<name>.localhost` URL instead of a port. Mise installs it in `essentials`. The shared instructions tell every agent to start servers with `portless run <command>` or the repository's dev script and to read URLs with `portless get <name>`. In a linked worktree, portless prefixes the hostname with the branch name, so each `git wt` worktree of an app gets its own URL. The corpus `portless` niche skill, adapted from upstream together with its OAuth notes, appears when the CLI is on `PATH`.

The last setup step, `install:common:portless-trust`, runs `portless trust` on every profile. It creates the local certificate authority and adds it to the system trust store, so `https://<name>.localhost` URLs work without a certificate warning. It can ask for `sudo` or, on macOS, for an authorization dialog. Once the authority is trusted, the step returns without asking. It skips with a note when portless is not installed yet, or when it has no terminal and `sudo` needs a password. When the macOS prompt times out because nobody answered it, the step waits in the terminal: press Enter to try again, or type `skip`. Skip it entirely with `DOTFILES_SKIP_PORTLESS_TRUST=1`. Whenever it does not finish, setup ends by listing `portless trust` among the commands left for you to run. On Linux, Chrome also reads its own NSS database, which portless updates only when `certutil` is installed.

The proxy listens on port 443, and starting it needs `sudo`, which an agent without a terminal cannot answer. `portless service install` starts the proxy at boot so agents never have to.

```sh
portless trust             # trust the local CA when setup skipped it
portless service install   # optional: start the proxy at boot
portless doctor            # check the proxy, routes, and CA trust
```

### Agent skills

Every skill comes from two repositories, pinned as submodules:

| Submodule | Repository | Holds |
| --- | --- | --- |
| [`vendor/skills`](./vendor/skills) | [jkomyno/skills](https://github.com/jkomyno/skills), public | All personal skills, plus third-party skills condensed into them or carried as tool-specific `niche/` skills with their attribution |
| `vendor/skills-private` | jkomyno/skills-private, private, optional | Skills that stay private (Composio work skills), layered on the public corpus as an overlay |

Five general-purpose routers are globally available (`build`, `review`, `write`, `think`, and `ml`). Each router loads an atomic skill for the task. `skill-corpus` and its maintenance routes live in the skills checkout. Tool-specific niche skills appear when their CLI is on `PATH` or a selected bundle asks for them in the [niche catalog](./scripts/dotfiles/agent-skills.json). Dotfiles excludes AWS skills and keeps the AWS CLI in the system-engineering bundle. Loaders such as `pstack`, `bro`, `potetomode`, and `lean4` stay explicit-only. `pstack`, `bro`, and `potetomode` belong to `essentials`, so every profile and work context has them; `lean4` and `proof-skills` belong to the system-engineering bundle.

[`scripts/dotfiles/claude-skill-links.sh`](./scripts/dotfiles/claude-skill-links.sh) invokes the corpus composer with the dotfiles selection once per view. The Codex view goes to `~/.agents/skills`, which Codex, Pi, and OpenCode read. The Claude Code view goes to `~/.claude/skills`, and to `~/.claude-<name>/skills` for each [work context](#work-contexts). The [coding agents](#coding-agents) tables list every view and merged settings file. Compose writes copies with each harness's hide flags and addenda applied, records what it wrote in `.skills-compose.json`, and replaces only directories it created. It stops if a host-owned skill has the same name as a corpus skill. The first apply checks out `vendor/skills` if it is missing and removes the per-skill links that the earlier linker created.

| Task | Command |
| --- | --- |
| Use the private overlay on this machine | `just private` (old name: `just skills-private`) |
| Move both submodules to their latest `main` and recompose | `just update skills` (then commit the submodule pointers) |
| Preview drift without changing anything | `just update-check` |
| Compose from a working checkout instead of the submodule | `DOTFILES_SKILLS_SOURCE=~/work/me/skills scripts/dotfiles/claude-skill-links.sh` |

Edit skills in the corpus repositories, never in the composed copies under `$HOME`. Each repository has its own lint, evals, and attribution checks (`mise run check`). To bring in a third-party skill, use the corpus's `add` command, which stages it with its attribution and an overlap report. Plugin-delivered skills stay host-specific.

The shared trait seeds at `~/.agents/trait-seeds` still inform agents; the [`traits-review`](https://github.com/jkomyno/skills) skill is currently excluded from the composed views. See [Traits from coding history](./docs/traits.md) for the seeds and review limits.

[pstack](https://github.com/backnotprop/pstack) is available through a small explicit-only loader skill from the corpus: `$pstack how Explain the auth flow` in Codex, `/pstack how Explain the auth flow` in Claude Code, or `/skill:pstack how Explain the auth flow` in pi. With no skill name, it opens pstack's help skill. The `bro` and `potetomode` shortcuts load upstream `bro` and `poteto-mode` directly:

| Agent | Plain-language rewrite | Poteto mode |
| --- | --- | --- |
| Claude Code | `/bro` | `/potetomode <task>` |
| pi | `/bro` or `/skill:bro` | `/potetomode <task>` or `/skill:potetomode <task>` |
| Codex | `$bro` | `$potetomode <task>` |

Codex also lists both shortcuts in `/skills`. Pi's bare slash commands are prompt templates managed individually under `~/.pi/agent/prompts`. Only the three small loaders are discoverable at startup. The upstream skills and their instructions stay outside discovery until requested. All loaders remain explicit-only. The complete collection is downloaded at a pinned revision on first use and cached with its bundled dependencies. Later uses work offline.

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

Per-idea reference corpora (pinned shallow clones of upstream repositories, blog-post snapshots, and agent-written digests) live under `~/.jk/ideas/<name>` and are managed by the `jk` CLI (the `jk-cli` skill is currently excluded from the composed views). Projects opt in through an `AGENTS.local.md` at the repository root (hidden by the global gitignore and read by every harness via the shared `AGENTS.md`), so reference material never appears in a project's git history. `~/.jk` is machine state owned by the `jk` CLI and is not managed by these dotfiles.

## Always-on background services

A few tools need a long-lived process that survives logout and reboot. On macOS, the repository uses launchd. On Linux, it uses systemd user services with lingering. Each service definition is tracked, and the same `just` command manages it on both platforms.

| Service | Kind | Started at setup by | Manage | Bound to |
| --- | --- | --- | --- | --- |
| **tailscaled** | system LaunchDaemon (root) | `install:macos:tailscale` | `just tailscale` | tailnet |
| **Rust cache maintenance** | scheduled user job | `install:common:rust-cache` | `just rust-cache` | managed mbx cache |

- **tailscaled** is a root system daemon installed by Homebrew (`tailscaled install-system-daemon`); it needs sudo once and is not a mise tool. See [Remote access](#remote-access-tailscale-and-screen-sharing).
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
journalctl --user -u rust-cache-maintenance.service
```

On macOS, logs remain under `~/Library/Logs/`.

## Remote machines: Touch ID SSH and passwordless sudo

Two optional conveniences for driving another Mac (for example over `ssh`):

- **Touch ID for SSH.** [Secretive](https://github.com/maxgoedjen/secretive) stores an SSH key in the Secure Enclave and gates every use behind Touch ID. Only the `secretive` cask is tracked; the per-host wiring lives in the unmanaged `~/.ssh/config.local` (a global `IdentityAgent` would hijack every host), so a fresh machine is unaffected until you opt a host in. [`docs/touchid-ssh.md`](./docs/touchid-ssh.md) walks through the setup.
- **Passwordless sudo.** To stop `sudo` prompting on a machine you administer often, [`install/macos/common/sudoers-nopasswd.sh`](./install/macos/common/sudoers-nopasswd.sh) installs a `visudo`-validated `/etc/sudoers.d` drop-in:

  ```sh
  just nopasswd-sudo            # enable for the current user (needs your password once)
  just nopasswd-sudo --check    # report whether it is active
  just nopasswd-sudo --remove   # undo
  ```

  This is a deliberate security trade-off. Anyone with a shell as your user then has root without a password, so it is strictly opt-in. It stays a no-op inside staged setup unless `DOTFILES_ENABLE_NOPASSWD_SUDO=1` is set. macOS Touch ID (`pam_tid`) cannot authorize `sudo` inside an SSH session, so passwordless sudo, not Touch ID, is the way to silence remote sudo prompts.

## Remote access: Tailscale and Screen Sharing

Two layers reach a Mac you drive remotely. Tailscale gives private connectivity, and Screen Sharing runs over the tailnet, so nothing is exposed publicly.

- **Tailscale (headless daemon).** The `tailscale` Homebrew formula ships `tailscale` and `tailscaled`; it lives in [`nanobrew-formulae.Brewfile`](./install/macos/common/nanobrew-formulae.Brewfile) rather than mise because it needs a root LaunchDaemon, not just a versioned CLI. Staged setup runs [`install/macos/common/tailscale.sh`](./install/macos/common/tailscale.sh), which installs the `tailscaled` system daemon (`install-system-daemon`, needs sudo once) and then guides joining your tailnet. Authentication is interactive by design (browser SSO), so, like `just auth`, it is a manual step. Run `tailscale up`, or set `TAILSCALE_AUTHKEY` to join non-interactively. Re-run any time with `just tailscale`; skip in setup with `DOTFILES_SKIP_TAILSCALE=1`.

  ```sh
  just tailscale        # (re)install the daemon and guide `tailscale up`
  tailscale up          # join the tailnet (opens a browser login URL)
  ```

- **Screen Sharing (native mac-to-mac VNC, opt-in).** [`install/macos/common/screen-sharing.sh`](./install/macos/common/screen-sharing.sh) uses Apple's `kickstart` to activate the Remote Management agent (which serves Screen Sharing) and grant access to all local users, so another Mac connects over `vnc://` and signs in with this machine's account password. It is Apple-to-Apple only. Legacy plaintext VNC stays disabled. `kickstart` (not a bare `launchctl` load) is required so access is actually configured; enable deactivates and then activates the agent, which is the headless form of Apple's "disable and re-enable" recovery. Because remote screen access widens the attack surface, it is strictly opt-in and never runs during staged setup.

  ```sh
  just screen-sharing            # enable (needs sudo once)
  just screen-sharing --check    # report whether it is enabled
  just screen-sharing --remove   # disable
  ```

  Then, from another Mac, choose Finder > Go > Connect to Server, enter `vnc://<tailscale-ip>`, and log in. On macOS 14 and newer, the Screen Recording and Control entitlement is TCC-gated and cannot be granted from the CLI. If a client connects but the screen is black or refused, turn Screen Sharing on once in System Settings > General > Sharing on the target Mac. That one grant needs the GUI or MDM. The script handles everything else.

## API keys and environment variables

I keep API keys and tokens in Keyshroud's encrypted vault. Mise installs the CLI. I use `keyshroud env` to see which variable names are available, then give each trusted command only the keys it needs. See the [Keyshroud documentation](https://github.com/dinhkarate/keyshroud).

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

[`docs/shortcuts.md`](./docs/shortcuts.md) lists every keybinding and shell shortcut this repo configures for tmux, Neovim/LazyVim, Ghostty, and zsh/fish.

## Changing these dotfiles

Most changes touch three things: the tracked source, the ownership manifest, and
the check that proves the manifest still works. Keep those in the same change, and run `just readme` so the generated tables follow. `just doctor` fails while a table is stale.

- **Managed dotfiles.** Edit files under [`target/home`](./target/home), then add or update the matching `[dotfiles]` entry in [`mise.toml`](./mise.toml), [`mise.macos.toml`](./mise.macos.toml), or [`mise.linux.toml`](./mise.linux.toml). Use `mise.df-<bundle>.toml` and `mise.df-<bundle>-<os>.toml` for optional targets. For copy or template targets, update [`scripts/dotfiles/mise-dotfiles-check.sh`](./scripts/dotfiles/mise-dotfiles-check.sh) when the rendered content matters. Verify with `just dotfiles-check`, and use `just diff` to preview the current `$HOME`.
- **Setup steps.** Put first-run machine logic in [`install/`](./install), add a thin wrapper under [`tasks/`](./tasks), and wire the order in [`scripts/dotfiles/mise-setup-staged.sh`](./scripts/dotfiles/mise-setup-staged.sh). Inspect it with `just setup-plan`. Document new prerequisites or options, then verify with `just tasks-check` and `just setup-smoke`.
- **Tools and apps.** Put portable language runtimes and CLI tools in [`target/home/.config/mise/config.toml`](./target/home/.config/mise/config.toml). Use its bundle fragments for declarations. Put Linux-only tools in the platform config or its includes in [`config.linux.toml`](./target/home/.config/mise/config.linux.toml). Put macOS GUI apps and fonts in [`install/macos/common/nanobrew-casks.Brewfile`](./install/macos/common/nanobrew-casks.Brewfile). Use [`install/macos/common/nanobrew-formulae.Brewfile`](./install/macos/common/nanobrew-formulae.Brewfile) only when mise has no practical backend. Verify ownership with `just packages`, and use `just versions` or `just versions-update` for lockfiles.
- **Agent configuration.** Put shared instructions under [`target/home/.agents`](./target/home/.agents) and skills in jkomyno/skills (or skills-private), then move the `vendor/` submodule pointer. Declare Claude and Codex plugin installation in [`scripts/dotfiles/agent-plugins.json`](./scripts/dotfiles/agent-plugins.json), and keep Claude's enabled plugin IDs in [`target/home/.claude/settings.json`](./target/home/.claude/settings.json) synchronized. Verify with `just dotfiles-check`, `just update-check plugins`, and JSON validation for edited JSON files.
- **Bootstrap and machine state.** Treat [`setup.sh`](./setup.sh), [`install/common/mise.sh`](./install/common/mise.sh), and [`install/macos/common/defaults.sh`](./install/macos/common/defaults.sh) as real machine mutators. Start with non-mutating proof: `just setup-plan`, `just setup-smoke`, `just git-signing-check`, and `bash -n` for changed shell scripts. Use a separate macOS account or VM for a full first-run bootstrap.

Before committing, run `git diff --check` and `git status --short`. For
provisioning changes, run `just doctor` when the local machine has the required
tools. Stage only the intended files. This repo often has unrelated local tool
or lockfile drift.

CI also runs the package and dotfile setup stages in fresh Debian 12 and Ubuntu
24.04 containers on x64 and arm64, then installs and runs selected locked tools.

## Maintenance

Repeatable operator tasks live in the root [`Justfile`](./Justfile). After `setup.sh` has installed the managed mise toolchain, run them with `just`:

<!-- inventory:recipes:start -->
| Recipe | Arguments | What it does |
| --- | --- | --- |
| `just audit-home` | `*args` | Inventory home configuration coverage without exporting configuration values. |
| `just auth` |  | Authenticate gh, codex, and claude (interactive; skips anything already logged in). |
| `just auth-check` |  | Report gh/codex/claude authentication status without launching any login flow. |
| `just configure` | `*args` | Answer the setup questions again (profile, bundles, work contexts), then run the staged setup. |
| `just context` | `*args` | Apply machine-local work contexts, or: just context [which [PATH] \| worktree-root [PATH] \| homes \| add NAME ROOT \| --plan \| --check] |
| `just diff` |  | Show a mise bootstrap dotfiles dry-run against the current HOME. |
| `just doctor` |  | Run non-mutating repository, package, and toolchain diagnostics. |
| `just dotfiles-check` |  | Validate the active mise dotfiles profile against a temporary HOME. |
| `just git-signing-check` |  | Validate generated Git SSH signing config in temporary homes. |
| `just git-wt-check` |  | Exercise git wt worktree placement, removal, adoption and Claude hooks in temporary homes. |
| `just nopasswd-sudo` | `*args` | Grant the current user passwordless sudo (opt-in; needs your password once). Undo: add --remove. |
| `just packages` |  | Validate and report macOS package bundle ownership. |
| `just plugins-check` |  | Report configured vs installed coding-agent plugins without changing anything. |
| `just plugins-install` |  | Register managed coding-agent marketplaces and install enabled plugins (idempotent). |
| `just private` |  | Check out the private skills and work contexts when GitHub access allows it, then apply contexts and recompose the skill views. |
| `just prune-tools` | `*args` | Preview obsolete managed tool versions. Pass --apply to remove them. |
| `just readme` | `*args` | Render the generated README tables. Report drift without writing: just readme --check |
| `just rust-cache` | `*args` | Manage periodic Rust target cleanup. Preview: just rust-cache --dry-run. Run now: --run. |
| `just screen-sharing` | `*args` | Enable native mac-to-mac Screen Sharing (opt-in; needs sudo). Status: --check. Undo: --remove. |
| `just services-check` |  | Validate Linux user-service units and lifecycle handling without changing the real manager. |
| `just setup-plan` | `*args` | Print the staged mise setup order without running installers. |
| `just setup-smoke` |  | Run the safe staged setup subset against a temporary HOME. |
| `just spotlight` | `*args` | Keep ~/work and the pnpm store out of Spotlight (needs sudo). Status: --check. Undo: --remove. |
| `just status` |  | Show source git status. |
| `just tailscale` | `*args` | Install the tailscaled system daemon and guide joining the tailnet (also part of staged setup). |
| `just tasks-check` |  | Validate mise task wrappers without running installers. |
| `just update` | `*args` | Update every managed layer, or one component: just update [all\|mise\|casks\|formulae\|plugins\|vscode\|skills\|codex\|pi\|self] |
| `just update-check` | `*args` | Non-mutating preview of what `just update` would change. Accepts the same components. |
| `just versions` |  | Check third-party mise versions and lockfile refreshes without writing. |
| `just versions-update` |  | Upgrade matching third-party mise versions and refresh target/home/.config/mise/mise.lock. |
<!-- inventory:recipes:end -->

`just spotlight` keeps agent churn out of the Spotlight index. Spotlight already skips folders whose name starts with a dot, which covers `~/.cargo`, `~/.rustup`, `~/.npm`, `~/.local/share/mise`, `~/.cache` and `~/.worktrees`. The visible trees, meaning `node_modules`, `target`, `venv` and `__pycache__` under `~/work` plus the pnpm store in `~/Library/pnpm`, can only be excluded by path. The script adds both paths to the Spotlight privacy list in the data volume's `VolumeConfiguration.plist` and restarts `mds`. It needs sudo, and the terminal may need Full Disk Access. `just spotlight --check` reports each path's indexed item count without changing anything. On macOS, setup runs that check and lists `just spotlight` among the commands left for you until both paths are confirmed excluded. Set `DOTFILES_SKIP_SPOTLIGHT=1` to skip the check.

### Select a machine profile

A first run in a terminal asks for the selection with yes/no questions. "Is this your personal workstation?" selects `full`. Otherwise "Install web tools?" selects `work` or `essentials`, and one question per remaining bundle adds `go`, `system-engineering` or `machine-learning`. The questions then offer to add [work contexts](#work-contexts), print the selection and the setup plan, and ask before applying. `just configure` asks them again. Setup never asks with `--profile`, `--plan` or `--check`, in CI, or without a terminal; there a machine with no saved selection uses `full`. On a headless work machine, preview and apply from the checkout:

```sh
just setup-plan --profile work --with go
bash setup.sh --profile work --with go
```

The [profiles and bundles](#profiles-and-bundles) table lists the bundles each profile installs.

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

One command updates every managed layer, or just one component. `just update-check` previews the same components without changing anything.

<!-- inventory:update:start -->
| Command | Updates |
| --- | --- |
| `just update` | Update every managed layer from the checked-in revisions (default). |
| `just update mise` | Install active tools at their locked versions. |
| `just update casks` | Install Fairy Cursor, converge Grok Build, and update nanobrew casks (macOS). |
| `just update formulae` | Converge and upgrade nanobrew exceptional formulae (macOS). |
| `just update plugins` | Register/update managed coding-agent marketplaces and Pi extensions. |
| `just update vscode` | Install managed VS Code extensions that are missing. |
| `just update skills` | Move the skills corpus submodules to origin/main and recompose the skill views. |
| `just update codex` | Upgrade just the Codex CLI via mise (subset of `mise`). |
| `just update pi` | Upgrade just the pi coding agent via mise and refresh its model catalogs. |
| `just update self` | Pull, follow the private checkouts, re-apply dotfiles and work contexts, then restore agent adapters. |
<!-- inventory:update:end -->

Like every recipe, the updater is backed by a plain script so a machine without
`just` can run it directly: `bash scripts/dotfiles/update.sh [--check] [component ...]`.
The default `all` run pulls the checkout and its pinned skills submodules first.
It then checks out the private repositories this machine can read and moves
`vendor/dotfiles-private` to its `origin/main`, updates tools and apps, applies
dotfiles and work contexts, and restores agent plugins. Only `just update skills`
moves the skills submodules to their upstream `main`. The `self` component runs
only the pull, private checkout, apply, and agent-adapter steps. Mise refuses to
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

## Testing changes safely

Use the dotfiles checks for managed-file work. They apply only to temporary homes:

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
These are personal dotfiles shared as a reference. They encode one person's
preferences and machine identity, and are not affiliated with any tool they
configure. Read what a script does before running it,
and adapt rather than adopt wholesale. The bootstrap one-liner runs remote code, and
`setup.sh` changes system settings.
