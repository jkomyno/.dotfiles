#!/usr/bin/env bash
# Drive the setup questions through the test-only answers file, in temporary homes.
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/dotfiles/lib.sh
source "${SCRIPT_DIR}/lib.sh"

tmp="$(mktemp -d)"
trap 'rm -rf "${tmp}"' EXIT
unset DOTFILES_SELECTION DOTFILES_PROFILE DOTFILES_BUNDLES DOTFILES_ACTIVATE_PROFILE DOTFILES_CONFIGURE_INPUT

# staged HOME ANSWERS ARGS...: run the staged setup with ANSWERS, or no answers file when empty.
staged() {
  local home="${tmp}/$1" answers="$2"
  shift 2
  mkdir -p "${home}"
  env HOME="${home}" XDG_CONFIG_HOME="${home}/.config" XDG_STATE_HOME="${home}/.local/state" \
    XDG_DATA_HOME="${home}/.local/share" XDG_CACHE_HOME="${home}/.cache" \
    DOTFILES_CONTEXTS_FILE="${home}/.config/dotfiles/contexts.toml" \
    ${answers:+DOTFILES_CONFIGURE_INPUT="${answers}"} \
    /bin/bash "${SCRIPT_DIR}/mise-setup-staged.sh" "$@" </dev/null >"${tmp}/out" 2>&1
}

answers() {
  printf '%s\n' "$@" >"${tmp}/answers"
  printf '%s\n' "${tmp}/answers"
}

expect() {
  grep -qF -- "$1" "${tmp}/out" || {
    cat "${tmp}/out" >&2
    error "setup questions: expected '$1'"
    return 1
  }
}

refuse() {
  if grep -qF -- "$1" "${tmp}/out"; then
    cat "${tmp}/out" >&2
    error "setup questions: unexpected '$1'"
    return 1
  fi
}

mkdir -p "${tmp}/full/.config/dotfiles"
printf 'essentials\n' >"${tmp}/full/.config/dotfiles/profile"
staged full "$(answers y "" n)" --configure
expect "Profile full (requested)"
expect "No changes made."
[[ "$(cat "${tmp}/full/.config/dotfiles/profile")" == essentials ]]
[[ ! -e "${tmp}/full/.config/dotfiles/contexts.toml" ]]

staged work "$(answers n y y n n n n)"
expect "bundles: essentials web go"
expect "No changes made."
[[ ! -e "${tmp}/work/.config/dotfiles/profile" ]]

staged acme "$(answers n n n n n y personal y acme "" me@acme.example n y)" --only install:common:contexts
expect "Pick a new name other than personal."
expect "Work contexts: acme"
[[ "$(cat "${tmp}/acme/.config/dotfiles/profile")" == essentials ]]
grep -qxF '[contexts.acme]' "${tmp}/acme/.config/dotfiles/contexts.toml"
grep -qxF 'root = "~/work/acme"' "${tmp}/acme/.config/dotfiles/contexts.toml"
grep -qxF 'git_email = "me@acme.example"' "${tmp}/acme/.config/dotfiles/contexts.toml"
[[ -f "${tmp}/acme/work/acme/.config/mise/conf.d/dotfiles-context.toml" ]]

staged plan "$(answers y "" y)" --plan --only install:common:contexts
refuse "personal workstation"

staged quiet "" --only install:common:contexts
refuse "personal workstation"
expect "Profile full (default)"

if staged notty "" --configure --only install:common:contexts; then
  error "setup questions ran without a terminal"
  exit 1
fi
expect "--configure needs an interactive terminal outside CI"

if staged planned "$(answers y)" --configure --plan; then
  error "setup questions combined with --plan"
  exit 1
fi
refuse "personal workstation"

info "setup questions cover the full, work and work-context answers and stay out of plans and non-terminal runs"
