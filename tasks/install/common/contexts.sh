#!/usr/bin/env bash
#MISE description="Apply machine-local work contexts: mise env, Git identity and agent homes"

set -Eeuo pipefail

if [[ -z "${MISE_PROJECT_ROOT:-}" ]]; then
  printf 'error: MISE_PROJECT_ROOT is not set; run this via mise\n' >&2
  exit 1
fi

exec python3 -Bs "${MISE_PROJECT_ROOT}/scripts/dotfiles/contexts.py" "$@"
