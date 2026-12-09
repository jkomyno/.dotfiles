#!/usr/bin/env bash
# Reconcile the composed agent skill views (~/.agents/skills, ~/.claude/skills)
# and profile-owned settings.
set -Eeuo pipefail
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
source "${script_dir}/lib.sh"

# Applying needs the corpus. Check out the pinned submodule the first time only,
# so a checkout someone is working in is never moved.
init_public_corpus() {
  local corpus="${DOTFILES_ROOT}/vendor/skills" git_dir expected_git_dir
  if [[ -n "${DOTFILES_SKILLS_SOURCE:-}" || -f "${corpus}/scripts/skills_cli.py" ||
    ! -e "${DOTFILES_ROOT}/.git" ]]; then
    return 0
  fi
  if [[ ! -e "${corpus}/.git" && ! -L "${corpus}/.git" ]]; then
    git -C "${DOTFILES_ROOT}" submodule update --init --checkout -- vendor/skills
  elif [[ -f "${corpus}/.git" && ! -L "${corpus}/.git" ]] &&
    git_dir="$(git -C "${corpus}" rev-parse --absolute-git-dir)" &&
    expected_git_dir="$(git -C "${DOTFILES_ROOT}" rev-parse --path-format=absolute --git-path modules/vendor/skills)" &&
    [[ "${git_dir}" -ef "${expected_git_dir}" && ! -e "${git_dir}/index" &&
      -z "$(find "${corpus}" -mindepth 1 -maxdepth 1 ! -name .git -print -quit)" ]]; then
    # Git may already have the pinned HEAD after an interrupted clone.
    git -C "${DOTFILES_ROOT}" submodule update --init --checkout --force -- vendor/skills
  fi
}

if [[ "${1:-}" == --init-source ]]; then
  init_public_corpus
  exit
fi

profile_resolve
read_only=false
for arg in "$@"; do
  case "${arg}" in --plan | --check | --list | --list-configs | --plugins | --pi-packages) read_only=true ;; esac
done
if [[ "${read_only}" == false ]]; then init_public_corpus; fi
exec python3 -Bs "${script_dir}/agent-profile.py" "$@"
