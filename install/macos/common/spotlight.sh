#!/usr/bin/env bash
# spotlight.sh: keep dependency and build trees out of the Spotlight index.
#
# Spotlight skips folders whose name starts with a dot, so ~/.cargo, ~/.rustup,
# ~/.npm, ~/.local/share/mise, ~/.cache and ~/.worktrees need nothing. Visible
# trees that agents churn (node_modules, target, venv and __pycache__ under
# ~/work, plus the pnpm store) can only be excluded by path, through the
# Spotlight privacy list. The list lives in the data volume's
# VolumeConfiguration.plist, which only root can write, so this edits it with
# PlistBuddy and restarts mds so it rereads the list. The terminal that runs it
# may need Full Disk Access. It is idempotent.
#
# Modes:
#   (default)  Add the missing exclusions and restart mds.
#   --check    Report each path's exclusion and indexed item count. Exit 1 unless
#              every path is confirmed excluded and empty. Reads the privacy
#              list only when sudo needs no password.
#   --remove   Remove the exclusions this script manages.

set -Eeuo pipefail

log() { printf '==> %s\n' "$*" >&2; }
warn() { printf 'warn: %s\n' "$*" >&2; }
die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

MODE="apply"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --check | --plan) MODE="check" ;;
    --remove) MODE="remove" ;;
    -h | --help)
      grep -E '^# ' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) die "unknown argument: $1" ;;
  esac
  shift
done

[[ "$(uname -s)" == "Darwin" ]] || die "Spotlight exclusions are macOS-only"

readonly PLIST="${DOTFILES_SPOTLIGHT_PLIST:-/System/Volumes/Data/.Spotlight-V100/VolumeConfiguration.plist}"
readonly PLISTBUDDY=/usr/libexec/PlistBuddy

# DOTFILES_SPOTLIGHT_PATHS (colon-separated) replaces the default paths.
if [[ -n "${DOTFILES_SPOTLIGHT_PATHS:-}" ]]; then
  IFS=: read -r -a PATHS <<<"${DOTFILES_SPOTLIGHT_PATHS}"
else
  PATHS=("${HOME}/work" "${HOME}/Library/pnpm")
fi

# A test plist under DOTFILES_SPOTLIGHT_PLIST is the caller's, so skip sudo.
as_root() {
  if [[ -n "${DOTFILES_SPOTLIGHT_PLIST:-}" ]]; then "$@"; else sudo "$@"; fi
}

require_root() {
  [[ -n "${DOTFILES_SPOTLIGHT_PLIST:-}" ]] && return 0
  sudo -n -v 2>/dev/null && return 0
  [[ -r /dev/tty && -w /dev/tty ]] || die "this needs sudo but no password prompt is available (run it from an interactive shell)"
  sudo -v
}

# Prints how far the privacy list can be read: readable, unreadable or locked.
config_access() {
  if [[ -z "${DOTFILES_SPOTLIGHT_PLIST:-}" ]] && ! sudo -n -v 2>/dev/null; then
    echo locked
  elif as_root test -r "${PLIST}" 2>/dev/null; then
    echo readable
  else
    echo unreadable
  fi
}

exclusions() {
  as_root "${PLISTBUDDY}" -c 'Print :Exclusions' "${PLIST}" 2>/dev/null | sed -n 's/^    //p'
}

is_excluded() {
  grep -Fxq -- "$1" < <(exclusions)
}

indexed_count() {
  mdfind -onlyin "$1" -count "kMDItemDisplayName == '*'" 2>/dev/null || echo "?"
}

restart_mds() {
  [[ -n "${DOTFILES_SPOTLIGHT_PLIST:-}" ]] && return 0
  if sudo launchctl kickstart -k system/com.apple.metadata.mds 2>/dev/null || sudo killall mds 2>/dev/null; then
    log "Restarted mds; Spotlight drops the excluded items within a few minutes."
  else
    warn "could not restart mds; reboot so Spotlight rereads the privacy list"
  fi
}

check() {
  local path state count stale=0 access
  access="$(config_access)"
  for path in "${PATHS[@]}"; do
    if [[ ! -e "${path}" ]]; then
      log "${path}: missing (just spotlight creates and excludes it)"
      stale=1
      continue
    fi
    case "${access}" in
      readable) if is_excluded "${path}"; then state="excluded"; else state="NOT excluded"; fi ;;
      unreadable) state="exclusion unknown (give this terminal Full Disk Access)" ;;
      locked) state="exclusion unknown (sudo needs a password)" ;;
    esac
    [[ "${state}" == "excluded" ]] || stale=1
    count="$(indexed_count "${path}")"
    [[ "${count}" == "0" ]] || stale=1
    log "${path}: ${state}, ${count} indexed items"
  done
  return "${stale}"
}

case "${MODE}" in
  check)
    check
    exit
    ;;
  remove)
    require_root
    changed=0
    for path in "${PATHS[@]}"; do
      while is_excluded "${path}"; do
        index="$(exclusions | grep -Fxn -- "${path}" | head -n1 | cut -d: -f1)"
        as_root "${PLISTBUDDY}" -c "Delete :Exclusions:$((index - 1))" "${PLIST}"
        log "Removed ${path}"
        changed=1
      done
    done
    if ((changed)); then restart_mds; else log "No managed exclusions to remove."; fi
    exit 0
    ;;
esac

require_root
as_root test -r "${PLIST}" 2>/dev/null || die "${PLIST} not found or unreadable; grant this terminal Full Disk Access (open 'x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles') and rerun"
as_root "${PLISTBUDDY}" -c 'Print :Exclusions' "${PLIST}" >/dev/null 2>&1 ||
  as_root "${PLISTBUDDY}" -c 'Add :Exclusions array' "${PLIST}"
changed=0
# Create a missing path, such as the pnpm store before the first install, so
# the exclusion is in place before anything lands there.
for path in "${PATHS[@]}"; do
  mkdir -p "${path}"
  if is_excluded "${path}"; then
    log "${path}: already excluded"
  else
    as_root "${PLISTBUDDY}" -c "Add :Exclusions: string ${path}" "${PLIST}"
    log "${path}: excluded"
    changed=1
  fi
done
if ((changed)); then restart_mds; fi
log "Verify with: just spotlight --check"
