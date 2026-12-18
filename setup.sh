#!/usr/bin/env bash

set -Eeuo pipefail

if [[ -n "${DOTFILES_DEBUG:-}" ]]; then
  set -x
fi

readonly DOTFILES_REPO_URL="${DOTFILES_REPO_URL:-https://github.com/jkomyno/.dotfiles}"
readonly DOTFILES_BIN_DIR="${DOTFILES_BIN_DIR:-${HOME}/.local/bin}"
readonly MISE_INSTALL_PATH="${MISE_INSTALL_PATH:-${DOTFILES_BIN_DIR}/mise}"
readonly DOTFILES_ARCHIVE_URL="${DOTFILES_ARCHIVE_URL:-}"
# Personal workspace and the checkout inside it. Created if missing.
readonly DOTFILES_WORK_DIR="${HOME}/work/me"
readonly DOTFILES_CHECKOUT_DIR="${DOTFILES_WORK_DIR}/.dotfiles"
readonly DOTFILES_ARCHIVE_BACKUP="${DOTFILES_CHECKOUT_DIR}.bootstrap-archive"
readonly DOTFILES_ARCHIVE_MARKER=".dotfiles-bootstrap-archive"
readonly DEFAULT_DOTFILES_COMPUTER_NAME="Alberto's MacBook Pro"

DOTFILES_LOGO="$(
  cat <<'LOGO'
                          /$$                                      /$$
                         | $$                                     | $$
     /$$$$$$$  /$$$$$$  /$$$$$$   /$$   /$$  /$$$$$$      /$$$$$$$| $$$$$$$
    /$$_____/ /$$__  $$|_  $$_/  | $$  | $$ /$$__  $$    /$$_____/| $$__  $$
   |  $$$$$$ | $$$$$$$$  | $$    | $$  | $$| $$  \ $$   |  $$$$$$ | $$  \ $$
    \____  $$| $$_____/  | $$ /$$| $$  | $$| $$  | $$    \____  $$| $$  | $$
    /$$$$$$$/|  $$$$$$$  |  $$$$/|  $$$$$$/| $$$$$$$//$$ /$$$$$$$/| $$  | $$
   |_______/  \_______/   \___/   \______/ | $$____/|__/|_______/ |__/  |__/
                                           | $$
                                           | $$
                                           |__/

             *** This is setup script for my dotfiles setup ***
LOGO
  printf '                     %s\n' "${DOTFILES_REPO_URL}"
)"
readonly DOTFILES_LOGO

dotfiles_checkout_kind=""
dotfiles_archive_resumed=false

log() {
  printf '==> %s\n' "$*" >&2
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

require_command() {
  command -v "$1" >/dev/null 2>&1 || die "missing required command: $1"
}

has_working_git() {
  command -v git >/dev/null 2>&1 || return 1

  if [[ "$(uname -s)" == "Darwin" ]] && ! xcode-select -p >/dev/null 2>&1; then
    return 1
  fi

  git --version >/dev/null 2>&1
}

has_tty() {
  (: <>/dev/tty) 2>/dev/null
}

cleanup_sudo_macos() {
  if [[ -n "${SUDO_KEEPALIVE_PID:-}" ]]; then
    kill "${SUDO_KEEPALIVE_PID}" >/dev/null 2>&1 || true
    # Reap it here so bash does not print "Terminated: 15" under a real error.
    wait "${SUDO_KEEPALIVE_PID}" 2>/dev/null || true
  fi

  # Invalidate the cached sudo timestamp so elevated access does not outlive
  # the bootstrap.
  sudo -k >/dev/null 2>&1 || true
}

keepalive_sudo_macos() {
  if [[ "${CI:-}" == "true" ]]; then
    return
  fi

  if ! has_tty; then
    log "Skipping sudo keepalive because /dev/tty is unavailable"
    return
  fi

  log "Preparing sudo access"
  # Prime sudo's own timestamp with a single interactive prompt, then keep it
  # warm in the background. The password is never read into a shell variable,
  # written to a temp file, or stored in the keychain, so it cannot leak via
  # `set -x`, argv, or a readable credential at rest. Later privileged steps
  # rely on sudo's per-tty timestamp cache, which the loop below refreshes.
  if ! sudo -v; then
    die "could not obtain sudo access"
  fi

  trap cleanup_sudo_macos EXIT

  while true; do
    sudo -n -v >/dev/null 2>&1 || exit
    sleep 60
    kill -0 "$$" >/dev/null 2>&1 || exit
  done >/dev/null 2>&1 &
  SUDO_KEEPALIVE_PID="$!"
}

keepalive_sudo() {
  case "$(uname -s)" in
    Darwin)
      keepalive_sudo_macos
      ;;
    Linux)
      log "Skipping sudo keepalive on Linux for now"
      ;;
  esac
}

sanitize_local_hostname() {
  local name="$1"

  printf '%s' "${name}" |
    tr '[:upper:]' '[:lower:]' |
    tr -d "'" |
    sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//; s/-+/-/g'
}

sanitize_netbios_name() {
  local name="$1"

  printf '%s' "${name}" |
    tr '[:lower:]' '[:upper:]' |
    tr -cd '[:alnum:]-' |
    cut -c 1-15
}

current_scutil_name() {
  local key="$1"

  scutil --get "${key}" 2>/dev/null || true
}

set_scutil_name() {
  local key="$1"
  local value="$2"

  [[ -n "${value}" ]] || return 0

  if [[ "$(current_scutil_name "${key}")" == "${value}" ]]; then
    log "${key} already set to ${value}"
    return 0
  fi

  log "Setting ${key} to ${value}"
  sudo scutil --set "${key}" "${value}"
}

# The model this Mac is sold as, such as "MacBook Air", for a name built from --owner.
mac_model_name() {
  local model
  model="$(system_profiler SPHardwareDataType 2>/dev/null | sed -n 's/^ *Model Name: //p' | head -n 1)"
  printf '%s\n' "${model:-Mac}"
}

configure_macos_computer_name() {
  [[ "$(uname -s)" == "Darwin" ]] || return 0

  # Machine identity is setup-time state. Keep it out of repeatable defaults
  # so a later apply cannot unexpectedly rename a Mac.
  if [[ "${CI:-}" == "true" ]]; then
    log "Skipping computer name setup in CI"
    return 0
  fi

  if ! sudo -n -v 2>/dev/null && ! has_tty; then
    log "Skipping computer name setup because sudo is unavailable without a TTY"
    return 0
  fi

  if [[ -n "${DOTFILES_SKIP_COMPUTER_NAME:-}" ]]; then
    log "Skipping computer name setup (DOTFILES_SKIP_COMPUTER_NAME is set)"
    return 0
  fi

  local computer_name
  local local_hostname
  local netbios_name

  if [[ -n "${DOTFILES_COMPUTER_NAME:-}" ]]; then
    computer_name="${DOTFILES_COMPUTER_NAME}"
  elif [[ -n "${DOTFILES_OWNER_NAME:-}" ]]; then
    computer_name="${DOTFILES_OWNER_NAME}'s $(mac_model_name)"
  else
    computer_name="${DEFAULT_DOTFILES_COMPUTER_NAME}"
  fi
  local_hostname="${DOTFILES_LOCAL_HOSTNAME:-$(sanitize_local_hostname "${computer_name}")}"
  netbios_name="${DOTFILES_NETBIOS_NAME:-$(sanitize_netbios_name "${local_hostname}")}"

  [[ -n "${computer_name}" ]] || die "DOTFILES_COMPUTER_NAME cannot be empty"
  [[ -n "${local_hostname}" ]] || die "DOTFILES_LOCAL_HOSTNAME cannot be empty"
  [[ -n "${netbios_name}" ]] || die "DOTFILES_NETBIOS_NAME cannot be empty"

  set_scutil_name ComputerName "${computer_name}"
  set_scutil_name LocalHostName "${local_hostname}"

  if [[ -n "${DOTFILES_HOST_NAME:-}" ]]; then
    set_scutil_name HostName "${DOTFILES_HOST_NAME}"
  fi

  local current_netbios_name
  current_netbios_name="$(defaults read /Library/Preferences/SystemConfiguration/com.apple.smb.server NetBIOSName 2>/dev/null || true)"
  if [[ "${current_netbios_name}" == "${netbios_name}" ]]; then
    log "NetBIOSName already set to ${netbios_name}"
    return 0
  fi

  log "Setting NetBIOSName to ${netbios_name}"
  sudo defaults write /Library/Preferences/SystemConfiguration/com.apple.smb.server NetBIOSName -string "${netbios_name}"
}

checkout_is_git() {
  [[ -d "${DOTFILES_CHECKOUT_DIR}/.git" || -f "${DOTFILES_CHECKOUT_DIR}/.git" ]]
}

checkout_is_source_tree() {
  local path="$1"
  [[ -f "${path}/setup.sh" && -f "${path}/mise.toml" && -d "${path}/scripts/dotfiles" ]]
}

checkout_is_bootstrap_archive() {
  local path="$1" marker="$1/${DOTFILES_ARCHIVE_MARKER}"
  [[ ! -L "${path}" && ! -e "${path}/.git" && -f "${marker}" && ! -L "${marker}" ]] &&
    checkout_is_source_tree "${path}" &&
    [[ "$(cat "${marker}")" == "${DOTFILES_REPO_URL}" ]]
}

restore_interrupted_archive_checkout() {
  if [[ ! -e "${DOTFILES_CHECKOUT_DIR}" && ! -L "${DOTFILES_CHECKOUT_DIR}" ]] &&
    checkout_is_bootstrap_archive "${DOTFILES_ARCHIVE_BACKUP}"; then
    log "Restoring bootstrap archive from interrupted Git promotion"
    mv "${DOTFILES_ARCHIVE_BACKUP}" "${DOTFILES_CHECKOUT_DIR}"
  fi
}

is_empty_dir() {
  local path="$1"
  [[ -d "${path}" ]] || return 1
  [[ -z "$(find "${path}" -mindepth 1 -maxdepth 1 -print -quit)" ]]
}

prepare_dotfiles_parent() {
  local checkout_parent
  checkout_parent="$(dirname -- "${DOTFILES_CHECKOUT_DIR}")"

  mkdir -p "${DOTFILES_WORK_DIR}"
  mkdir -p "${checkout_parent}"

  if [[ ( -e "${DOTFILES_CHECKOUT_DIR}" || -L "${DOTFILES_CHECKOUT_DIR}" ) && ! -d "${DOTFILES_CHECKOUT_DIR}" ]]; then
    die "DOTFILES_CHECKOUT_DIR exists but is not a directory: ${DOTFILES_CHECKOUT_DIR}"
  fi
}

dotfiles_archive_url() {
  if [[ -n "${DOTFILES_ARCHIVE_URL}" ]]; then
    printf '%s\n' "${DOTFILES_ARCHIVE_URL}"
    return
  fi

  local repo_url="${DOTFILES_REPO_URL%.git}"
  local repo_path=""

  case "${repo_url}" in
    https://github.com/*)
      repo_path="${repo_url#https://github.com/}"
      ;;
    git@github.com:*)
      repo_path="${repo_url#git@github.com:}"
      ;;
    *)
      return 1
      ;;
  esac

  [[ "${repo_path}" == */* ]] || return 1

  printf 'https://codeload.github.com/%s/tar.gz/refs/heads/main\n' "${repo_path}"
}

clone_dotfiles_checkout() {
  local destination="${1:-${DOTFILES_CHECKOUT_DIR}}"
  if [[ -e "${destination}" ]]; then
    if is_empty_dir "${destination}"; then
      rmdir "${destination}"
    else
      return 1
    fi
  fi

  log "Cloning dotfiles from ${DOTFILES_REPO_URL} into ${destination}"

  git clone --single-branch "${DOTFILES_REPO_URL}" "${destination}"
}

download_dotfiles_archive() {
  local destination="${1:-${DOTFILES_CHECKOUT_DIR}}"
  local archive_url
  archive_url="$(dotfiles_archive_url)" || {
    die "git is unavailable and DOTFILES_REPO_URL cannot be converted to an archive URL; set DOTFILES_ARCHIVE_URL"
  }

  if [[ -e "${destination}" ]]; then
    if is_empty_dir "${destination}"; then
      rmdir "${destination}"
    else
      die "cannot download archive into non-empty checkout: ${destination}"
    fi
  fi

  local tmp_dir archive_file extract_dir
  tmp_dir="$(mktemp -d)"
  archive_file="${tmp_dir}/dotfiles.tar.gz"
  extract_dir="${tmp_dir}/extract"
  mkdir -p "${extract_dir}"

  log "Downloading dotfiles archive from ${archive_url}"
  curl -fsSL "${archive_url}" -o "${archive_file}"
  tar -xzf "${archive_file}" -C "${extract_dir}" --strip-components 1
  mv "${extract_dir}" "${destination}"
  rm -rf "${tmp_dir}"
}

# Fast-forward an existing git checkout to its upstream so re-running setup.sh
# runs the latest code rather than whatever was cloned earlier — otherwise a
# machine set up weeks ago silently skips steps added since. Best-effort: a
# fast-forward keeps local edits, and a diverged branch or edits that overlap
# upstream leave the checkout untouched with a note. Tools write through the
# applied symlinks, so a used checkout is rarely clean. Skip with
# DOTFILES_SKIP_SELF_UPDATE=1.
update_dotfiles_checkout() {
  if [[ -n "${DOTFILES_SKIP_SELF_UPDATE:-}" ]]; then
    log "Skipping checkout self-update (DOTFILES_SKIP_SELF_UPDATE is set)"
    return 0
  fi
  has_working_git || return 0

  if ! git -C "${DOTFILES_CHECKOUT_DIR}" fetch --quiet origin 2>/dev/null; then
    log "Could not fetch updates (offline?); continuing with the existing checkout"
    return 0
  fi

  if git -C "${DOTFILES_CHECKOUT_DIR}" merge --ff-only --quiet '@{u}' 2>/dev/null; then
    log "Updated checkout to latest $(git -C "${DOTFILES_CHECKOUT_DIR}" rev-parse --short HEAD 2>/dev/null)"
  else
    log "Could not fast-forward the checkout (diverged, or local changes overlap upstream); using it as-is"
  fi
}

prepare_dotfiles_checkout() {
  restore_interrupted_archive_checkout

  if checkout_is_git; then
    dotfiles_checkout_kind="git"
    log "Using existing git checkout at ${DOTFILES_CHECKOUT_DIR}"
    update_dotfiles_checkout
    return
  fi

  if checkout_is_bootstrap_archive "${DOTFILES_CHECKOUT_DIR}"; then
    dotfiles_checkout_kind="archive"
    dotfiles_archive_resumed=true
    log "Resuming bootstrap from archive at ${DOTFILES_CHECKOUT_DIR}"
    return
  fi

  if checkout_is_source_tree "${DOTFILES_CHECKOUT_DIR}"; then
    dotfiles_checkout_kind="source"
    log "Using existing source tree at ${DOTFILES_CHECKOUT_DIR}"
    return
  fi

  if [[ -e "${DOTFILES_CHECKOUT_DIR}" ]] && ! is_empty_dir "${DOTFILES_CHECKOUT_DIR}"; then
    die "checkout path is not empty and is not a dotfiles source tree: ${DOTFILES_CHECKOUT_DIR}"
  fi
  # Streamed bootstrap obtains the selector from the same revision as setup.
  # Validate in scratch space before creating the host checkout or installing.
  local staging
  staging="$(mktemp -d)"
  if has_working_git; then
    dotfiles_checkout_kind=git
    clone_dotfiles_checkout "${staging}/checkout"
  else
    dotfiles_checkout_kind=archive
    download_dotfiles_archive "${staging}/checkout"
  fi
  if ! (source "${staging}/checkout/target/home/.config/mise/dotfiles-profile.sh" &&
        profile_resolve "$@"); then
    rm -rf "${staging}"
    die "invalid machine selection"
  fi
  if [[ "${dotfiles_checkout_kind}" == archive ]]; then
    local marker="${staging}/checkout/${DOTFILES_ARCHIVE_MARKER}"
    [[ ! -e "${marker}" && ! -L "${marker}" ]] || die "downloaded archive contains a reserved file: ${DOTFILES_ARCHIVE_MARKER}"
    printf '%s\n' "${DOTFILES_REPO_URL}" >"${marker}"
  fi
  prepare_dotfiles_parent
  if is_empty_dir "${DOTFILES_CHECKOUT_DIR}"; then rmdir "${DOTFILES_CHECKOUT_DIR}"; fi
  mv "${staging}/checkout" "${DOTFILES_CHECKOUT_DIR}"
  rmdir "${staging}"
}

ensure_mise() {
  local install_script="${DOTFILES_CHECKOUT_DIR}/install/common/mise.sh"
  [[ -f "${install_script}" ]] || die "missing mise installer: ${install_script}"

  bash "${install_script}" --binary-only

  local mise_cmd=""
  if [[ -x "${MISE_INSTALL_PATH}" ]]; then
    mise_cmd="${MISE_INSTALL_PATH}"
  elif command -v mise >/dev/null 2>&1; then
    mise_cmd="$(command -v mise)"
  else
    die "mise install did not create ${MISE_INSTALL_PATH}"
  fi

  "${mise_cmd}" bootstrap dotfiles status --help >/dev/null 2>&1 ||
    die "mise at ${mise_cmd} does not expose bootstrap dotfiles"

  printf '%s\n' "${mise_cmd}"
}

run_mise_staged_setup() {
  local setup_runner="${DOTFILES_CHECKOUT_DIR}/scripts/dotfiles/mise-setup-staged.sh"
  [[ -f "${setup_runner}" ]] || die "missing staged setup runner: ${setup_runner}"

  bash "${setup_runner}" "$@"
}

promote_archive_checkout_to_git() {
  [[ "${dotfiles_checkout_kind}" == "archive" ]] || return 0

  has_working_git || die "git is still unavailable after Command Line Tools setup"

  log "Replacing bootstrap archive with a git checkout"
  (
    local staging recovered
    staging="$(mktemp -d "${DOTFILES_CHECKOUT_DIR}.clone.XXXXXXXX")"
    trap 'rm -rf -- "${staging}"' EXIT

    # Keep the installed archive usable until the Git clone is complete.
    clone_dotfiles_checkout "${staging}/checkout" || die "failed to clone a replacement for the bootstrap archive"
    [[ ! -e "${DOTFILES_ARCHIVE_BACKUP}" && ! -L "${DOTFILES_ARCHIVE_BACKUP}" ]] ||
      die "bootstrap archive backup path is already occupied: ${DOTFILES_ARCHIVE_BACKUP}"
    checkout_is_bootstrap_archive "${DOTFILES_CHECKOUT_DIR}" || die "bootstrap archive changed during Git promotion"

    # Both moves stay on the same filesystem. A rerun can restore the marked
    # archive if setup stops after the first move.
    mv "${DOTFILES_CHECKOUT_DIR}" "${DOTFILES_ARCHIVE_BACKUP}"
    if ! mv "${staging}/checkout" "${DOTFILES_CHECKOUT_DIR}"; then
      restore_interrupted_archive_checkout
      die "failed to install the replacement Git checkout"
    fi
    if [[ "${dotfiles_archive_resumed}" == true ]]; then
      recovered="$(mktemp -d "${DOTFILES_CHECKOUT_DIR}.recovered.XXXXXXXX")"
      mv "${DOTFILES_ARCHIVE_BACKUP}" "${recovered}/archive"
      log "Kept the previous bootstrap archive at ${recovered}/archive"
    else
      rm -rf -- "${DOTFILES_ARCHIVE_BACKUP}"
    fi
  )
  dotfiles_checkout_kind="git"
}

run_mise_setup() {
  local mise_cmd
  mise_cmd="$(ensure_mise)"
  PATH="$(dirname -- "${mise_cmd}"):${PATH}"
  export PATH

  # A clean full bootstrap can replace stubs created by earlier installers.
  # Re-running setup or selecting a work machine requires explicit force.
  local -a setup_args=()
  if [[ "${DOTFILES_SETUP_FORCE_DOTFILES:-0}" == 1 ]]; then
    setup_args+=(--force-dotfiles)
  elif [[ -z "${DOTFILES_SETUP_FORCE_DOTFILES+x}" && "${DOTFILES_PROFILE}" == full && "${new_checkout}" == true ]]; then
    local initial_status
    initial_status="$(bash "${DOTFILES_CHECKOUT_DIR}/scripts/dotfiles/dotfiles.sh" status --json)"
    if ! grep -Eq '"state": "(applied|differs|tracked)"' <<<"${initial_status}"; then
      setup_args+=(--force-dotfiles)
    fi
  fi

  # Expand a possibly-empty array in a way that is safe under `set -u` on the
  # stock macOS /bin/bash 3.2, where a bare "${arr[@]}" on an empty array aborts
  # with "unbound variable". This is the shell a blank Mac runs setup.sh under.
  if [[ "${dotfiles_checkout_kind}" == "archive" ]]; then
    if [[ "$(uname -s)" == "Linux" ]]; then
      run_mise_staged_setup ${setup_args[@]+"${setup_args[@]}"} --until install:linux:packages
      promote_archive_checkout_to_git
      run_mise_staged_setup ${setup_args[@]+"${setup_args[@]}"} --from install:common:ssh
      return
    fi

    run_mise_staged_setup ${setup_args[@]+"${setup_args[@]}"} --until install:macos:command-line-tools
    promote_archive_checkout_to_git
    run_mise_staged_setup ${setup_args[@]+"${setup_args[@]}"} --from install:macos:nanobrew
    return
  fi

  run_mise_staged_setup ${setup_args[@]+"${setup_args[@]}"}
}

persist_repo_mise_trust() {
  # Setup runs mise with an ephemeral MISE_TRUSTED_CONFIG_PATHS, which does not
  # persist. Mark this repo's config trusted so post-setup maintenance commands
  # (`just diff`, `mise bootstrap dotfiles apply/status`) work without a
  # manual `mise trust`. Runs after the checkout is final (archive->git
  # promotion included).
  command -v mise >/dev/null 2>&1 || return 0
  mise trust "${DOTFILES_CHECKOUT_DIR}/mise.toml" >/dev/null 2>&1 || true
}

# Work contexts from --context, --context-email and --context-bundle, by position.
CONTEXT_NAMES=()
CONTEXT_ROOTS=()
CONTEXT_EMAILS=()
CONTEXT_BUNDLES=()

context_position() {
  local i
  for i in ${CONTEXT_NAMES[@]+"${!CONTEXT_NAMES[@]}"}; do
    if [[ "${CONTEXT_NAMES[i]}" == "$1" ]]; then
      printf '%s\n' "${i}"
      return 0
    fi
  done
  return 1
}

# NAME=VALUE pairs: check their shape now, before anything is installed.
# contexts.py validates the whole file again when it applies it.
collect_contexts() {
  local catalog pair name value at pattern='^[a-z0-9][a-z0-9-]*$'
  catalog="$(sed -n 's/^ *local catalog="\(.*\)"$/\1/p' "${DOTFILES_CHECKOUT_DIR}/target/home/.config/mise/dotfiles-profile.sh")"
  for pair in ${context_args[@]+"${context_args[@]}"}; do
    name="${pair%%=*}"
    value="${pair#*=}"
    if [[ "${pair}" != *=* || ! "${name}" =~ ${pattern} || "${name}" == personal ]]; then
      die "--context needs NAME=FOLDER, with a name of lowercase letters, digits and dashes other than personal: ${pair}"
    fi
    if context_position "${name}" >/dev/null; then die "--context ${name} is given twice"; fi
    case "${value}" in
      *'"'* | *'\'* | *'*'* | *'?'* | *'['* | *']'* | *[[:cntrl:]]*) value="" ;;
      \~/?* | /?*) ;;
      *) value="" ;;
    esac
    [[ -n "${value}" ]] || die "--context ${name} needs a folder under ~/ or an absolute path, without quotes or wildcards"
    CONTEXT_NAMES+=("${name}")
    CONTEXT_ROOTS+=("${value}")
    CONTEXT_EMAILS+=("")
    CONTEXT_BUNDLES+=("")
  done
  for pair in ${context_email_args[@]+"${context_email_args[@]}"}; do
    name="${pair%%=*}"
    value="${pair#*=}"
    at="$(context_position "${name}")" || die "--context-email ${name} has no matching --context ${name}=FOLDER"
    case "${value}" in
      *'"'* | *'\'* | *[[:space:]]* | *[[:cntrl:]]*) die "--context-email ${name} needs a plain email address" ;;
      ?*@?*) ;;
      *) die "--context-email ${name} needs a plain email address" ;;
    esac
    CONTEXT_EMAILS[at]="${value}"
  done
  for pair in ${context_bundle_args[@]+"${context_bundle_args[@]}"}; do
    name="${pair%%=*}"
    value="${pair#*=}"
    at="$(context_position "${name}")" || die "--context-bundle ${name} has no matching --context ${name}=FOLDER"
    case " ${catalog} " in
      *" ${value} "*) [[ -n "${value}" && "${value}" != *" "* ]] || die "--context-bundle ${name} needs a bundle" ;;
      *) die "--context-bundle ${name}: unknown bundle '${value}' (use one of: ${catalog})" ;;
    esac
    case " ${CONTEXT_BUNDLES[at]} " in
      *" ${value} "*) ;;
      *) CONTEXT_BUNDLES[at]="${CONTEXT_BUNDLES[at]:+${CONTEXT_BUNDLES[at]} }${value}" ;;
    esac
  done
}

# Save the --context tables to the machine-local contexts file, replacing any
# table with the same name. contexts.py reads that file on top of the private
# one, so these contexts apply on every machine.
save_contexts() {
  [[ ${#CONTEXT_NAMES[@]} -gt 0 ]] || return 0
  local file dir staged i bundle bundles separator
  file="${DOTFILES_CONTEXTS_FILE:-${HOME}/.config/dotfiles/contexts.toml}"
  file="${file/#\~/${HOME}}"
  dir="$(dirname -- "${file}")"
  mkdir -p "${dir}"
  staged="$(mktemp "${dir}/.contexts.toml.XXXXXX")"
  if [[ -f "${file}" ]]; then
    # Drop the tables being replaced, and blank lines a dropped table leaves behind.
    awk -v names=" ${CONTEXT_NAMES[*]} " '
      { line = $0; gsub(/[[:space:]]/, "", line) }
      line ~ /^\[/ {
        skip = 0
        if (line ~ /^\[contexts\.[a-z0-9-]+\]$/) skip = index(names, " " substr(line, 11, length(line) - 11) " ") > 0
      }
      skip { next }
      /^[[:space:]]*$/ { blank = 1; next }
      { if (blank && printed) print ""; blank = 0; printed = 1; print }
    ' "${file}" >"${staged}"
  fi
  separator=""
  if [[ -s "${staged}" ]]; then separator=$'\n'; fi
  for i in "${!CONTEXT_NAMES[@]}"; do
    {
      printf '%s' "${separator}"
      printf '[contexts.%s]\nroot = "%s"\n' "${CONTEXT_NAMES[i]}" "${CONTEXT_ROOTS[i]}"
      if [[ -n "${CONTEXT_EMAILS[i]}" ]]; then printf 'git_email = "%s"\n' "${CONTEXT_EMAILS[i]}"; fi
      if [[ -n "${CONTEXT_BUNDLES[i]}" ]]; then
        bundles=""
        for bundle in ${CONTEXT_BUNDLES[i]}; do bundles="${bundles:+${bundles}, }\"${bundle}\""; done
        printf 'bundles = [%s]\n' "${bundles}"
      fi
    } >>"${staged}"
    separator=$'\n'
  done
  mv -f "${staged}" "${file}"
  log "Saved work contexts ${CONTEXT_NAMES[*]} to ${file}"
}

main() {
  printf '%s\n' "${DOTFILES_LOGO}"
  require_command curl

  local requested="" selector new_checkout=true
  local -a additions=() context_args=() context_email_args=() context_bundle_args=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --profile) [[ -z "${requested}" && -n "${2:-}" ]] || die "--profile needs one name"; requested="$2"; shift ;;
      --with) [[ -n "${2:-}" ]] || die "--with needs a bundle"; additions+=("$2"); shift ;;
      --force-dotfiles) DOTFILES_SETUP_FORCE_DOTFILES=1 ;;
      --owner) [[ -n "${2:-}" ]] || die "--owner needs a name"; export DOTFILES_OWNER_NAME="$2"; shift ;;
      --context) [[ -n "${2:-}" ]] || die "--context needs NAME=FOLDER"; context_args+=("$2"); shift ;;
      --context-email) [[ -n "${2:-}" ]] || die "--context-email needs NAME=EMAIL"; context_email_args+=("$2"); shift ;;
      --context-bundle) [[ -n "${2:-}" ]] || die "--context-bundle needs NAME=BUNDLE"; context_bundle_args+=("$2"); shift ;;
      -h|--help)
        printf '%s\n' 'setup.sh [--profile essentials|work|full] [--with BUNDLE]... [--owner NAME] [--force-dotfiles]' \
          '         [--context NAME=FOLDER [--context-email NAME=EMAIL] [--context-bundle NAME=BUNDLE]...]...'
        return
        ;;
      *) die "unknown argument: $1" ;;
    esac
    shift
  done
  [[ -n "${requested}" || ${#additions[@]} == 0 ]] || die "--with requires --profile"
  selector="${DOTFILES_CHECKOUT_DIR}/target/home/.config/mise/dotfiles-profile.sh"
  if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then
    selector="$(dirname -- "${BASH_SOURCE[0]}")/target/home/.config/mise/dotfiles-profile.sh"
  fi
  local existing
  for existing in "${DOTFILES_CHECKOUT_DIR}" "${HOME}/.config/mise" "${HOME}/.ssh/config" \
    "${HOME}/.agents" "${HOME}/.claude" "${HOME}/.codex" "${HOME}/.pi" "${HOME}/.config/git/config"; do
    if [[ -e "${existing}" || -L "${existing}" ]]; then new_checkout=false; break; fi
  done
  if [[ ! -f "${selector}" ]]; then selector="${DOTFILES_CHECKOUT_DIR}/target/home/.config/mise/dotfiles-profile.sh"; fi
  if [[ -f "${selector}" ]]; then
    # shellcheck source=target/home/.config/mise/dotfiles-profile.sh
    source "${selector}"
    profile_resolve "${requested}" ${additions[@]+"${additions[@]}"}
  fi
  prepare_dotfiles_checkout "${requested}" ${additions[@]+"${additions[@]}"}
  collect_contexts
  # A first run in a terminal asks for the profile, bundles and work contexts.
  local questions="${DOTFILES_CHECKOUT_DIR}/scripts/dotfiles/configure.sh" asked=false
  if [[ -z "${requested}" && ! -e "${HOME}/.config/dotfiles/profile" && -f "${questions}" ]]; then
    # shellcheck source=scripts/dotfiles/configure.sh
    source "${questions}"
    if configure_available; then
      configure_ask || die "setup questions did not finish"
      asked=true
      requested="${CONFIGURE_PROFILE}"
      additions=(${CONFIGURE_BUNDLES[@]+"${CONFIGURE_BUNDLES[@]}"})
    fi
  fi
  source "${DOTFILES_CHECKOUT_DIR}/target/home/.config/mise/dotfiles-profile.sh"
  profile_resolve "${requested}" ${additions[@]+"${additions[@]}"}
  profile_report
  if [[ "${asked}" == true ]]; then
    configure_summary
    if [[ ${#CONTEXT_NAMES[@]} -gt 0 ]]; then configure_line "│  Work contexts from the command line: ${CONTEXT_NAMES[*]}"; fi
    configure_yes_no "Apply?" yes || die "setup questions did not finish"
    if [[ "${CONFIGURE_ANSWER}" != yes ]]; then
      configure_done "No changes made beyond the checkout at ${DOTFILES_CHECKOUT_DIR}."
      return 0
    fi
    configure_commit || die "could not save the work contexts"
  fi
  save_contexts
  keepalive_sudo
  if [[ "${DOTFILES_PROFILE}" == full ]]; then configure_macos_computer_name; fi

  if [[ -n "${requested}" ]]; then export DOTFILES_ACTIVATE_PROFILE=1; fi
  DOTFILES_FOLLOWUPS="$(mktemp "${TMPDIR:-/tmp}/dotfiles-followups.XXXXXX")"
  export DOTFILES_FOLLOWUPS
  run_mise_setup
  persist_repo_mise_trust

  # The same list as followups_report in scripts/dotfiles/lib.sh.
  if [[ -s "${DOTFILES_FOLLOWUPS}" ]]; then
    log "Setup finished, but these steps need you. Open a new terminal, so it loads the new shell setup, and run:"
    awk -F '\t' '!seen[$0]++ { printf "    %s\n      # %s\n", $1, $2 }' "${DOTFILES_FOLLOWUPS}" >&2
  fi
  rm -f -- "${DOTFILES_FOLLOWUPS}"
  log "Done"
}

main "$@"
