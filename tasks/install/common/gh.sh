#!/usr/bin/env bash
#MISE depends=["install:common:git", "install:common:git-signing"]
#MISE description="Sign in to GitHub, then set the Git identity, SSH keys, and gh extensions"

set -Eeuo pipefail

if [[ -z "${MISE_PROJECT_ROOT:-}" ]]; then
  printf 'error: MISE_PROJECT_ROOT is not set; run this via mise\n' >&2
  exit 1
fi

exec bash "${MISE_PROJECT_ROOT}/install/common/gh.sh" "$@"
