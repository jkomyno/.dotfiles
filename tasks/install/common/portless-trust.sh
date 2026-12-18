#!/usr/bin/env bash
#MISE description="Trust the portless local CA so HTTPS .localhost dev server URLs work"

set -Eeuo pipefail

# shellcheck source=scripts/dotfiles/lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../../../scripts/dotfiles/lib.sh"

# A fresh setup shell may not have the mise shims on PATH yet.
run_portless() {
  if have portless; then
    portless "$@"
  else
    run_source_mise exec npm:portless -- portless "$@"
  fi
}

# portless trust returns at once when the CA is already trusted. Otherwise it
# asks for sudo or a macOS authorization, which needs a terminal or a sudo that
# runs without a password.
can_authorize() {
  (: <>/dev/tty) 2>/dev/null || sudo -n true 2>/dev/null
}

main() {
  if [[ -n "${DOTFILES_SKIP_PORTLESS_TRUST:-}" ]]; then
    info "Skipping portless trust (DOTFILES_SKIP_PORTLESS_TRUST is set)"
    return 0
  fi

  if ! have portless && ! run_source_mise which portless >/dev/null 2>&1; then
    info "Skipping portless trust: portless is not installed yet"
    return 0
  fi

  local reason="trust the local CA behind https://<name>.localhost dev URLs" answer
  if ! can_authorize; then
    info "Skipping portless trust: no terminal for sudo. Run 'portless trust' in a terminal."
    followup "portless trust" "${reason}"
    return 0
  fi

  # macOS asks for Touch ID or a password, and the attempt times out when
  # nobody answers. With a terminal, wait for the person instead of failing.
  until run_portless trust; do
    if ! (: <>/dev/tty) 2>/dev/null; then
      warn "portless trust failed. Run 'portless trust' in a terminal to trust the local CA."
      followup "portless trust" "${reason}"
      return 1
    fi
    printf '\a\n%s\n%s' "portless trust needs your approval in the macOS dialog (Touch ID or your password)." \
      "Press Enter to try again, or type skip to run it yourself after setup: " >/dev/tty
    IFS= read -r answer </dev/tty || answer=skip
    if [[ "${answer}" == skip ]]; then
      followup "portless trust" "${reason}"
      return 0
    fi
  done
}

main "$@"
