#!/usr/bin/env bash
# Setup questions: the machine profile, optional bundles and work contexts.
#
# Sourced by setup.sh (first run with no saved selection) and by
# scripts/dotfiles/mise-setup-staged.sh (--configure, or a run with no saved
# selection). Plain bash 3.2, so it runs on a fresh Mac before Python exists.
# gum renders the prompts when it is on PATH; it is not a dependency.
#
# Answers stay in memory and in a staged copy of contexts.toml until the
# caller confirms with configure_commit; configure_done discards them.
# DOTFILES_CONFIGURE_INPUT names a file of answers, one per line. It exists
# for tests only and bypasses the terminal and CI checks.

CONFIGURE_PROFILE=""
CONFIGURE_BUNDLES=()
CONFIGURE_ANSWER=""
CONFIGURE_STAGED=""

CONFIGURE_PRIVATE_FILE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)/vendor/dotfiles-private/contexts.toml"

# The contexts file new answers go to, by the precedence of active_source in
# contexts.py, which needs Python this script cannot assume. agent-profile-check.py compares them.
configure_contexts_file() {
  if [[ -n "${DOTFILES_CONTEXTS_FILE:-}" ]]; then
    printf '%s\n' "${DOTFILES_CONTEXTS_FILE/#\~/${HOME}}"
  elif [[ -f "${CONFIGURE_PRIVATE_FILE}" ]]; then
    printf '%s\n' "${CONFIGURE_PRIVATE_FILE}"
  else
    printf '%s/.config/dotfiles/contexts.toml\n' "${HOME}"
  fi
}

# Questions need a terminal outside CI, or the test input file.
configure_available() {
  [[ -n "${DOTFILES_CONFIGURE_INPUT:-}" ]] && return 0
  [[ -z "${CI:-}" && -t 0 && -t 2 ]]
}

configure_line() { printf '%s\n' "$*" >&2; }

configure_gum() { [[ -z "${DOTFILES_CONFIGURE_INPUT:-}" ]] && command -v gum >/dev/null 2>&1; }

configure_read() {
  if [[ -n "${DOTFILES_CONFIGURE_INPUT:-}" ]]; then
    if IFS= read -r CONFIGURE_ANSWER <&8; then
      configure_line "${CONFIGURE_ANSWER}"
      return 0
    fi
  elif IFS= read -r CONFIGURE_ANSWER; then
    return 0
  fi
  configure_line ""
  configure_line "└  Setup questions ended without an answer."
  return 2
}

# configure_yes_no QUESTION yes|no: sets CONFIGURE_ANSWER to yes or no.
configure_yes_no() {
  local question="$1" default="$2" hint=y/N answer status=0
  [[ "${default}" == no ]] || hint=Y/n
  if configure_gum; then
    gum confirm --default="$([[ "${default}" == yes ]] && echo true || echo false)" "${question}" || status=$?
    case "${status}" in
      0) CONFIGURE_ANSWER=yes ;;
      1) CONFIGURE_ANSWER=no ;;
      *) return 2 ;;
    esac
    configure_line "◇  ${question}"
    configure_line "│  ${CONFIGURE_ANSWER}"
    return 0
  fi
  while :; do
    printf '◆  %s (%s) ' "${question}" "${hint}" >&2
    configure_read || return
    answer="$(printf '%s' "${CONFIGURE_ANSWER}" | tr '[:upper:]' '[:lower:]')"
    case "${answer}" in
      "") CONFIGURE_ANSWER="${default}" ;;
      y | yes) CONFIGURE_ANSWER=yes ;;
      n | no) CONFIGURE_ANSWER=no ;;
      *)
        configure_line "│  Answer yes or no."
        continue
        ;;
    esac
    configure_line "│  ${CONFIGURE_ANSWER}"
    return 0
  done
}

# configure_input QUESTION [DEFAULT]: sets CONFIGURE_ANSWER, DEFAULT when empty.
configure_input() {
  local question="$1" default="${2:-}" shown=""
  if configure_gum; then
    CONFIGURE_ANSWER="$(gum input --header "${question}" --value "${default}")" || return 2
  else
    [[ -z "${default}" ]] || shown=" (${default})"
    printf '◆  %s%s ' "${question}" "${shown}" >&2
    configure_read || return
    [[ -n "${CONFIGURE_ANSWER}" ]] || CONFIGURE_ANSWER="${default}"
  fi
  configure_line "│  ${CONFIGURE_ANSWER:-(none)}"
}

configure_context_names() {
  [[ -f "$1" ]] || return 0
  sed -n 's/^\[contexts\.\([a-z0-9-]*\)\][[:space:]]*$/\1/p' "$1"
}

# Shape checks only; contexts.py validates roots and bundles when it applies.
configure_add_context() {
  local name root email pattern='^[a-z0-9][a-z0-9-]*$'
  configure_input "Context name (lowercase letters, digits, dashes)" || return
  name="${CONFIGURE_ANSWER}"
  if [[ ! "${name}" =~ ${pattern} || "${name}" == personal ]] ||
    configure_context_names "${CONFIGURE_STAGED}" | grep -qxF -- "${name}"; then
    configure_line "│  Pick a new name other than personal."
    return 0
  fi
  configure_input "Folder whose projects belong to ${name}" "~/work/${name}" || return
  root="${CONFIGURE_ANSWER}"
  case "${root}" in
    *'"'* | *'\'* | *'*'* | *'?'* | *'['* | *']'*) root="" ;;
    "~/"?* | /?*) ;;
    *) root="" ;;
  esac
  if [[ -z "${root}" ]]; then
    configure_line "│  Use a folder under ~/ or an absolute path, without quotes or wildcards."
    return 0
  fi
  configure_input "Git email inside that folder (optional)" || return
  email="${CONFIGURE_ANSWER}"
  case "${email}" in
    "" | ?*@?*) ;;
    *) email=bad ;;
  esac
  case "${email}" in
    bad | *'"'* | *'\'* | *[[:space:]]*)
      configure_line "│  Use a plain email address, or leave it empty."
      return 0
      ;;
  esac
  {
    if [[ -s "${CONFIGURE_STAGED}" ]]; then printf '\n'; fi
    printf '[contexts.%s]\nroot = "%s"\n' "${name}" "${root}"
    if [[ -n "${email}" ]]; then printf 'git_email = "%s"\n' "${email}"; fi
  } >>"${CONFIGURE_STAGED}"
}

configure_contexts() {
  local file names
  file="$(configure_contexts_file)"
  CONFIGURE_STAGED="$(mktemp "${TMPDIR:-/tmp}/dotfiles-contexts.XXXXXX")" || return 2
  if [[ -f "${file}" ]]; then cp "${file}" "${CONFIGURE_STAGED}"; fi
  names="$(configure_context_names "${CONFIGURE_STAGED}" | tr '\n' ' ')"
  names="${names% }"
  configure_line "│"
  configure_line "│  Work contexts give a folder its own agent skills, plugins and Git identity."
  configure_line "│  Existing in ${file}: ${names:-none}"
  while :; do
    configure_yes_no "Add a work context?" no || return
    [[ "${CONFIGURE_ANSWER}" == yes ]] || return 0
    configure_add_context || return
  done
}

configure_ask() {
  local bundle
  CONFIGURE_PROFILE=""
  CONFIGURE_BUNDLES=()
  if [[ -n "${DOTFILES_CONFIGURE_INPUT:-}" ]]; then
    exec 8<"${DOTFILES_CONFIGURE_INPUT}" || return 2
  fi
  configure_line "┌  dotfiles setup"
  configure_line "│"
  configure_yes_no "Is this your personal workstation?" yes || return
  if [[ "${CONFIGURE_ANSWER}" == yes ]]; then
    CONFIGURE_PROFILE=full
  else
    configure_yes_no "Install web tools?" yes || return
    if [[ "${CONFIGURE_ANSWER}" == yes ]]; then CONFIGURE_PROFILE=work; else CONFIGURE_PROFILE=essentials; fi
    for bundle in go system-engineering machine-learning; do
      configure_yes_no "Add the ${bundle} bundle?" no || return
      if [[ "${CONFIGURE_ANSWER}" == yes ]]; then CONFIGURE_BUNDLES+=("${bundle}"); fi
    done
  fi
  configure_contexts
}

# Print the resolved selection; the caller resolves the profile first.
configure_summary() {
  local names
  names="$(configure_context_names "${CONFIGURE_STAGED}" | tr '\n' ' ')"
  names="${names% }"
  configure_line "│"
  configure_line "◇  Selection"
  configure_line "│  Profile ${DOTFILES_PROFILE}, bundles: ${DOTFILES_BUNDLES}"
  configure_line "│  Work contexts: ${names:-none}"
  configure_line "│"
}

configure_done() {
  [[ -z "${CONFIGURE_STAGED}" ]] || rm -f -- "${CONFIGURE_STAGED}"
  CONFIGURE_STAGED=""
  if [[ -n "${DOTFILES_CONFIGURE_INPUT:-}" ]]; then exec 8<&-; fi
  configure_line "└  $1"
}

# Install the staged contexts file, then finish.
configure_commit() {
  local file dir
  file="$(configure_contexts_file)"
  dir="$(dirname -- "${file}")"
  if [[ -s "${CONFIGURE_STAGED}" ]] && ! cmp -s "${CONFIGURE_STAGED}" "${file}"; then
    mkdir -p "${dir}" &&
      cp "${CONFIGURE_STAGED}" "${dir}/.contexts.toml.tmp" &&
      mv -f "${dir}/.contexts.toml.tmp" "${file}" || return 1
    if [[ "${file}" == "${CONFIGURE_PRIVATE_FILE}" ]]; then
      dir="$(printf '%q' "${dir}")"
      configure_line "│  Publish the new contexts from the private checkout:"
      configure_line "│    git -C ${dir} add contexts.toml"
      configure_line "│    git -C ${dir} commit -m 'feat(contexts): update work contexts'"
      configure_line "│    git -C ${dir} push origin HEAD:main"
    fi
  fi
  configure_done "Applying."
}
