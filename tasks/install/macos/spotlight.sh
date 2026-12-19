#!/usr/bin/env bash
#MISE description="List just spotlight among the leftover commands until ~/work and the pnpm store are out of Spotlight"

set -Eeuo pipefail

# shellcheck source=scripts/dotfiles/lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../../../scripts/dotfiles/lib.sh"

# Editing the Spotlight privacy list needs Full Disk Access, which setup cannot
# grant, so setup only checks and leaves the edit to the person.
if [[ -n "${DOTFILES_SKIP_SPOTLIGHT:-}" ]]; then
  info "Skipping the Spotlight check (DOTFILES_SKIP_SPOTLIGHT is set)"
  exit 0
fi

if ! bash "${DOTFILES_ROOT}/install/macos/common/spotlight.sh" --check; then
  followup "just spotlight" "keep ~/work and the pnpm store out of Spotlight; run it in a terminal with Full Disk Access"
fi
