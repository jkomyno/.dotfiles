#!/usr/bin/env bash
# update.sh — one command to update every managed layer of these dotfiles.
#
# Components:
#   mise      Install active tools at their locked versions.
#   casks     Install Fairy Cursor, converge Grok Build, and update nanobrew casks (macOS).
#   formulae  Converge and upgrade nanobrew exceptional formulae (macOS).
#   plugins   Register/update managed coding-agent marketplaces and Pi extensions.
#   vscode    Install managed VS Code extensions that are missing.
#   skills    Move the skills corpus submodules to origin/main and recompose the skill views.
#   codex     Upgrade just the Codex CLI via mise (subset of `mise`).
#   pi        Upgrade just the pi coding agent via mise and refresh its model catalogs.
#   self      Pull, follow the private checkouts, re-apply dotfiles and work contexts, then restore agent adapters.
#   all       Update every managed layer from the checked-in revisions (default).
#
# Each component mutates its own store, not just tracked files: `mise` upgrades
# selected tools to their locked versions, `casks`/`formulae` update
# installed apps, `plugins` updates managed agent plugin state under $HOME,
# and explicit `skills` updates leave the new submodule pointers to commit.
# `all` and `self` re-apply managed dotfiles via `mise bootstrap dotfiles apply`.
#
# Usage:
#   scripts/dotfiles/update.sh [--check] [COMPONENT ...]
#   just update            # all
#   just update mise       # one component
#   just update-check      # non-mutating preview of all components

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=./lib.sh
source "${SCRIPT_DIR}/lib.sh"
use_gh_git_credentials

CHECK_ONLY=false
COMPONENTS=()
UPDATE_FAILURES=0

CODEX_MISE_TOOL="npm:@openai/codex"
PI_MISE_TOOL="github:earendil-works/pi"
readonly NANOBREW_PREFIX="${NANOBREW_PREFIX:-/opt/nanobrew/prefix}"

usage() {
  cat <<'USAGE'
Usage: scripts/dotfiles/update.sh [--check] [COMPONENT ...]

Update every managed layer of these dotfiles with one interface.
The default follows checked-in skills revisions. Select skills to advance to origin/main.

Components: all (default) mise casks formulae plugins vscode skills codex pi self

Options:
  --check   Non-mutating preview: show what each component would change.
  -h|--help Show this help.
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --check | --dry-run)
      CHECK_ONLY=true
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    all | mise | casks | formulae | plugins | vscode | skills | codex | pi | self)
      COMPONENTS+=("$1")
      shift
      ;;
    *)
      error "unknown component or option: $1"
      usage >&2
      exit 2
      ;;
  esac
done

if [[ ${#COMPONENTS[@]} -eq 0 ]]; then
  COMPONENTS=(all)
fi

# --- helpers ---------------------------------------------------------------

versions_script() { printf '%s/versions.sh' "${SCRIPT_DIR}"; }

record_failure() {
  warn "$1"
  UPDATE_FAILURES=$((UPDATE_FAILURES + 1))
}

bundle_package_names() {
  # Print bare package names from a Brewfile for a given kind (brew|cask).
  local file="$1" kind="$2"
  [[ -r "${file}" ]] || return 0
  sed -nE "s/^[[:space:]]*${kind}[[:space:]]+\"([^\"]+)\".*/\1/p" "${file}"
}

is_managed_nanobrew_cask() {
  local name="$1"
  [[ -d "${NANOBREW_PREFIX}/Caskroom/${name}" ]]
}

# --- components ------------------------------------------------------------

update_mise() {
  # ${arr[@]+"${arr[@]}"} is the Bash-3.2-safe empty-array expansion the rest of
  # this repo uses: a bare "${tool_args[@]}" on an empty array aborts under set -u.
  local -a tool_args=("$@")
  if [[ "${CHECK_ONLY}" == true ]]; then
    log "mise: previewing locked tool installation"
    bash "$(versions_script)" --sync-check ${tool_args[@]+"${tool_args[@]}"}
  else
    log "mise: installing selected tools from source locks"
    bash "$(versions_script)" --sync ${tool_args[@]+"${tool_args[@]}"}
  fi
}

update_codex() { update_mise "${CODEX_MISE_TOOL}"; }
update_pi() {
  update_mise "${PI_MISE_TOOL}" || return 1
  [[ "${CHECK_ONLY}" == true ]] && return 0
  log "pi: refreshing model catalogs"
  run_source_mise exec "${PI_MISE_TOOL}" -- pi update --models
}

update_bundle() {
  # $1 = human title, $2 = Brewfile path, $3 = kind (cask|brew)
  local title="$1" bundle="$2" kind="$3"
  is_macos || {
    info "${title}: skipping on $(os_name) (macOS-only bundle)"
    return 0
  }
  [[ -r "${bundle}" ]] || {
    warn "${title}: bundle not found: ${bundle#"${DOTFILES_ROOT}"/}"
    return 0
  }

  # Export the nanobrew bin in this function's own scope so later nb calls
  # resolve — a command-substitution helper would lose the PATH change to its
  # subshell.
  export PATH="${NANOBREW_BIN_DIR:-/opt/nanobrew/prefix/bin}:${PATH}"
  if ! have nb; then
    warn "${title}: nanobrew (nb) is not available; run install/macos/common/nanobrew.sh"
    return 0
  fi

  local nb_version
  nb_version="$(nanobrew_installed_version nb)"
  if ! nanobrew_version_at_least "${nb_version}" "${NANOBREW_MINIMUM_VERSION}"; then
    warn "${title}: nanobrew ${nb_version:-unknown} is older than required ${NANOBREW_MINIMUM_VERSION}; run install/macos/common/nanobrew.sh"
    return 1
  fi

  local -a names=()
  local -a package_args=()
  [[ "${kind}" == cask ]] && package_args+=(--cask)
  while IFS= read -r n; do [[ -n "${n}" ]] && names+=("${n}"); done \
    < <(bundle_package_names "${bundle}" "${kind}")

  local -a managed_names=()
  local name
  for name in ${names[@]+"${names[@]}"}; do
    if [[ "${kind}" != cask ]] || is_managed_nanobrew_cask "${name}"; then
      managed_names+=("${name}")
    fi
  done

  if [[ "${CHECK_ONLY}" == true ]]; then
    log "${title}: outdated report via nb"
    if [[ ${#managed_names[@]} -gt 0 ]]; then
      nb outdated ${package_args[@]+"${package_args[@]}"} "${managed_names[@]}" || {
        warn "${title}: nanobrew outdated report failed"
        return 1
      }
    fi
    return 0
  fi

  log "${title}: converging bundle via nb"
  local rc=0
  # Converge the (component-scoped) bundle, then upgrade only its packages.
  # A bare `nb upgrade` would upgrade the whole nanobrew prefix, so a
  # cask-only run must not touch formulae and vice versa.
  if [[ "${kind}" == cask ]]; then
    NANOBREW_BIN_DIR="${NANOBREW_BIN_DIR:-/opt/nanobrew/prefix/bin}" \
      NANOBREW_CASKS_BUNDLE="${bundle}" \
      bash "${DOTFILES_ROOT}/install/macos/common/nanobrew-casks.sh" || {
      warn "${title}: nanobrew bundle did not converge"
      rc=1
    }
    managed_names=()
    for name in ${names[@]+"${names[@]}"}; do
      is_managed_nanobrew_cask "${name}" && managed_names+=("${name}")
    done
  else
    nb bundle install "${bundle}" || { warn "${title}: nanobrew bundle did not converge"; rc=1; }
  fi
  if [[ ${#managed_names[@]} -gt 0 ]]; then
    nb upgrade ${package_args[@]+"${package_args[@]}"} "${managed_names[@]}" || {
      warn "${title}: nanobrew package upgrade failed"
      rc=1
    }
  fi
  # Non-zero when the managed bundle did not converge, so `just update casks`
  # signals failure; `all` records it and continues with the other components.
  return "${rc}"
}

update_casks() {
  is_macos || return 0
  local fairy_cursor_flag="" mise_flag="" rc=0
  if [[ "${CHECK_ONLY}" == true ]]; then
    fairy_cursor_flag=--check
    mise_flag=--dry-run
  fi
  "${DOTFILES_ROOT}/tasks/install/macos/fairy-cursor" ${fairy_cursor_flag:+"$fairy_cursor_flag"} || return 1
  [[ "${DOTFILES_PROFILE}" == full ]] || return 0
  "${DOTFILES_ROOT}/tasks/install/macos/grok-build.sh" ${mise_flag:+"$mise_flag"} || rc=1
  update_bundle "casks" "${DOTFILES_ROOT}/install/macos/common/nanobrew-casks.Brewfile" "cask" || rc=1
  return "${rc}"
}

update_formulae() {
  update_bundle "formulae" "${DOTFILES_ROOT}/install/macos/common/nanobrew-formulae.Brewfile" "brew"
}

update_plugins() {
  local agents="${DOTFILES_ROOT}/install/common/agents.sh"
  local pi_cmd rc=0
  [[ -f "${agents}" ]] || {
    warn "plugins: installer not found: ${agents#"${DOTFILES_ROOT}"/}"
    return 0
  }
  if [[ "${CHECK_ONLY}" == true ]]; then
    log "plugins: reporting configured vs installed agent plugins"
    bash "${agents}" --check || rc=1
    if pi_cmd="$(run_source_mise which pi 2>/dev/null)" && [[ -x "${pi_cmd}" ]]; then
      "${pi_cmd}" list || rc=1
    fi
  else
    log "plugins: registering marketplaces and updating enabled agent plugins"
    bash "${agents}" --update || rc=1
    log "plugins: updating Pi extensions"
    if [[ "${DOTFILES_PROFILE}" == full ]]; then
      run_source_mise exec "${PI_MISE_TOOL}" -- pi update --extensions || rc=1
    else
      sync_selected_pi_packages || rc=1
    fi
  fi
  return "${rc}"
}

update_vscode() {
  local installer="${DOTFILES_ROOT}/install/common/vscode-extensions.sh"
  [[ -f "${installer}" ]] || {
    warn "vscode: installer not found: ${installer#"${DOTFILES_ROOT}"/}"
    return 0
  }
  if [[ "${CHECK_ONLY}" == true ]]; then
    log "vscode: reporting missing managed VS Code extensions"
    bash "${installer}" --check
  else
    log "vscode: installing missing managed VS Code extensions"
    bash "${installer}"
  fi
}

skills_submodules() {
  local path
  for path in vendor/skills vendor/skills-private; do
    [[ -e "${DOTFILES_ROOT}/${path}/.git" ]] && printf '%s\n' "${path}"
  done
}

check_pstack() {
  bash "${DOTFILES_ROOT}/target/home/.local/bin/pstack-skill" check || warn "skills: pstack upstream check failed"
}

update_skills() {
  check_pstack
  local path repo upstream worktree rc=0
  while IFS= read -r path; do
    repo="${DOTFILES_ROOT}/${path}"
    if [[ "${CHECK_ONLY}" == true ]]; then
      if ! upstream="$(git -C "${repo}" ls-remote --exit-code origin refs/heads/main)"; then
        warn "skills: could not check upstream for ${path}"
        rc=1
      elif [[ "${upstream%%[[:space:]]*}" == "$(git -C "${repo}" rev-parse HEAD)" ]]; then
        info "skills: ${path} is current"
      else
        info "skills: ${path} differs from upstream (origin/main is ${upstream%%[[:space:]]*})"
      fi
      continue
    fi
    if ! git -C "${repo}" fetch --quiet origin refs/heads/main; then
      warn "skills: could not fetch ${path}"
      rc=1
      continue
    fi
    if git -C "${repo}" merge-base --is-ancestor FETCH_HEAD HEAD; then
      info "skills: ${path} already contains origin/main"
      continue
    fi
    if ! worktree="$(GIT_OPTIONAL_LOCKS=0 git -C "${repo}" status --porcelain --ignore-submodules=none --untracked-files=normal)" ||
      [[ -n "${worktree}" ]] || ! git -C "${repo}" merge-base --is-ancestor HEAD FETCH_HEAD; then
      warn "skills: ${path} has local changes or diverged from origin/main"
      rc=1
      continue
    fi
    log "skills: moving ${path} to origin/main; commit the submodule pointer"
    git -C "${repo}" checkout --quiet --detach FETCH_HEAD || rc=1
  done < <(skills_submodules)
  if [[ "${CHECK_ONLY}" == true ]]; then
    bash "${SCRIPT_DIR}/claude-skill-links.sh" --plan || rc=1
  else
    bash "${SCRIPT_DIR}/claude-skill-links.sh" || rc=1
  fi
  return "${rc}"
}

# self is two phases so `all` can pull BEFORE updating tools/plugins (so they
# install from the freshest manifests) and apply AFTER (so fresh configs
# are deployed). The standalone `self` component runs both.
self_pull() {
  local worktree
  # vendor/dotfiles-private follows its own origin/main, so its pointer never counts as a local change.
  worktree="$(GIT_OPTIONAL_LOCKS=0 git -C "${DOTFILES_ROOT}" status --porcelain --ignore-submodules=none --untracked-files=normal \
    -- . ':(exclude)vendor/dotfiles-private')" || return 1
  if [[ -n "${worktree}" ]]; then
    warn "self: working tree is dirty; skipping 'git pull' to avoid clobbering changes"
    return 0
  fi
  if [[ "${CHECK_ONLY}" == true ]]; then
    info "self: would run 'git pull --ff-only'"
    git -C "${DOTFILES_ROOT}" fetch --dry-run --no-write-fetch-head 2>&1 | sed 's/^/  /' || true
    return 0
  fi
  if ! git -C "${DOTFILES_ROOT}" pull --ff-only; then
    warn "self: git pull --ff-only failed"
    return 1
  fi
  # Follow pointer changes the pull brought. The private overlay stays opt-in.
  local path
  while IFS= read -r path; do
    git -C "${DOTFILES_ROOT}" submodule update --checkout "${path}" || warn "self: could not update ${path}"
  done < <(skills_submodules)
}

# Check out the private repositories this machine can read and move the work
# contexts checkout to origin/main, before dotfiles and contexts apply.
sync_private() {
  local -a args=()
  [[ "${CHECK_ONLY}" == true ]] && args+=(--check)
  bash "${SCRIPT_DIR}/private.sh" ${args[@]+"${args[@]}"} || {
    warn "self: private checkouts did not converge"
    return 1
  }
}

self_apply() {
  local mode=--yes
  [[ "${CHECK_ONLY}" == true ]] && mode=--dry-run
  "${SCRIPT_DIR}/dotfiles.sh" apply "${mode}"
}

# Work contexts are machine-local (~/.config/dotfiles/contexts.toml); apply
# them before the agent adapters, which compose one view per context home.
apply_contexts() {
  local -a args=()
  [[ "${CHECK_ONLY}" == true ]] && args+=(--plan)
  python3 -Bs "${SCRIPT_DIR}/contexts.py" ${args[@]+"${args[@]}"} || {
    warn "self: work contexts did not converge"
    return 1
  }
}

restore_agent_adapters() {
  local agents="${DOTFILES_ROOT}/install/common/agents.sh"
  local -a agent_args=()
  [[ "${CHECK_ONLY}" == true ]] && agent_args+=(--check)
  if ! bash "${agents}" ${agent_args[@]+"${agent_args[@]}"}; then
    warn "self: agent adapters did not fully converge after dotfiles apply"
    return 1
  fi
}

update_self() {
  local rc=0
  log "self: updating the checkout, re-applying dotfiles, and restoring agent adapters"
  self_pull || rc=1
  sync_private || rc=1
  self_apply || return 1
  apply_contexts || rc=1
  restore_agent_adapters || rc=1
  return "${rc}"
}

run_component() {
  case "$1" in
    formulae|vscode)
      if [[ "${DOTFILES_PROFILE}" != full ]]; then info "$1: skipped (full profile only)"; return 0; fi ;;
  esac
  case "$1" in
    mise) update_mise ;;
    codex) update_codex ;;
    pi) update_pi ;;
    casks) update_casks ;;
    formulae) update_formulae ;;
    plugins) update_plugins ;;
    vscode) update_vscode ;;
    skills) update_skills ;;
    self) update_self ;;
    all)
      # Pull the checkout and its skills pins first, then update tools/packages.
      # Apply managed files and skill views before updating agent plugins.
      # Each step is fault-tolerant: one failure warns and the rest still run.
      self_pull || record_failure "update: self (pull) reported issues"
      sync_private || record_failure "update: private checkouts reported issues"
      update_mise || record_failure "update: mise component reported issues"
      run_component casks || record_failure "update: casks component reported issues"
      run_component formulae || record_failure "update: formulae component reported issues"
      run_component vscode || record_failure "update: vscode component reported issues"
      check_pstack
      if self_apply; then
        apply_contexts || record_failure "update: work contexts reported issues"
        update_plugins || record_failure "update: plugins component reported issues"
      else
        record_failure "update: self (apply) reported issues"
      fi
      ;;
    *)
      error "unknown component: $1"
      return 2
      ;;
  esac
}

main() {
  profile_resolve
  profile_report
  export MISE_LOCKED=1
  local mode="apply"
  [[ "${CHECK_ONLY}" == true ]] && mode="check"
  log "update (${mode}): ${COMPONENTS[*]}"
  local component
  for component in "${COMPONENTS[@]}"; do
    run_component "${component}" || record_failure "update: ${component} component reported issues"
  done
  if [[ "${UPDATE_FAILURES}" -gt 0 ]]; then
    warn "update completed with ${UPDATE_FAILURES} failed component(s)"
    return 1
  fi
  log "update complete"
}

main "$@"
