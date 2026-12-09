#!/usr/bin/env bash
#MISE description="Install the Grok Build desktop app through mise"

set -Eeuo pipefail

# shellcheck source=scripts/dotfiles/lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../../../scripts/dotfiles/lib.sh"

mise_cmd="$(mise_bin)"
exec "${mise_cmd}" -C "${DOTFILES_ROOT}" -E macos bootstrap packages apply --yes "$@" brew-cask:grok-build-app
