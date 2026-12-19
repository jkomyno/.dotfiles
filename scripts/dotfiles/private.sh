#!/usr/bin/env bash
# Check out the private repositories this machine can read, and keep the work
# contexts checkout on origin/main.
#
#   vendor/skills-private    pinned: checked out once at the committed pointer.
#                            `just update skills` advances it.
#   vendor/dotfiles-private  follows origin/main on branch main, so a contexts.toml
#                            edit never needs a commit in this repository.
#
# A repository GitHub will not serve without a prompt is skipped with an info
# line: a machine without access, or a new Mac before gh sign-in. A following
# checkout with uncommitted changes or unpublished commits is left as is, with
# a warning.
#
# Usage: scripts/dotfiles/private.sh [--check]

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/dotfiles/lib.sh
source "${SCRIPT_DIR}/lib.sh"

PRIVATE_CHECKOUTS=(
  "vendor/skills-private|pinned"
  "vendor/dotfiles-private|follow"
)
CHECK_ONLY=false

case "${1:-}" in
  "") ;;
  --check) CHECK_ONLY=true ;;
  -h | --help)
    printf 'Usage: scripts/dotfiles/private.sh [--check]\n'
    exit 0
    ;;
  *)
    error "unknown option: $1"
    exit 2
    ;;
esac

# Fail instead of asking: setup and updates run unattended.
export GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh} -o BatchMode=yes"
unset GIT_ASKPASS SSH_ASKPASS

submodule_url() {
  git -C "${DOTFILES_ROOT}" config --get "submodule.$1.url" ||
    git -C "${DOTFILES_ROOT}" config --file "${DOTFILES_ROOT}/.gitmodules" --get "submodule.$1.url"
}

short() { git -C "$1" rev-parse --short "$2"; }

check_out() {
  local path="$1" mode="$2" url
  url="$(submodule_url "${path}")" || {
    warn "private: ${path} is not a submodule of this checkout"
    return 1
  }
  local err
  if ! err="$(git ls-remote --quiet --exit-code "${url}" HEAD 2>&1 >/dev/null)"; then
    info "private: ${url} is not readable without a prompt; skipping ${path} (sign in with gh auth login, then run: just private)"
    [[ -z "${err}" ]] || info "private: git said: ${err//$'\n'/; }"
    return 0
  fi
  if [[ "${CHECK_ONLY}" == true ]]; then
    info "private: would check out ${path}"
    return 0
  fi
  log "private: checking out ${path}"
  case "${mode}" in
    pinned) git -C "${DOTFILES_ROOT}" submodule update --quiet --init --checkout -- "${path}" ;;
    follow)
      git -C "${DOTFILES_ROOT}" submodule update --quiet --init --remote --checkout -- "${path}" &&
        follow_main "${path}"
      ;;
  esac
}

follow_main() {
  local path="$1" repo="${DOTFILES_ROOT}/$1" changes upstream branch shown
  shown="$(printf '%q' "${repo}")"
  if [[ "${CHECK_ONLY}" == true ]]; then
    if ! upstream="$(git -C "${repo}" ls-remote --exit-code origin refs/heads/main 2>/dev/null)"; then
      info "private: cannot read origin/main of ${path}; it would stay at $(short "${repo}" HEAD)"
    elif [[ "${upstream%%[[:space:]]*}" == "$(git -C "${repo}" rev-parse HEAD)" ]]; then
      info "private: ${path} is current"
    else
      info "private: ${path} would follow origin/main (${upstream%%[[:space:]]*})"
    fi
    return 0
  fi
  if ! git -C "${repo}" fetch --quiet origin +refs/heads/main:refs/remotes/origin/main 2>/dev/null; then
    info "private: could not fetch ${path}; keeping $(short "${repo}" HEAD)"
    return 0
  fi
  changes="$(GIT_OPTIONAL_LOCKS=0 git -C "${repo}" status --porcelain --untracked-files=normal)" || return 1
  if [[ -n "${changes}" ]]; then
    warn "private: ${path} has uncommitted changes; leaving it at $(short "${repo}" HEAD). Publish them: git -C ${shown} add -A && git -C ${shown} commit && git -C ${shown} push origin HEAD:main"
    return 0
  fi
  if ! git -C "${repo}" merge-base --is-ancestor HEAD refs/remotes/origin/main; then
    warn "private: ${path} has commits origin/main lacks; leaving it as is. Publish them: git -C ${shown} pull --rebase origin main && git -C ${shown} push origin HEAD:main"
    return 0
  fi
  branch="$(git -C "${repo}" symbolic-ref --quiet --short HEAD || true)"
  case "${branch}" in
    main)
      if [[ "$(git -C "${repo}" rev-parse HEAD)" == "$(git -C "${repo}" rev-parse refs/remotes/origin/main)" ]]; then
        info "private: ${path} is current"
        return 0
      fi
      git -C "${repo}" merge --quiet --ff-only refs/remotes/origin/main || return 1
      ;;
    "")
      if git -C "${repo}" show-ref --verify --quiet refs/heads/main &&
        ! git -C "${repo}" merge-base --is-ancestor refs/heads/main refs/remotes/origin/main; then
        warn "private: branch main of ${path} has commits origin/main lacks; leaving the checkout detached"
        return 0
      fi
      git -C "${repo}" checkout --quiet -B main --track origin/main || return 1
      ;;
    *)
      warn "private: ${path} is on branch ${branch}, not main; leaving it as is"
      return 0
      ;;
  esac
  log "private: ${path} follows origin/main at $(short "${repo}" HEAD)"
}

main() {
  local entry path mode rc=0
  # The tracked Git config asks gh for GitHub credentials.
  if ! have gh && mise_cmd="$(mise_bin)"; then
    eval "$("${mise_cmd}" activate bash)" 2>/dev/null || true
  fi
  for entry in "${PRIVATE_CHECKOUTS[@]}"; do
    IFS='|' read -r path mode <<<"${entry}"
    if [[ ! -e "${DOTFILES_ROOT}/${path}/.git" ]]; then
      check_out "${path}" "${mode}" || rc=1
    elif [[ "${mode}" == follow ]]; then
      follow_main "${path}" || rc=1
    fi
  done
  return "${rc}"
}

main
