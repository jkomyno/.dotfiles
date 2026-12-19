#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/dotfiles/lib.sh
source "${SCRIPT_DIR}/lib.sh"
# shellcheck source=scripts/dotfiles/configure.sh
source "${SCRIPT_DIR}/configure.sh"

mode="run"
force_dotfiles="false"
configure="false"
requested_profile=""
extra_bundles=()
filter_from_index=1
filter_until_index=0
from_filter=""
until_filter=""
only_filters=()
skip_filters=()

setup_plan=(
  "task|install:linux:packages|install/linux/common/packages.sh"
  "task|install:common:ssh|install/common/ssh.sh"
  "task|install:macos:sudoers-nopasswd|install/macos/common/sudoers-nopasswd.sh"
  "task|install:macos:command-line-tools|install/macos/common/command_line_tools.sh"
  "task|install:macos:nanobrew|install/macos/common/nanobrew.sh"
  "task|install:macos:nanobrew-casks|install/macos/common/nanobrew-casks.sh"
  "task|install:macos:grok-build|tasks/install/macos/grok-build.sh"
  "task|install:macos:ghostty-terminfo|install/macos/common/ghostty-terminfo.sh"
  "task|install:macos:nanobrew-formulae|install/macos/common/nanobrew-formulae.sh"
  "task|install:macos:tailscale|install/macos/common/tailscale.sh"
  "dotfiles|mise:bootstrap:dotfiles:apply|mise.toml|target/home"
  "task|install:linux:login-shell|install/linux/common/login-shell.sh"
  "task|install:common:mise|install/common/mise.sh"
  "task|install:common:rust-cache|install/common/rust-cache.sh"
  "task|install:common:git|install/common/git.sh"
  "task|install:common:git-signing|install/common/git-signing.sh"
  "task|install:common:gh|install/common/gh.sh"
  "task|install:common:private|scripts/dotfiles/private.sh"
  "task|install:common:contexts|scripts/dotfiles/contexts.py"
  "task|install:common:claude|install/common/claude.sh"
  "task|install:common:agents|install/common/agents.sh"
  "task|install:common:vscode-extensions|install/common/vscode-extensions.sh"
  "task|install:macos:defaults|install/macos/common/defaults.sh"
  "task|install:macos:fairy-cursor|tasks/install/macos/fairy-cursor"
  "task|install:macos:spotlight|tasks/install/macos/spotlight.sh"
  "task|install:common:portless-trust|tasks/install/common/portless-trust.sh"
)

# Steps allowed to fail without aborting the staged run. These fetch things over
# the network (the Claude Code installer, coding-agent plugins, local-LLM assets)
# or depend on host state a fresh/headless run may lack (sudo for the tailscaled
# daemon or the portless CA), so a flaky download or
# a missing prerequisite must not block the remaining setup (notably macOS
# defaults, which runs after them). They can also be skipped outright via their
# own DOTFILES_SKIP_* env vars.
optional_steps=(
  "install:macos:sudoers-nopasswd"
  "install:macos:tailscale"
  "install:common:rust-cache"
  "install:common:private"
  "install:common:claude"
  "install:common:agents"
  "install:common:vscode-extensions"
  "install:macos:spotlight"
  "install:common:portless-trust"
)

step_is_optional() {
  local name="$1"
  local step
  for step in "${optional_steps[@]}"; do
    [[ "${step}" == "${name}" ]] && return 0
  done
  return 1
}

usage() {
  cat <<'USAGE'
Usage: scripts/dotfiles/mise-setup-staged.sh [options]

Run the staged mise setup sequence for this repository.

Options:
  --profile NAME      Select essentials, work or full for this run.
  --with BUNDLE       Add a bundle to an explicit profile (repeatable).
  --configure         Ask the setup questions again, then run with the answers.
  --plan              Print the planned task order without running it.
  --check             Validate the staged setup plan without running it.
  --force-dotfiles    Pass --force to `mise bootstrap dotfiles apply`.
  --from STEP         Start at STEP, matched by step number or name.
  --until STEP        Stop after STEP, matched by step number or name.
  --only STEP         Run only STEP, matched by step number or name. Repeatable.
  --skip STEP         Skip STEP, matched by step number or name. Repeatable.
  -h, --help          Show this help.

By default this script runs installers and applies dotfiles to the current HOME.
Use --plan or --check for non-mutating validation. A run in a terminal with no
--profile and no saved ~/.config/dotfiles/profile asks the setup questions
first, as --configure does.
USAGE
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --profile)
        [[ -z "${requested_profile}" && -n "${2:-}" ]] || { error "specify --profile once with a name"; exit 2; }
        requested_profile="$2"
        shift
        ;;
      --with)
        [[ -n "${2:-}" ]] || { error "--with needs a bundle"; exit 2; }
        extra_bundles+=("$2")
        shift
        ;;
      --plan)
        mode="plan"
        ;;
      --check)
        mode="check"
        ;;
      --force-dotfiles)
        force_dotfiles="true"
        ;;
      --configure)
        configure="true"
        ;;
      --from)
        [[ $# -ge 2 ]] || {
          error "--from requires a step number or name"
          exit 2
        }
        from_filter="$2"
        shift
        ;;
      --until)
        [[ $# -ge 2 ]] || {
          error "--until requires a step number or name"
          exit 2
        }
        until_filter="$2"
        shift
        ;;
      --only)
        [[ $# -ge 2 ]] || {
          error "--only requires a step number or name"
          exit 2
        }
        only_filters+=("$2")
        shift
        ;;
      --skip)
        [[ $# -ge 2 ]] || {
          error "--skip requires a step number or name"
          exit 2
        }
        skip_filters+=("$2")
        shift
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

step_ref_matches() {
  local ref="$1"
  local index="$2"
  local name="$3"

  [[ "${ref}" == "${index}" || "${ref}" == "${name}" ]]
}

step_index_for_ref() {
  local ref="$1"
  local index=1
  local entry kind name hook source

  for entry in "${setup_plan[@]}"; do
    IFS='|' read -r kind name hook source <<<"${entry}"
    if step_ref_matches "${ref}" "${index}" "${name}"; then
      printf '%s\n' "${index}"
      return 0
    fi
    index=$((index + 1))
  done

  return 1
}

validate_step_ref() {
  local ref="$1"

  if step_index_for_ref "${ref}" >/dev/null; then
    return 0
  fi

  error "unknown setup step: ${ref}"
  return 1
}

configure_step_filters() {
  local ref

  filter_until_index="${#setup_plan[@]}"

  if [[ -n "${from_filter}" ]]; then
    filter_from_index="$(step_index_for_ref "${from_filter}")" || {
      error "unknown --from setup step: ${from_filter}"
      return 1
    }
  fi

  if [[ -n "${until_filter}" ]]; then
    filter_until_index="$(step_index_for_ref "${until_filter}")" || {
      error "unknown --until setup step: ${until_filter}"
      return 1
    }
  fi

  if ((filter_from_index > filter_until_index)); then
    error "--from step must not come after --until step"
    return 1
  fi

  # ${arr[@]+"${arr[@]}"} keeps these empty-by-default arrays from tripping
  # `set -u` on the stock macOS /bin/bash 3.2, where "${arr[@]}" on an empty
  # array aborts with "unbound variable".
  for ref in ${only_filters[@]+"${only_filters[@]}"}; do
    validate_step_ref "${ref}" || return 1
  done

  for ref in ${skip_filters[@]+"${skip_filters[@]}"}; do
    validate_step_ref "${ref}" || return 1
  done
}

matches_any_step_ref() {
  local index="$1"
  local name="$2"
  shift 2

  local ref
  for ref in "$@"; do
    if step_ref_matches "${ref}" "${index}" "${name}"; then
      return 0
    fi
  done

  return 1
}

step_selected() {
  local index="$1"
  local name="$2"

  case "${name}" in
    install:linux:*) is_linux || return 1 ;;
    install:macos:*) is_macos || return 1 ;;
  esac
  case "${name}" in
    install:common:ssh|install:common:git|install:common:git-signing|install:common:gh) profile_identity || return 1 ;;
    install:common:rust-cache) profile_has system-engineering || return 1 ;;
    install:macos:sudoers-nopasswd) [[ "${DOTFILES_PROFILE}" == full && "${DOTFILES_ENABLE_NOPASSWD_SUDO:-0}" == 1 ]] || return 1 ;;
    install:macos:command-line-tools|install:macos:fairy-cursor|install:macos:spotlight|install:linux:packages) ;;
    install:macos:*|install:linux:login-shell|install:common:vscode-extensions) [[ "${DOTFILES_PROFILE}" == full ]] || return 1 ;;
  esac
  ((index >= filter_from_index && index <= filter_until_index)) || return 1

  if ((${#only_filters[@]} > 0)) && ! matches_any_step_ref "${index}" "${name}" "${only_filters[@]}"; then
    return 1
  fi

  if ((${#skip_filters[@]} > 0)) && matches_any_step_ref "${index}" "${name}" "${skip_filters[@]}"; then
    return 1
  fi

  return 0
}

run_repo_mise() {
  local mise_cmd
  mise_cmd="$(mise_bin)" || return 127

  env \
    MISE_AUTO_ENV="${MISE_AUTO_ENV:-true}" \
    MISE_CEILING_PATHS="$(dirname -- "${DOTFILES_ROOT}")" \
    MISE_TRUSTED_CONFIG_PATHS="${DOTFILES_ROOT}/mise.toml:${DOTFILES_ROOT}${MISE_TRUSTED_CONFIG_PATHS:+:${MISE_TRUSTED_CONFIG_PATHS}}" \
    "${mise_cmd}" -C "${DOTFILES_ROOT}" "$@"
}

run_repo_mise_dotfiles() {
  local args=(apply --yes)
  if [[ "${force_dotfiles}" == "true" ]]; then
    args+=(--force)
  fi

  "${SCRIPT_DIR}/dotfiles.sh" "${args[@]}"
}

print_plan() {
  local index=1
  local kind name hook source

  printf '%-4s %-9s %-36s %s\n' "#" "kind" "name" "source/hook"
  for entry in "${setup_plan[@]}"; do
    IFS='|' read -r kind name hook source <<<"${entry}"
    if ! step_selected "${index}" "${name}"; then
      index=$((index + 1))
      continue
    fi
    printf '%-4s %-9s %-36s %s -> %s\n' "${index}" "${kind}" "${name}" "${hook}" "${source:-${hook}}"
    index=$((index + 1))
  done
}

registered_tasks() {
  run_repo_mise tasks ls --local --name-only
}

check_task_registered() {
  local task="$1"
  local actual_tasks="$2"

  if grep -Fxq "${task}" <<<"${actual_tasks}"; then
    info "mise task exists: ${task}"
  else
    error "missing mise task: ${task}"
    return 1
  fi
}

check_setup_script() {
  local script="$1"

  [[ -f "${DOTFILES_ROOT}/${script}" ]] || {
    error "missing setup script: ${script}"
    return 1
  }

  info "script maps ${script}"
}

check_plan() {
  local actual_tasks
  local index=1
  local kind name hook source

  actual_tasks="$(registered_tasks | sort)"
  check_task_registered "setup:staged" "${actual_tasks}"

  for entry in "${setup_plan[@]}"; do
    IFS='|' read -r kind name hook source <<<"${entry}"
    if ! step_selected "${index}" "${name}"; then
      index=$((index + 1))
      continue
    fi
    case "${kind}" in
      task)
        check_task_registered "${name}" "${actual_tasks}"
        check_setup_script "${hook}"
        ;;
      dotfiles)
        [[ -f "${DOTFILES_ROOT}/${hook}" ]] || {
          error "missing mise bootstrap dotfiles config: ${hook}"
          return 1
        }
        [[ -d "${DOTFILES_ROOT}/${source}" ]] || {
          error "missing mise bootstrap dotfiles source tree: ${source}"
          return 1
        }
        info "dotfiles boundary exists: ${hook} -> ${source}"
        ;;
      *)
        error "unknown plan entry kind: ${kind}"
        return 1
        ;;
    esac
    index=$((index + 1))
  done

  run_repo_mise tasks validate --errors-only
}

run_plan() {
  local index=1
  local kind name hook source before

  for entry in "${setup_plan[@]}"; do
    IFS='|' read -r kind name hook source <<<"${entry}"
    if ! step_selected "${index}" "${name}"; then
      index=$((index + 1))
      continue
    fi
    case "${kind}" in
      task)
        log "Running ${name}"
        if step_is_optional "${name}"; then
          before="$(followup_count)"
          if ! run_repo_mise run --skip-tools --skip-deps --raw "${name}"; then
            warn "optional step failed: ${name} (continuing)"
            if [[ "$(followup_count)" == "${before}" ]]; then
              followup "${DOTFILES_ROOT}/scripts/dotfiles/mise-setup-staged.sh --only ${name}" "retry ${name}, which failed"
            fi
          fi
        else
          run_repo_mise run --skip-tools --skip-deps --raw "${name}"
        fi
        ;;
      dotfiles)
        log "Applying mise bootstrap dotfiles"
        run_repo_mise_dotfiles
        # New services and login shells must see the selection during tool installation.
        if [[ "${DOTFILES_ACTIVATE_PROFILE:-0}" == 1 ]]; then profile_save; fi
        ;;
      *)
        error "unknown plan entry kind: ${kind}"
        return 1
        ;;
    esac
    index=$((index + 1))
  done
}

# Ask only in a run: on request, or when nothing has chosen a profile yet.
questions_wanted() {
  if [[ "${configure}" == true ]]; then
    [[ "${mode}" == run ]] || { error "--configure runs setup; it cannot be combined with --plan or --check"; exit 2; }
    [[ -z "${requested_profile}" ]] || { error "--configure asks for the profile; drop --profile and --with"; exit 2; }
    configure_available || { error "--configure needs an interactive terminal outside CI"; exit 2; }
    return 0
  fi
  [[ "${mode}" == run && -z "${requested_profile}" && -z "${DOTFILES_SELECTION:-}" &&
    ! -e "${HOME}/.config/dotfiles/profile" ]] && configure_available
}

main() {
  local ask=false
  parse_args "$@"
  if questions_wanted; then
    ask=true
    configure_ask || exit 2
    requested_profile="${CONFIGURE_PROFILE}"
    extra_bundles=(${CONFIGURE_BUNDLES[@]+"${CONFIGURE_BUNDLES[@]}"})
  fi
  [[ -n "${requested_profile}" || ${#extra_bundles[@]} -eq 0 ]] || { error "--with requires --profile"; exit 2; }
  profile_resolve "${requested_profile}" ${extra_bundles[@]+"${extra_bundles[@]}"}
  profile_report
  export DOTFILES_STAGED_SETUP=1 MISE_LOCKED=1
  configure_step_filters
  if [[ "${ask}" == true ]]; then
    configure_summary
    print_plan >&2
    configure_yes_no "Apply?" yes || exit 2
    if [[ "${CONFIGURE_ANSWER}" != yes ]]; then
      configure_done "No changes made."
      exit 0
    fi
    configure_commit
    profile_save
  fi

  case "${mode}" in
    plan)
      print_plan
      if step_selected "$(step_index_for_ref mise:bootstrap:dotfiles:apply)" mise:bootstrap:dotfiles:apply; then
        "${SCRIPT_DIR}/dotfiles.sh" apply --dry-run
      fi
      ;;
    check)
      check_plan
      ;;
    run)
      # setup.sh passes its own list and prints it after its last step.
      if [[ -n "${DOTFILES_FOLLOWUPS:-}" ]]; then
        run_plan
      else
        DOTFILES_FOLLOWUPS="$(mktemp "${TMPDIR:-/tmp}/dotfiles-followups.XXXXXX")"
        export DOTFILES_FOLLOWUPS
        run_plan
        followups_report
        rm -f -- "${DOTFILES_FOLLOWUPS}"
      fi
      ;;
    *)
      error "unknown mode: ${mode}"
      return 1
      ;;
  esac
}

main "$@"
