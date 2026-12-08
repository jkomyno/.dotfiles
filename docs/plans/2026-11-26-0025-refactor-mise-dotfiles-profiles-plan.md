---
title: Composable mise Dotfiles Profiles - Plan
type: refactor
date: 2026-11-26
artifact_contract: ce-unified-plan/v1
product_contract_source: ce-plan-bootstrap
execution: code
---

# Composable mise Dotfiles Profiles - Plan

## Goal Capsule

- **Objective.** Set up a new work machine with the everyday development environment and coding agents, then add only the toolsets that machine needs. Keep the current workstation setup available as the default.
- **Means.** Use one persistent machine selection to compose the repository's existing mise tool declarations, dotfile mappings, and setup tasks (KTD1–KTD4).
- **Authority.** This document proposes changes. Applying a profile to the live VM or retiring its image runtimes is a separate rollout decision.
- **Stop condition.** `essentials` and `work` selections resolve correctly, the `full` setup matches the existing baseline, and a headless Linux test proves the `work` setup can bootstrap and update safely.

---

## Product Contract

### Problem Frame

The same repository provisions a Mac workstation and Linux machines. It currently distinguishes operating systems, but it lacks a way to choose which tools, apps, agent skills, and setup actions belong on a given machine. A company VM therefore faces a choice between manual setup and a full personal workstation bootstrap.

### Summary

Make `essentials` both the always-on base bundle (including agents) and a valid minimal standalone profile (`--profile essentials`). Make `work` the profile for work machines selecting reusable bundles, and keep `full` as the personal-workstation and compatibility default (excluding `personal-extras` from `work` and `essentials`). Make the selected profile visible before an operation changes the machine.

### Requirements

**Composition and compatibility**

- R1. Keep mise as the runtime manager, task runner and dotfile deployment mechanism. Preserve current tool ownership, including nanobrew for macOS GUI apps and fonts.
- R2. Every profile includes `essentials`, including Claude Code, Codex, Pi, Paseo and the dependencies of their active configuration.
- R3. Reusable `web`, `go`, `system-engineering`, and `machine-learning` bundles compose on top of `essentials` and `work`. `personal-extras` is the bundle excluded from `work` and `essentials` while remaining included in `full`. A bundle owns each declaration once.
- R4. Hosts can add a bundle without editing the shared profile. Keep the host selection across logins, updates, and service restarts. Project-level mise environments and tool pins remain usable.
- R6. Keep the existing full profile's supported-platform output and runtime specifications during the split. Preserve Apple Silicon macOS, Debian 12 and Ubuntu 24.04 on Linux x64 and arm64.

**Operations and migration**

- R5. Setup, dotfile application, tool and plugin updates, inventory, and diagnostics agree about the active profile. Preserve existing component update commands and explicit cleanup behavior.
- R7. A work setup on an already provisioned host preserves SSH access, agent authentication, host-owned instructions and skills, existing work, and service state. It reports any conflict that requires an explicit migration.
- R8. Agent configuration and skill selection agree for Claude, Codex, and Pi. Each enabled hook or MCP server has its tool and configuration dependencies available. Provisioning and sign-in remain distinct.

### Acceptance Examples

- AE1. An existing Mac with no saved choice receives the same supported tool versions, dotfile targets, apps, and agents as before.
- AE2. An Ubuntu work VM that selects `work --with go` sees the essentials, web, and Go tools, their selected skills, and no Rust/ML or personal desktop/media extras.
- AE3. Running a project's `mise -E ci` changes that project's active environment. A new SSH shell, the Paseo service, and `just update` still use the saved machine selection.
- AE4. An already provisioned VM has Shelley instruction links, an exe.dev Pi extension, and a running Paseo service. The preview reports these inputs and a work setup can adopt reviewed paths without clobbering those assets.
- AE5. An essentials-only dry run and a work update can run without selecting Rust or an ML bundle. Inactive tool lock entries remain usable on another host.

### Scope Boundaries

- Include profile selection, composition, manifests, deployment, diagnostics, documentation, and an opt-in VM migration sequence.
- Keep the existing image-provided Node, Go, OS Python, shell, networking and system services available during the pilot. Retirement of a system runtime requires its own dependency check and rollback.
- Keep personal audio app acquisition separate. Assign Hobby.computer to personal extras when deliberately added, and classify the current audio tooling during the split.
- Prepare the work profile for a headless Linux VM first; defer macOS `work`-profile desktop software partitioning (casks, fonts, editors, VS Code extensions, and macOS defaults) until a work Mac is actually provisioned, keeping macOS on the `full` compatibility baseline for now.
- Keep separate repositories, credential migration, host detection by company DNS, automatic uninstalls on profile switches, partial canonical lockfile writes on narrow-profile updates, and a new package manager outside this refactor.

---

## Planning Contract

### Assumptions

- `essentials` is both the always-on base bundle and a selectable minimal standalone profile (`--profile essentials`).
- Default `work` means `essentials + web`. The proposed VM selection adds the standalone `go` bundle (`work --with go`) without pulling unrelated heavy toolchains from `system-engineering`. Both selections are explicit and reviewable.
- `full` is the existing all-in personal workstation inventory on each supported platform (including `personal-extras`), with any new tools called out separately.
- Under `essentials`, Zsh is available on supported hosts. A work bootstrap leaves an existing Bash login shell alone unless the operator chooses to change it.
- The tool and skill placement below is a proposed first pass. The deciding criterion for essentials is whether a baseline command, service, or agent configuration actually needs the dependency.

### Key Technical Decisions

- KTD1. **Save a machine selection separately from project environments.** Use a small validated machine-local selection file, with a named profile and optional bundles, under `~/.config/dotfiles/`. Default to `full` when the file is absent. Bootstrap can request a different selection explicitly. Ordinary updates use the saved selection. The file contains names only, is never sourced as shell code, and stays outside Git. Keep the profile-to-bundle expansion in one small repository-owned definition.
- KTD2. **Use local mise includes for the tool catalog.** Keep `min_version`, `[settings]`, and `include = [...]` in the managed global entrypoint `target/home/.config/mise/config.toml`, with `bundles/essentials.toml` included before `bundles/web.toml` (and other optional bundle fragments) so `npm:pnpm` prepends ahead of Node's bundled Corepack `pnpm` in `PATH` under pinned `mise 2026.11.8` (where parent `[tools]` precede included `[tools]`). The include decision reads the same persisted machine selection as setup and maintenance. This also works with the scripts that set `MISE_GLOBAL_CONFIG_FILE`, which bypasses automatic global profile siblings. Keep bundle-specific system and platform actions in their existing owners. [Pinned mise configuration](https://github.com/jdx/mise/blob/v2026.11.8/docs/configuration.md)
- KTD3. **Apply optional files via native mise selection.** Put essentials and platform essentials in the existing root maps. Move optional mappings into native environment maps as appropriate for each target (agent configs with bundle-driven plugins, hooks, and MCP servers use field reconciliation per U4 rather than static per-profile variants). Translate the resolved bundle names into OS-qualified reserved dotfiles environments at the apply boundary (e.g., `<prefix>-<bundle>` plus `<prefix>-<bundle>-macos` or `<prefix>-<bundle>-linux`) so shared and per-OS optional mappings stay separated, since pinned `mise 2026.11.8` `[dotfiles]` does not filter by `os` or auto-load OS-suffixed environment files. Route `just diff`, setup and `just update self` through the same selector and document these as the profile-aware paths. The currently documented raw mise apply without explicit dotfiles environments will become base-only. Update both raw apply examples in the README and verify that a default full preview through the supported entrypoint still includes all previous targets. Reserve dotfiles environment names so common project names such as `ci` and `work` cannot activate them accidentally. [Pinned mise environments](https://github.com/jdx/mise/blob/v2026.11.8/docs/configuration/environments.md) · [Pinned dotfiles variants](https://github.com/jdx/mise/blob/v2026.11.8/docs/dotfiles/reference.md)
- KTD4. **Preserve source lock coverage independently of host installs.** Keep the canonical shared lock, Linux lock, and per-tool npm dependency locks during the split. Narrow-profile updates (`just update mise`) install and sync active tools against the pulled lockfile without mutating tracked `mise.lock` files so `self_pull` (`git pull --ff-only`) never stalls on a dirty worktree. Canonical lockfile writes (`just versions-update`) run exclusively in full-catalog mode on a maintainer checkout, resolving the complete inventory for all supported platforms while preserving unrelated metadata and sidecars.
- KTD5. **Deploy an active skill view using existing sources.** Keep one source tree. Select skills by bundle and deploy per-skill links into a real shared skills directory, with full-profile parity for the existing catalog. Adopt an old managed whole-tree link only after verifying its target. Preserve independent directories and links. Claude's additional links and stale-link checks use the same active catalog. Codex and Pi discover the shared view through their normal paths. Gate supporting files with the skills that need them.
- KTD6. **Use one setup order with profile predicates.** Reuse the existing staged runner and update script. Filter package lists, dotfile mappings, service starts and agent adapters at their ownership boundaries. Preview must list selected bundles, stages, dotfiles and any conflicts. Preserve full bootstrap behavior for clean personal machines. On an existing work host, reconcile individual targets and keep machine-local identities and credentials outside the tracked configuration.
- KTD7. **Treat a profile switch as a change in what the repo manages.** Applying a narrower profile installs and updates the selected set. A reviewed profile switch reconciles the active skill view by removing only provably repo-owned links to excluded skills, including Claude's adapters. A collision that prevents this reconciliation is reported as drift. Other previously deployed optional files are eligible for explicit cleanup only. Existing apps, ad hoc tools and open sessions survive a switch. Keep `mise prune` and package removal separate.

### High-Level Technical Design

```mermaid
flowchart TB
  A[Saved machine profile and requested bundles] --> B[Resolve profile once]
  B --> C[mise global config and local tool includes]
  B --> D[mise dotfile apply with reserved environments]
  B --> E[Existing setup and update stages]
  D --> F[Active skills and agent config]
  C --> G[SSH shell and Paseo runtime]
  E --> F
  H[Full catalog maintenance] --> I[Shared and Linux locks]
  I --> C
```

| Selection | Bundles | Example |
|---|---|---|
| `essentials` | Base tools, shell, agents, and minimum skill catalog | Small Linux builder or disposable test host |
| `work` | Essentials and web | General work development VM |
| `work` with `go` | Essentials, web, and Go | Proposed first VM rollout |
| `full` | Existing supported tool and file inventory (including `personal-extras`) | Current Mac and existing installs with no saved choice |

Use the same selection for install, update, and preview. An explicit narrow preview is temporary. Only a profile selection action records a new host choice. Invalid or conflicting values fail before tool installation or file writes. Repeated activation of the same choice is idempotent. A project can retain its own `mise.toml`, environment overlays, and version pins.

The proposed operator interface is `setup.sh --profile work --with go` for activation and `just setup-plan --profile work --with go` for a preview. `--with` is repeatable. Keep existing unqualified `just update` and `just diff` invocations for ordinary maintenance. A saved choice remains active until another choice is explicitly applied. The machine selector must be reachable beside the source and deployed mise configs so both see the same bundle definitions, including during the first apply.

### Proposed Inventory

| Owner | Existing declarations or assets to place there |
|---|---|
| `essentials` tools | Pinned mise bootstrap, Git and Zsh through platform prerequisites, `npm:npm`, Node, Bun, Python, uv, ruff, ty, jq, gh, ripgrep, fzf, fd, bat, tmux, starship, just, neovim, delta, git-lfs, hunk, and platform command prerequisites. Keep `conda:coreutils` macOS-specific where scripts require its `timeout`. |
| `essentials` agents | Native Claude installer, `npm:@openai/codex`, `github:earendil-works/pi`, `npm:@getpaseo/cli`, Keyshroud, RTK, ccstatusline and ccusage. Keep Glen with the active Codex hook, or keep the hook and its command together as a deliberate optional pair. Preserve the active full-profile Amp installer and decide whether it is part of this machine's baseline before enabling it on work. |
| `web` | pnpm, Deno, agent-browser, browser utilities and relevant skills. Partition Brave and Chrome as GUI casks with the platform rule. Browser runtime downloads stay in browser setup, with headless use explicit on Linux. |
| `go` | Add Go as a deliberate mise declaration for this bundle and preserve per-project pins so the pilot VM can opt into Go without pulling unrelated heavy toolchains. |
| `system-engineering` | Move Rust, `mr-boxington`, cargo-binstall, wasm-bindgen-cli, cargo-deny, cargo-audit, mergiraf, eza, Erlang, Elixir, `aws-cli`, `github:docker/sbx-releases`, Doppler, shellcheck, shfmt, ast-grep, nox, taplo, typos, Liquibase, actionlint, `github:leanprover/lean4` and `pipx:lean-lsp-mcp` if their consumers are likewise optional. Keep mbx configuration, service and timer together. If a shared shell or agent config requires one, give it a fallback or keep that dependency in essentials. |
| `machine-learning` | `pipx:huggingface_hub` and its explicit Python 3.14 requirement, inference/model skills, and existing local model tooling on supported hardware. Classify audio dependencies such as ffmpeg or ONNX Runtime by actual consumers before moving them. Keep the existing Splash hardware and OS checks. |
| `personal-extras` | Personal audio and desktop tools, including Handy and its settings, future Hobby.computer, coffee and display helpers, media apps and their configuration, and terminal recording if unused for work. Preserve the platform-specific home paths and backend ownership. |
| Review during inventory | ghui, `aqua:slackapi/slack-cli`, uniku, `aqua:fish-shell/fish-shell`, `aqua:tsl0922/ttyd`, `github:agentstation/vhs`, macOS fonts, editors, shell helpers, VS Code extensions, and platform defaults. Place shared defaults where they remain useful and put recorder dependencies with the recorder. Keep work communication apps such as Slack separate from unrelated personal casks. |

The inventory check should account for every current tool, Brewfile entry, stage, and managed target through either a bundle or a documented platform baseline. Preserve installation order where it affects binary selection. In particular, retain npm and pnpm precedence over Node's bundled executables when both are active. Keep the repository's package versions, backend options, source checks and lock platform policy unless a specific change is justified.

The initial skill list should be short enough to inspect. Start from shared coding and operating skills such as `agent-harness`, `codebase-design`, `create-cli`, `domain-modeling`, `handoff`, `research`, `ship-it`, `using-exe-dev`, `composio-cli`, `composio-pr` and `jk-work-writing`. Put browser/design, AWS systems and inference skills alongside the relevant bundles. Retain explicit invocation and matching runtime assets for the Lean and proof loaders where selected. Keep the exact allowlist in reviewable configuration so adding a new vendored skill does not silently add it to every machine.

---

## Implementation Units

### U1. Define and expose machine selection

- **Goal.** One reproducible selection model with a preview that can run before any profile activation.
- **Requirements.** R1–R7, KTD1. **Dependencies.** None.
- **Files.** `setup.sh`, `justfile`, `scripts/dotfiles/lib.sh`, `scripts/dotfiles/mise-setup-staged.sh`, proposed `target/home/.config/mise/dotfiles-profile.sh`, `mise.toml`, `scripts/dotfiles/mise-setup-staged-smoke.sh`.
- **Approach.** Define known profiles and bundles once, normalize repeated selections into a stable order, report what was selected and where it came from, and pass the same result through both archive bootstrap phases. Keep the initial selector compatible with the repository's Bash 3.2 bootstrap. Prefer the existing setup preview over a new operator interface. Give the profile explicit persistence semantics and keep preview read-only. In `setup.sh`, disable automatic `--force-dotfiles` pass-through by default for non-`full` profiles (requiring explicit `--force-dotfiles` or `DOTFILES_SETUP_FORCE_DOTFILES=1`, keeping default-on only for clean `full` bootstrap), and skip `configure_macos_computer_name` outside `full`.
- **Verification.** Missing selection resolves to `full`. `work --with go` persists across a new session. An unknown name fails before side effects. Preview leaves the saved profile intact. An independent project environment leaves the host selection unchanged.

### U2. Split the mise catalog and lock maintenance

- **Goal.** Select tools by positive inclusion while preserving versions, settings and the full lock.
- **Requirements.** R1–R6, KTD2 and KTD4. **Dependencies.** U1.
- **Files.** `target/home/.config/mise/config.toml`, `target/home/.config/mise/config.linux.toml`, proposed `target/home/.config/mise/bundles/`, `target/home/.config/mise/splash-profile.sh`, `mise.toml`, lock files and `locks/`, `install/common/mise.sh`, `scripts/dotfiles/lib.sh`, `scripts/dotfiles/versions.sh`, `scripts/dotfiles/packages.sh`, `scripts/dotfiles/prune-tools.sh`, `scripts/dotfiles/update-flow-check.sh`.
- **Approach.** Capture the resolved full inventory before moves. Move declarations without changing pins or backend options, placing essentials tools in `bundles/essentials.toml` included ahead of `bundles/web.toml` so `npm:pnpm` precedes Node's bundled Corepack `pnpm`. Keep tool include files under the existing source tree and deploy the pieces required by the global entrypoint, including its selector before evaluation. Make installer, global activation, source maintenance, and inventory agree on scope. Keep narrow-profile `just update mise` read-only on tracked lockfiles (syncing active tools from the pulled lock), restrict canonical lockfile writes to `just versions-update` in full-catalog mode, preserve platform checksums and npm sidecars, and keep prune explicitly scoped.
- **Verification.** Compare full before and after by canonical ID, request and relevant options. Check that `web`, `go`, and `system-engineering` add only their intended tools, that npm and pnpm still resolve correctly, and that a work update leaves tracked lockfiles clean and inactive tools/sidecars usable. Add Go separately from inventory parity so the intentional addition is visible.

### U3. Split mappings, platform packages, and setup actions

- **Goal.** Apply only the selected dotfiles and run only the matching setup actions.
- **Requirements.** R1, R3–R7, KTD3, KTD6 and KTD7. **Dependencies.** U1, U2.
- **Files.** `mise.toml`, `mise.linux.toml`, `mise.macos.toml`, optional root mise environment maps, `justfile`, `scripts/dotfiles/mise-setup-staged.sh`, `install/common/rust-cache.sh`, `install/macos/common/sudoers-nopasswd.sh`, `install/macos/common/nanobrew-casks.Brewfile`, `install/macos/common/nanobrew-formulae.Brewfile`, the nanobrew installers, `scripts/dotfiles/mise-dotfiles-check.sh` and `scripts/dotfiles/mise-setup-staged-smoke.sh`.
- **Approach.** Split optional dotfiles into shared and per-OS reserved environment maps (`<prefix>-<bundle>` and `<prefix>-<bundle>-<os>`) emitted together at the apply boundary, and route `just diff` and `install/common/rust-cache.sh`'s `deploy_dotfile` helper through the profile-aware apply selector (gating `rust-cache.sh` on `system-engineering`). Move optional mappings with their tools, including Linux qBittorrent mappings, Rust maintenance, and macOS dictation helpers. Keep macOS desktop packages (casks, fonts, editors, VS Code extensions, and macOS defaults) on the `full` compatibility baseline for now, deferring macOS `work`-profile desktop partitioning until a work Mac is provisioned. Exclude `install:macos:sudoers-nopasswd` from `work` and `essentials` profiles and require explicit `DOTFILES_ENABLE_NOPASSWD_SUDO=1` whenever `install/macos/common/sudoers-nopasswd.sh` is invoked through `mise-setup-staged.sh`, regardless of TTY state. Preserve Linux bootstrap prerequisites for essentials. Keep the work host's existing SSH and Git identity by default: move `~/.ssh/config`, `~/.config/git/config`, and `~/.config/git/config-composio` out of the unconditional `essentials` root map so they deploy only for `full` or an explicit identity-migration opt-in, alongside guarding the Git and GitHub signing-key setup stages.
- **Verification.** Compare existing full targets and package plans. In a temporary work home, selected dotfiles appear and personal, unselected mbx, and unsupported platform targets are absent. In a pre-populated fixture containing `~/.ssh/config`, `~/.config/git/config`, agent configs, and `paseo.service`, verify `setup.sh --profile work` leaves unrelated files intact and reports target conflicts without a blanket force.

### U4. Make agents and skills converge as essentials

- **Goal.** All profiles have working agents with the selected skills and compatible host-owned state.
- **Requirements.** R2, R3, R5, R7, R8, KTD5–KTD7. **Dependencies.** U1–U3.
- **Files.** `target/home/.agents/`, the Claude, Codex and Pi mappings in `mise.toml`, `target/home/.claude/settings.json`, `target/home/.codex/config.toml`, `target/home/.pi/agent/`, `scripts/dotfiles/claude-skill-links.sh`, `install/common/agents.sh`, `scripts/dotfiles/agent-plugins.json`, `install/common/paseo.sh`, managed Paseo launch definitions, `scripts/dotfiles/mise-dotfiles-check.sh` and `scripts/dotfiles/services-check.sh`.
- **Approach.** Build an additive shared skill view and derive Claude's links from it. Replace static per-profile agent config variants with bundle-driven field reconciliation that merges only active-bundle plugins, hooks, and MCP entries into host-owned `~/.claude/settings.json`, `~/.codex/config.toml`, and `~/.pi/agent/settings.json` while preserving provider auth, plugin caches, and unmanaged host-owned MCP or project fields. Review Claude's host-specific hook paths, Codex's unconditional Lean MCP entry, Rust and Clang LSP prerequisites, ccstatusline shims, and Pi's model and credential resolvers so each managed entry is gated on the bundle that supplies its dependencies. Keep platform agent installs and the service separately verifiable. Leave exe.dev's Pi enrollment choice to the operator and preserve its extension.
- **Verification.** Full exposes its prior catalog. Work links only selected skills and reports an unmanaged name collision. A managed full-to-work migration preserves unrelated skills. Claude, Codex and Pi discover the same intended shared skills through their real discovery paths. Selected hooks can find their executables in a fresh shell. Agent config updates preserve host-owned test entries.

### U5. Make maintenance and CI profile aware

- **Goal.** Check, update and diagnose a machine using the same profile used for bootstrap.
- **Requirements.** R4–R8, KTD3, KTD4, KTD6 and KTD7. **Dependencies.** U1–U4.
- **Files.** `scripts/dotfiles/update.sh`, `scripts/dotfiles/update-flow-check.sh`, `scripts/dotfiles/doctor.sh`, `scripts/dotfiles/audit-home.py`, `scripts/dotfiles/mise-tasks-check.sh`, `justfile`, `.github/workflows/ci.yml`, `README.md`, `docs/maintenance.md`.
- **Approach.** Keep `just update` as the front door for maintenance. Use one selection throughout a run and expose it in check mode, routing `just update self` through the profile-aware dotfiles apply selector and updating `scripts/dotfiles/audit-home.py` to read the active profile's resolved environment maps and skill catalog. Keep `just update mise` on narrow profiles read-only on tracked `mise.lock` files (installing/syncing active tools from the pulled lockfile so `self_pull` stays clean) and leave canonical lockfile refreshes to `just versions-update` in full-catalog mode. Scope both individual components and the default all-components path. Preserve the current ordering that applies managed files before restoring Codex plugin state. Keep source audits aware of all bundles and installed-state checks aware of the active one. Update both raw `mise bootstrap dotfiles apply` examples in `README.md` to use the profile-aware entrypoints. Extend the current macOS and Ubuntu CI rather than multiplying full installs for every bundle combination.
- **Verification.** Work preview reports skipped components and changes no files. A work plugin run follows its active manifest and an explicit unavailable component produces a useful explanation. The existing full baseline still passes. README distinguishes initial setup, profile switching, machine maintenance, and release lock refresh.

### U6. Rehearse and stage the VM cutover

- **Goal.** Prove a safe route to the VM without disturbing its current developer environment.
- **Requirements.** R5–R8, KTD4–KTD7. **Dependencies.** U1–U5. Applying to the real VM requires rollout authorization.
- **Files.** `docs/maintenance.md`, `install/common/paseo.sh`, `target/home/.config/systemd/user/paseo.service`, `scripts/dotfiles/mise-setup-staged-smoke.sh`, `scripts/dotfiles/services-check.sh`.
- **Approach.** Rehearse the work selection in a disposable Ubuntu environment with representative existing Bash, SSH, agent instructions and Paseo state. On an authorized live pilot, inventory paths and current service config, back up conflicting user mappings and the active Paseo unit, and apply the reviewed selection. Install mise Node and Go alongside the image installs. The repo currently activates mise in Zsh and Fish. For the Bash login shell, add a minimal user-owned activation snippet through a reviewed insertion into the existing startup file. Document explicit `mise exec` for noninteractive SSH automation. Migrate Paseo independently to a service invocation that uses mise's Node. The earlier live inspection showed that Paseo's supervisor and worker both used `/usr/local/bin/node`. Keep that runtime available until service health and a stop/start are verified. Retirement of any image binaries is optional follow-up with dependency and recovery evidence.
- **Verification.** In the rehearsal, a second SSH connection works, tools resolve to the intended owner, and the service starts and remains reachable without the interactive shell. On the live pilot, verify the service's effective executable, loopback health, existing host registration, and agent provider discovery. Restore the previous unit and PATH if the new launch fails. Preserve the current remote host registration and daemon home regardless of host profile.

---

## Verification Contract

| Gate | Evidence |
|---|---|
| Default compatibility | Compare resolved full manifests, tool requests and target ownership on supported platforms. Existing full-profile smoke and doctor checks still pass. |
| Profile composition | Exercise `essentials`, default `work`, `work --with go`, `work --with system-engineering`, and `full`. Run dotfile checks on Ubuntu and macOS and cover platform restrictions without requiring unsupported runtime installs. |
| Existing-host safety | Temporary home contains conflicting agent links, Git files and a Paseo unit. Preview reports the conflict. Any migration touches only the targets the operator selects. |
| Version isolation | Fresh shell and service resolve the intended binaries. A project pin and `mise -E ci` work without changing the persisted machine profile. Full-catalog resolution retains valid Linux x64, Linux arm64 and macOS arm64 locks. |
| Runtime and update parity | Reuse `just setup-smoke`, `just dotfiles-check`, `just doctor`, and the focused update/service checks. Validate one real Linux work installation in a disposable environment before a live rollout. |

---

## Definition of Done

- Every current inventory item has an owner and the supported full inventory is accounted for.
- One named selection explains what will be installed, linked, updated and started at every supported entrypoint.
- Agent runtime discovery proves the essentials are usable and the active skill set is intentional.
- A documented, rehearsed VM rollout includes before/after runtime resolution, conflict handling, cutover health, and rollback.
- The live rollout and any root-level removals remain separately reviewable decisions.

---

## Deferred / Open Questions

These entries are review items left for the author and do not block implementation.

### From 2026-11-26 review

- **Composable bundles add multi-layer complexity for two current machine shapes** — Product Contract & Planning Contract — High-Level Technical Design (P2, adversarial-document-reviewer, confidence 75)

  Building repeatable bundle composition flags and narrowing-switch link cleanup across mise includes, dotfile environments, agent config reconciliation, skill allowlists, and CI multiplies implementation and test surface before a single work VM is provisioned. The Problem Frame and Assumptions identify only two concrete current machine shapes — the existing `full` personal Mac and the `work` Ubuntu VM — so decide before starting U1 (machine selection) whether composable bundles are needed now or whether a flat two-profile split (`full` default and `work`) should ship first.

