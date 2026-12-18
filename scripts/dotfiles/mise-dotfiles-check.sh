#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/dotfiles/lib.sh
source "${SCRIPT_DIR}/lib.sh"

keep_temp="false"
check_home=""
legacy_home=""
unrelated_home=""

usage() {
  cat <<'USAGE'
Usage: scripts/dotfiles/mise-dotfiles-check.sh [options]

Validate the repository's mise [dotfiles] entries against a temporary HOME.
This does not write to the real HOME.

Options:
  --keep-temp   Keep the temporary HOME for inspection.
  -h, --help    Show this help.
USAGE
}

cleanup() {
  if [[ "${keep_temp}" == "true" ]]; then
    printf 'check HOME: %s\n' "${check_home}" >&2
    return
  fi

  local temp_home
  for temp_home in "${check_home}" "${legacy_home}" "${unrelated_home}"; do
    [[ -z "${temp_home}" ]] || rm -rf "${temp_home}"
  done
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --keep-temp)
        keep_temp="true"
        ;;
      -h | --help)
        usage
        exit 0
        ;;
      *)
        error "unknown option: $1"
        usage >&2
        exit 2
        ;;
    esac
    shift
  done
}

run_mise_dotfiles() {
  env HOME="${check_home}" XDG_CONFIG_HOME="${check_home}/.config" \
    XDG_STATE_HOME="${check_home}/.local/state" XDG_CACHE_HOME="${check_home}/.cache" \
    XDG_DATA_HOME="${check_home}/.local/share" DOTFILES_SELECTION=full \
    "${SCRIPT_DIR}/dotfiles.sh" "$@"
}

verify_symlink() {
  local target_rel="$1"
  local source="$2"
  local target_path="${check_home}/${target_rel}"
  local source_path="${DOTFILES_ROOT}/${source}"
  local actual_link
  local actual_resolved
  local expected_resolved

  if [[ ! -L "${target_path}" ]]; then
    error "expected symlink was not created: ${target_path}"
    return 1
  fi

  actual_link="$(readlink "${target_path}")"
  if [[ "${actual_link}" == /* ]]; then
    actual_resolved="$(cd -- "$(dirname -- "${actual_link}")" && pwd -P)/$(basename -- "${actual_link}")"
  else
    actual_resolved="$(cd -- "$(dirname -- "${target_path}")/$(dirname -- "${actual_link}")" && pwd -P)/$(basename -- "${actual_link}")"
  fi
  expected_resolved="$(cd -- "$(dirname -- "${source_path}")" && pwd -P)/$(basename -- "${source_path}")"

  if [[ "${actual_resolved}" != "${expected_resolved}" ]]; then
    error "symlink ${target_path} points at unexpected source: ${actual_link}"
    return 1
  fi
}

verify_file_exists() {
  local target_rel="$1"

  if [[ ! -f "${check_home}/${target_rel}" ]]; then
    error "expected file was not created: ${target_rel}"
    return 1
  fi
}

verify_absent() {
  local target_rel="$1"

  if [[ -e "${check_home}/${target_rel}" || -L "${check_home}/${target_rel}" ]]; then
    error "platform-excluded target was created: ${target_rel}"
    return 1
  fi
}

verify_file_matches_source() {
  local target_rel="$1"
  local source="$2"

  verify_file_exists "${target_rel}" || return 1

  if ! cmp -s "${DOTFILES_ROOT}/${source}" "${check_home}/${target_rel}"; then
    error "copied file ${target_rel} differs from ${source}"
    diff -u "${DOTFILES_ROOT}/${source}" "${check_home}/${target_rel}" >&2 || true
    return 1
  fi
}

verify_no_template_delimiters() {
  local target_rel="$1"

  verify_file_exists "${target_rel}" || return 1

  if grep -Eq '\{\{|%\}' "${check_home}/${target_rel}"; then
    error "rendered file still contains template delimiters: ${target_rel}"
    return 1
  fi
}

verify_json() {
  local target_rel="$1"

  if ! have python3; then
    return
  fi

  if ! python3 -m json.tool "${check_home}/${target_rel}" >/dev/null; then
    error "rendered JSON is invalid: ${target_rel}"
    return 1
  fi
}

verify_agent_skill_links() {
  local view
  for view in .agents/skills .claude/skills; do
    if [[ -L "${check_home}/${view}" || ! -d "${check_home}/${view}" ]]; then
      error "${view} must be a real directory holding the composed corpus"
      return 1
    fi
    if [[ ! -f "${check_home}/${view}/.skills-compose.json" || -L "${check_home}/${view}/review" ||
      ! -f "${check_home}/${view}/review/SKILL.md" ]]; then
      error "${view} does not hold a composed copy of the review router"
      return 1
    fi
  done

  if [[ "$(<"${check_home}/.claude/skills/looper/SKILL.md")" != "local-only" ]]; then
    error "skill composition replaced the local-only looper skill"
    return 1
  fi

  if [[ "$(readlink "${check_home}/.claude/skills/plugin-owned")" != "${check_home}/plugin-skills" ]]; then
    error "skill composition replaced the host-owned plugin symlink"
    return 1
  fi

  if [[ "$(readlink "${check_home}/.claude/skills/alias-review")" != "../../.agents/skills/review" ]]; then
    error "skill composition removed a host-owned alias into the shared view"
    return 1
  fi

  if [[ -e "${check_home}/.claude/skills/retired" || -L "${check_home}/.claude/skills/retired" ]]; then
    error "skill composition preserved a link the retired per-skill linker owned"
    return 1
  fi
}

seed_local_claude_skill() {
  mkdir -p "${check_home}/.claude/skills/looper" "${check_home}/plugin-skills"
  printf 'local-only\n' >"${check_home}/.claude/skills/looper/SKILL.md"
  printf 'plugin-owned\n' >"${check_home}/plugin-skills/SKILL.md"
  ln -s "${check_home}/plugin-skills" "${check_home}/.claude/skills/plugin-owned"
  ln -s "../../.agents/skills/review" "${check_home}/.claude/skills/alias-review"
  ln -s "../../.agents/skills/retired" "${check_home}/.claude/skills/retired"
}

run_claude_skill_links() {
  local target_home="$1"
  shift
  env \
    HOME="${target_home}" \
    DOTFILES="${DOTFILES_ROOT}" DOTFILES_SELECTION=full \
    bash "${SCRIPT_DIR}/claude-skill-links.sh" "$@"
}

verify_check_mode() {
  if run_claude_skill_links "${check_home}" --check; then
    error "Claude skill-link check unexpectedly passed with pending changes"
    return 1
  fi

  [[ "$(<"${check_home}/.claude/skills/looper/SKILL.md")" == "local-only" ]] || return 1
  [[ "$(readlink "${check_home}/.claude/skills/plugin-owned")" == "${check_home}/plugin-skills" ]] || return 1
  [[ -L "${check_home}/.claude/skills/retired" ]] || return 1
}

verify_legacy_directory_link_migration() {
  legacy_home="$(mktemp -d)"
  mkdir -p "${legacy_home}/.agents" "${legacy_home}/.claude"
  ln -s "${DOTFILES_ROOT}/target/home/.agents/skills" "${legacy_home}/.agents/skills"
  ln -s "../.agents/skills" "${legacy_home}/.claude/skills"

  run_claude_skill_links "${legacy_home}"
  if [[ -L "${legacy_home}/.claude/skills" || ! -d "${legacy_home}/.claude/skills" ]]; then
    error "legacy Claude skills link was not migrated to a real directory"
    return 1
  fi
  [[ -f "${legacy_home}/.claude/skills/review/SKILL.md" && ! -L "${legacy_home}/.claude/skills/review" ]] || return 1
  run_claude_skill_links "${legacy_home}" --check
}

verify_unrelated_directory_link_is_preserved() {
  unrelated_home="$(mktemp -d)"
  mkdir -p "${unrelated_home}/.agents" "${unrelated_home}/.claude" "${unrelated_home}/host-skills"
  printf 'host-owned\n' >"${unrelated_home}/host-skills/SKILL.md"
  ln -s "../host-skills" "${unrelated_home}/.claude/skills"

  if run_claude_skill_links "${unrelated_home}"; then
    error "unrelated Claude skills directory link was replaced"
    return 1
  fi
  [[ "$(readlink "${unrelated_home}/.claude/skills")" == "../host-skills" ]] || return 1
  [[ "$(<"${unrelated_home}/.claude/skills/SKILL.md")" == "host-owned" ]] || return 1
}

verify_dotfiles() {
  verify_symlink ".local/bin/pstack-skill" "target/home/.local/bin/pstack-skill"
  verify_no_template_delimiters ".zprofile"
  [[ ! -L "${check_home}/.claude/settings.json" ]]
  verify_no_template_delimiters ".ssh/config"
  verify_json ".claude/settings.json"
  verify_json ".pi/agent/settings.json"
  [[ ! -L "${check_home}/.pi/agent/settings.json" ]]
  verify_symlink ".pi/agent/extensions/subagent" "target/home/.pi/agent/extensions/subagent"
  verify_symlink ".pi/agent/agents" "target/home/.pi/agent/agents"
  verify_agent_skill_links
  verify_file_matches_source ".config/gh/config.yml" "target/home/.config/gh/config.yml"
  verify_file_matches_source ".config/ccstatusline/settings.json" "target/home/.config/ccstatusline/settings.json"
  verify_symlink ".config/ghostty/config" "target/home/.config/ghostty/config"
  verify_file_matches_source ".config/ghui/config.json" "target/home/.config/ghui/config.json"
  verify_symlink ".config/hunk/config.toml" "target/home/.config/hunk/config.toml"
  verify_absent ".cargo/config.toml"
  verify_absent ".local/bin/rustc-cache-wrapper"
  verify_symlink ".config/mise/config.toml" "target/home/.config/mise/config.toml"
  verify_symlink ".config/mise/miserc.toml" ".miserc.toml"
  verify_symlink ".config/mise/mise.lock" "target/home/.config/mise/mise.lock"
  verify_symlink ".config/ripgrep/config" "target/home/.config/ripgrep/config"
  verify_symlink ".config/starship.toml" "target/home/.config/starship.toml"
  verify_symlink ".config/tmux/tmux.conf" "target/home/.config/tmux/tmux.conf"
  verify_symlink ".local/bin/clipboard-copy" "target/home/.local/bin/clipboard-copy"
  verify_symlink ".local/bin/clipboard-paste" "target/home/.local/bin/clipboard-paste"
  verify_symlink ".local/bin/rust-cache-maintenance" "target/home/.local/bin/rust-cache-maintenance"

  if is_linux; then
    verify_absent ".config/sccache/config"
    verify_symlink ".config/mise/config.linux.toml" "target/home/.config/mise/config.linux.toml"
    verify_symlink ".config/mise/mise.linux.lock" "target/home/.config/mise/mise.linux.lock"
    verify_symlink ".config/systemd/user/paseo.service" "target/home/.config/systemd/user/paseo-mise.service"
    verify_symlink ".config/systemd/user/rust-cache-maintenance.service" "target/home/.config/systemd/user/rust-cache-maintenance.service"
    verify_symlink ".config/systemd/user/rust-cache-maintenance.timer" "target/home/.config/systemd/user/rust-cache-maintenance.timer"
    verify_absent "Library"
    verify_absent ".handy"
    verify_absent ".local/bin/coffee"
    verify_absent ".local/bin/keychain-run"
    verify_absent ".local/bin/lidawake"
    verify_absent ".config/fish/conf.d/nanobrew.fish"
    verify_absent ".config/fish/conf.d/macos-apps.fish"
    verify_absent ".config/fish/functions/ct.fish"
    verify_absent ".config/zsh/aliases.d/coffee.zsh"
    verify_absent ".config/zsh/aliases.d/gh-keychain.zsh"
    if grep -Fq 'orbstack' "${check_home}/.ssh/config"; then
      error "Linux SSH config contains the OrbStack include"
      return 1
    fi
  else
    verify_symlink ".local/bin/lidawake" "target/home/.local/bin/lidawake"
    verify_no_template_delimiters "Library/LaunchAgents/sh.paseo.daemon.plist"
    verify_no_template_delimiters "Library/LaunchAgents/com.jkomyno.rust-cache-maintenance.plist"
    verify_absent "Library/Application Support/Mozilla.sccache/config"
    verify_file_matches_source "Library/Application Support/com.pais.handy/settings_store.json" "target/home/.handy/settings_store.json"
  fi
}

# fish writes this file on its first run, which setup triggers before apply.
seed_fish_default_config() {
  mkdir -p "${check_home}/.config/fish"
  printf 'if status is-interactive\n    # Commands to run in interactive sessions can go here\nend\n' \
    >"${check_home}/.config/fish/config.fish"
}

main() {
  parse_args "$@"
  trap cleanup EXIT

  mise_bin >/dev/null || {
    error "mise is missing"
    return 127
  }

  check_home="$(mktemp -d)"
  seed_local_claude_skill

  log "Checking repository mise bootstrap dotfiles status against temporary HOME"
  run_mise_dotfiles status

  log "Checking repository mise bootstrap dotfiles dry-run against temporary HOME"
  run_mise_dotfiles apply --dry-run

  log "Applying repository mise bootstrap dotfiles into temporary HOME"
  verify_check_mode
  seed_fish_default_config
  run_mise_dotfiles apply --yes
  run_claude_skill_links "${check_home}" --check
  verify_dotfiles
  verify_legacy_directory_link_migration
  verify_unrelated_directory_link_is_preserved
  bash "${SCRIPT_DIR}/update-flow-check.sh"
}

main "$@"
