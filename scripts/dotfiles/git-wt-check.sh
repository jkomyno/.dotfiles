#!/usr/bin/env bash
# Exercise git wt and git-twig against temporary homes and repositories.

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/dotfiles/lib.sh
source "${SCRIPT_DIR}/lib.sh"

GIT_WT="${DOTFILES_ROOT}/target/home/.local/bin/git-wt"
check_root=""
LOG=/dev/null

cleanup() {
  local status=$?
  if [[ "${status}" != 0 && -s "${LOG}" ]]; then
    error "last output of the failing step:"
    tail -n 20 "${LOG}" >&2
  fi
  [[ -z "${check_root}" ]] || rm -rf "${check_root}"
}

fail() {
  error "$*"
  exit 1
}

expect() {
  local label="$1" expected="$2" actual="$3"
  [[ "${actual}" == "${expected}" ]] || fail "${label}: expected [${expected}], got [${actual}]"
}

# The installed binary, not a mise shim: shims resolve tools from the real HOME's config.
locate_twig() {
  run_source_mise which git-twig 2>/dev/null || command -v git-twig 2>/dev/null ||
    fail "git-twig is not installed; run: just update mise"
}

# A home with the tracked Git config, an identity, one acme work context and git-twig on PATH.
make_home() {
  local twig
  twig="$(locate_twig)"
  check_root="$(cd "$(mktemp -d)" && pwd -P)"
  LOG="${check_root}/log"
  HOME="${check_root}/home"
  mkdir -p "${HOME}/.config/git" "${HOME}/.config/dotfiles" "${HOME}/.local/bin" "${check_root}/bin"
  ln -s "${twig}" "${check_root}/bin/git-twig"
  ln -s "${GIT_WT}" "${HOME}/.local/bin/git-wt"
  for name in config attributes ignore; do
    ln -s "${DOTFILES_ROOT}/target/home/.config/git/${name}" "${HOME}/.config/git/${name}"
  done
  printf '[user]\n\tname = Check\n\temail = check@example.invalid\n' >"${HOME}/.config/git/config.local"
  unset CODEX_HOME CLAUDE_CONFIG_DIR DOTFILES_CONTEXT GIT_CONFIG_GLOBAL GIT_DIR GIT_WORK_TREE \
    GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL TWIG_TRACE
  export HOME XDG_CONFIG_HOME="${HOME}/.config" XDG_STATE_HOME="${HOME}/.local/state" \
    DOTFILES_CONTEXTS_FILE="${HOME}/.config/dotfiles/contexts.toml" \
    XDG_DATA_HOME="${HOME}/.local/share" XDG_CACHE_HOME="${HOME}/.cache" GIT_CONFIG_NOSYSTEM=1 \
    PATH="${check_root}/bin:$(dirname "$(mise_bin)"):${PATH}"
  make_acme_context
}

# An acme context whose identity and generated signing config are separate includes.
make_acme_context() {
  local git_dir="${HOME}/.config/git"
  mkdir -p "${HOME}/.ssh"
  printf 'ssh-ed25519 AAAATEST check\n' >"${HOME}/.ssh/id_ed25519.pub"
  bash "${DOTFILES_ROOT}/install/common/git-signing.sh" >>"${LOG}" 2>&1
  mv "${git_dir}/config-composio-signing" "${git_dir}/config-acme-signing"
  printf '[user]\n\temail = me@acme.example\n' >"${git_dir}/config-acme"
  printf '[contexts.acme]\nroot = "~/work/acme"\ngit_config = ["%s", "%s"]\n' \
    "~/.config/git/config-acme" "~/.config/git/config-acme-signing" >"${HOME}/.config/dotfiles/contexts.toml"
  python3 -Bs "${DOTFILES_ROOT}/scripts/dotfiles/contexts.py" >>"${LOG}" 2>&1
}

# The fixture signing key is not usable, so fixture commits skip signing.
commit() {
  git -c commit.gpgSign=false "$@"
}

# A repository at $1 whose origin's main is one commit behind the local main.
make_repo() {
  local repo="$1" upstream="${check_root}/upstream/${1##*/}-$RANDOM.git"
  mkdir -p "${repo}"
  git init -q --bare "${upstream}"
  git -C "${repo}" init -q
  printf 'tracked\n' >"${repo}/a.txt"
  git -C "${repo}" add a.txt
  commit -C "${repo}" commit -qm base
  git -C "${repo}" remote add origin "${upstream}"
  git -C "${repo}" push -q origin main
  git -C "${repo}" remote set-head origin main
  commit -C "${repo}" commit -q --allow-empty -m local
}

wt() {
  (cd "$1" && shift && "${GIT_WT}" "$@")
}

check_paths() {
  local personal="${HOME}/code/repo" nested="${HOME}/work/acme/team/svc" sibling="${HOME}/work/acme2/repo"
  make_repo "${personal}"
  make_repo "${nested}"
  make_repo "${sibling}"
  expect "acme identity" "me@acme.example" "$(git -C "${nested}" config user.email)"
  expect "acme signing" "true" "$(git -C "${nested}" config commit.gpgSign)"
  expect "sibling signing" "" "$(git -C "${sibling}" config commit.gpgSign || true)"
  expect "personal path" "${HOME}/.worktrees/repo/feat-x" "$(wt "${personal}" path feat/x)"
  expect "nested acme path" "${HOME}/work/acme/.worktrees/svc/feat-x" "$(mkdir -p "${nested}/src" && wt "${nested}/src" path feat/x)"
  expect "sibling prefix path" "${HOME}/.worktrees/repo/a-b-c" "$(wt "${sibling}" path a/b/c)"
  if wt "${personal}" path 'bad..name' 2>>"${LOG}"; then fail "an invalid branch name was accepted"; fi
}

check_new_and_rm() {
  local repo="${HOME}/code/repo" dest out
  dest="${HOME}/.worktrees/repo/feat-x"
  out="$(wt "${repo}" new feat/x 2>>"${LOG}")"
  expect "new prints only the path" "${dest}" "${out}"
  expect "default base is origin's default branch" "$(git -C "${repo}" rev-parse origin/main)" "$(git -C "${dest}" rev-parse HEAD)"
  if git -C "${dest}" rev-parse --abbrev-ref '@{upstream}' >>"${LOG}" 2>&1; then fail "the new branch tracks a remote"; fi
  expect "twig.worktreesDir" "${HOME}/.worktrees/repo" "$(git -C "${repo}" config --local twig.worktreesDir)"
  expect "path from a linked worktree" "${HOME}/.worktrees/repo/other" "$(wt "${dest}" path other)"
  expect "explicit base" "$(git -C "${repo}" rev-parse main)" "$(git -C "$(wt "${repo}" new from-head main 2>>"${LOG}")" rev-parse HEAD)"

  [[ "$(wt "${repo}" new feat/x 2>&1)" == *"already exists; attach a worktree to it with: git twig new ${dest} feat/x"* ]] ||
    fail "an existing branch was not refused with the attach command"
  mkdir -p "${HOME}/.worktrees/repo/taken"
  [[ "$(wt "${repo}" new taken 2>&1)" == *"destination already exists"* ]] || fail "an existing destination was not refused"
  if git -C "${repo}" show-ref --verify --quiet refs/heads/taken; then fail "a refused new created its branch"; fi

  (cd "${repo}" && git twig new -b plain/y >>"${LOG}" 2>&1)
  [[ -d "${HOME}/.worktrees/repo/plain-y" ]] || fail "plain git twig new -b did not land in the layout"

  printf 'scratch\n' >"${dest}/untracked.txt"
  if wt "${repo}" rm "${dest}" >>"${LOG}" 2>&1; then fail "rm removed a worktree with untracked files"; fi
  [[ -f "${dest}/untracked.txt" ]] || fail "a refused rm changed the worktree"
  rm "${dest}/untracked.txt"
  wt "${repo}" rm "${dest}" >>"${LOG}" 2>&1
  [[ ! -e "${dest}" ]] || fail "rm left the worktree directory"
  git -C "${repo}" show-ref --verify --quiet refs/heads/feat/x || fail "rm deleted the branch"
}

# Runs the command that the tracked Claude settings register for EVENT, as Claude Code does.
hook() {
  local command
  command="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["hooks"][sys.argv[2]][0]["hooks"][0]["command"])' \
    "${DOTFILES_ROOT}/target/home/.claude/settings.json" "$1")"
  sh -c "${command}" <<<"$2"
}

check_claude_hooks() {
  local repo="${HOME}/work/acme/team/svc" dest out
  dest="${HOME}/work/acme/.worktrees/svc/worktree-review-1"
  out="$(hook WorktreeCreate "{\"session_id\":\"s\",\"cwd\":\"${repo}/\",\"hook_event_name\":\"WorktreeCreate\",\"name\":\"review-1\"}" 2>>"${LOG}")"
  expect "hook create stdout" "${dest}" "${out}"
  expect "hook branch" "worktree-review-1" "$(git -C "${dest}" branch --show-current)"
  if hook WorktreeCreate '{"cwd":"'"${repo}"'","name":"review-1"}' >>"${LOG}" 2>&1; then fail "hook create reused a branch"; fi

  local remove="{\"hook_event_name\":\"WorktreeRemove\",\"worktree_path\":\"${dest}\"}"
  printf 'edit\n' >>"${dest}/a.txt"
  if hook WorktreeRemove "${remove}" 2>>"${LOG}"; then fail "hook remove accepted uncommitted changes"; fi
  commit -C "${dest}" commit -qam unpushed
  if hook WorktreeRemove "${remove}" 2>>"${LOG}"; then fail "hook remove accepted commits on no remote branch"; fi
  [[ -d "${dest}" ]] || fail "a refused hook remove deleted the worktree"
  git -C "${dest}" push -q origin worktree-review-1
  hook WorktreeRemove "${remove}" >>"${LOG}" 2>&1
  [[ ! -e "${dest}" ]] || fail "hook remove left a pushed, clean worktree"
  git -C "${repo}" show-ref --verify --quiet refs/heads/worktree-review-1 || fail "hook remove deleted the branch"
  hook WorktreeRemove "${remove}" >>"${LOG}" 2>&1 || fail "hook remove of a missing worktree failed"
}

check_adopt() {
  local repo="${HOME}/code/legacy" dir="${HOME}/.worktrees/legacy" plan expected
  make_repo "${repo}"
  git -C "${repo}" worktree add -q -b outer "${check_root}/old/outer"
  git -C "${repo}" worktree add -q -b nested/inner "${check_root}/old/outer/inner"
  git -C "${repo}" worktree add -q -b app "${repo}/.claude/worktrees/app"
  git -C "${repo}" worktree add -q -b codex "${HOME}/.codex-acme/worktrees/1/legacy"
  git -C "${repo}" worktree add -q -b kept "${check_root}/old/kept"
  git -C "${repo}" worktree lock "${check_root}/old/kept"
  git -C "${repo}" worktree add -q --detach "${check_root}/old/detached"
  expected="skip ${repo}/.claude/worktrees/app: app-managed (--include-app moves it)
skip ${HOME}/.codex-acme/worktrees/1/legacy: app-managed (--include-app moves it)
move ${check_root}/old/outer/inner -> ${dir}/nested-inner
skip ${check_root}/old/detached: detached HEAD
move ${check_root}/old/outer -> ${dir}/outer
skip ${check_root}/old/kept: locked"
  plan="$(wt "${repo}" adopt 2>>"${LOG}")"
  expect "adopt plan" "${expected}" "${plan}"
  [[ -d "${check_root}/old/outer/inner" && ! -e "${dir}" ]] || fail "adopt without --yes moved something"

  wt "${repo}" adopt --yes >>"${LOG}" 2>&1
  [[ -f "${dir}/outer/a.txt" && -f "${dir}/nested-inner/a.txt" ]] || fail "adopt --yes did not move the worktrees"
  expect "moved branch" "nested/inner" "$(git -C "${dir}/nested-inner" branch --show-current)"
  [[ -d "${repo}/.claude/worktrees/app" ]] || fail "adopt moved an app-managed worktree"
  [[ "$(wt "${repo}" adopt 2>>"${LOG}")" == *"skip ${dir}/outer: already in place"* ]] || fail "a second adopt planned a move"
}

# Git reads ~/.config/git/attributes and ~/.config/git/ignore by default.
check_global_files() {
  local repo="${HOME}/code/repo"
  expect "global attributes" "x.rs: merge: mergiraf" "$(git -C "${repo}" check-attr merge -- x.rs)"
  git -C "${repo}" check-ignore -q .DS_Store || fail "the global ignore file is not read"
}

# git-twig falls back to stock Git, without copy-on-write, for config it cannot
# model natively; TWIG_TRACE names the reason. Only APFS is guaranteed to clone here.
check_native_clone() {
  local repo trace
  is_macos || return 0
  for repo in "${HOME}/code/repo" "${HOME}/work/acme/team/svc"; do
    trace="${check_root}/trace"
    (cd "${repo}" && TWIG_TRACE=1 "${GIT_WT}" new native/clone >/dev/null 2>"${trace}")
    grep -q 'APFS CoW: verified tracked files' "${trace}" ||
      fail "${repo}: git-twig did not clone natively: $(grep 'stock Git' "${trace}" || true)"
  done
}

main() {
  trap cleanup EXIT
  make_home
  check_paths
  check_new_and_rm
  check_claude_hooks
  check_adopt
  check_global_files
  check_native_clone
  log "git wt checks passed"
}

main "$@"
