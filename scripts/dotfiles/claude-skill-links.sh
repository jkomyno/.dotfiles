#!/usr/bin/env bash
# Reconcile the composed agent skill views (~/.agents/skills, ~/.claude/skills)
# and profile-owned settings.
set -Eeuo pipefail
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
source "${script_dir}/lib.sh"
profile_resolve

# Applying needs the corpus. Check out the pinned submodule the first time only,
# so a checkout someone is working in is never moved.
read_only=false
for arg in "$@"; do
  case "${arg}" in --plan | --check | --list | --list-configs | --plugins | --pi-packages) read_only=true ;; esac
done
if [[ "${read_only}" == false && -z "${DOTFILES_SKILLS_SOURCE:-}" &&
  ! -f "${DOTFILES_ROOT}/vendor/skills/scripts/skills_cli.py" ]]; then
  git -C "${DOTFILES_ROOT}" submodule update --init vendor/skills
fi
exec python3 -Bs "${script_dir}/agent-profile.py" "$@"
