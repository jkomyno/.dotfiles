#!/usr/bin/env bash
set -Eeuo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
root="$(cd -- "${script_dir}/../.." && pwd -P)"
tmp="$(mktemp -d)"
trap 'rm -rf "${tmp}"' EXIT

export HOME="${tmp}/home" TMPDIR="${tmp}/scratch" CI=true
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export DOTFILES_REPO_URL="${tmp}/origin" DOTFILES_ARCHIVE_URL="file://${tmp}/dotfiles.tar.gz"
export MISE_INSTALL_PATH="${tmp}/bin/mise" DOTFILES_SKIP_SELF_UPDATE=1
DOTFILES_TEST_MV="$(command -v mv)"
export DOTFILES_TEST_MV
unset DOTFILES_SELECTION DOTFILES_SETUP_FORCE_DOTFILES DOTFILES_ACTIVATE_PROFILE
mkdir -p "${HOME}" "${TMPDIR}" "${tmp}/bin" "${DOTFILES_REPO_URL}/install/common" \
  "${DOTFILES_REPO_URL}/scripts/dotfiles" "${DOTFILES_REPO_URL}/target/home/.config/mise"

cp "${root}/setup.sh" "${root}/mise.toml" "${DOTFILES_REPO_URL}/"
cp "${root}/target/home/.config/mise/dotfiles-profile.sh" "${DOTFILES_REPO_URL}/target/home/.config/mise/"
cp "${root}/scripts/dotfiles/configure.sh" "${DOTFILES_REPO_URL}/scripts/dotfiles/"
printf 'exit 0\n' >"${DOTFILES_REPO_URL}/install/common/mise.sh"
cat >"${DOTFILES_REPO_URL}/scripts/dotfiles/mise-setup-staged.sh" <<'RUNNER'
set -eu
printf '%s %s\n' "${DOTFILES_SELECTION}" "$*" >>"${HOME}/stages"
if [[ "${1:-}" == --until ]]; then touch "${HOME}/git-ready"; fi
RUNNER
cat >"${MISE_INSTALL_PATH}" <<'MISE'
#!/usr/bin/env bash
case "$*" in 'bootstrap dotfiles status --help'|trust\ *) exit 0 ;; esac
exit 1
MISE
cat >"${tmp}/bin/mv" <<'MOVE'
#!/usr/bin/env bash
set -eu
if [[ "${DOTFILES_TEST_INTERRUPT_PROMOTION:-0}" == 1 && "$1" == "${HOME}/work/me/.dotfiles" ]]; then
  "${DOTFILES_TEST_MV}" "$@"
  kill -KILL "${PPID}"
  exit 1
fi
exec "${DOTFILES_TEST_MV}" "$@"
MOVE
chmod +x "${MISE_INSTALL_PATH}" "${tmp}/bin/mv"
export PATH="${tmp}/bin:${PATH}"

command git -C "${DOTFILES_REPO_URL}" init -q -b main --template=''
command git -C "${DOTFILES_REPO_URL}" add -- .
command git -C "${DOTFILES_REPO_URL}" -c user.name=Test -c user.email=test@example.invalid \
  -c commit.gpgsign=false commit -qm 'Bootstrap fixture'
command git -C "${DOTFILES_REPO_URL}" archive --prefix=dotfiles/ --format=tar.gz HEAD >"${tmp}/dotfiles.tar.gz"

git() {
  case "${1:-}" in
    --version) [[ -f "${HOME}/git-ready" ]] || return 1 ;;
    clone)
      if [[ "${DOTFILES_TEST_FAIL_CLONE:-0}" == 1 ]]; then
        printf 'fixture clone failed\n' >&2
        return 1
      fi
      ;;
  esac
  command git "$@"
}
export -f git

bootstrap() {
  bash "${root}/setup.sh" --profile work --with go
}

checkout="${HOME}/work/me/.dotfiles"
if DOTFILES_TEST_FAIL_CLONE=1 bootstrap >"${tmp}/failed-clone" 2>&1; then
  printf 'expected archive promotion to fail\n' >&2
  exit 1
fi
grep -Fq 'fixture clone failed' "${tmp}/failed-clone"
[[ -f "${checkout}/setup.sh" && ! -e "${checkout}/.git" ]]
printf 'work added between attempts\n' >"${checkout}/host-owned"

if DOTFILES_TEST_INTERRUPT_PROMOTION=1 bootstrap >"${tmp}/interrupted" 2>&1; then
  printf 'expected archive promotion to be interrupted on retry\n' >&2
  exit 1
fi
[[ ! -e "${checkout}" ]]

bootstrap >"${tmp}/recovered" 2>&1
[[ -d "${checkout}/.git" ]]
[[ "$(git -C "${checkout}" rev-parse HEAD)" == "$(git -C "${DOTFILES_REPO_URL}" rev-parse HEAD)" ]]
grep -Fxq 'work added between attempts' "${checkout}".recovered.*/archive/host-owned
case "$(uname -s)" in
  Darwin) resume_at=install:macos:nanobrew ;;
  Linux) resume_at=install:common:ssh ;;
esac
grep -Fxq "work go --from ${resume_at}" "${HOME}/stages"

commit_origin() {
  command git -C "${DOTFILES_REPO_URL}" add -- .
  command git -C "${DOTFILES_REPO_URL}" -c user.name=Test -c user.email=test@example.invalid \
    -c commit.gpgsign=false commit -qm "$1"
}
self_update() {
  (unset DOTFILES_SKIP_SELF_UPDATE && bootstrap >"${tmp}/self-update" 2>&1)
}

printf 'upstream fix\n' >"${DOTFILES_REPO_URL}/upstream-fix"
commit_origin 'Upstream fix'
printf '# host edit\n' >>"${checkout}/mise.toml"
self_update
if [[ "$(git -C "${checkout}" rev-parse HEAD)" != "$(git -C "${DOTFILES_REPO_URL}" rev-parse HEAD)" ]]; then
  printf 'expected a checkout with local edits to fast-forward\n' >&2
  exit 1
fi
grep -Fxq '# host edit' "${checkout}/mise.toml"

printf '# upstream edit\n' >>"${DOTFILES_REPO_URL}/mise.toml"
commit_origin 'Overlapping upstream edit'
self_update
grep -Fxq '# host edit' "${checkout}/mise.toml"
grep -Fq 'local changes overlap upstream' "${tmp}/self-update"

export HOME="${tmp}/source-home"
checkout="${HOME}/work/me/.dotfiles"
mkdir -p "${checkout}"
tar -xzf "${tmp}/dotfiles.tar.gz" -C "${checkout}" --strip-components 1
touch "${HOME}/git-ready"
printf 'host source changes\n' >"${checkout}/host-owned"
DOTFILES_TEST_FAIL_CLONE=1 bootstrap >"${tmp}/preserved" 2>&1
[[ ! -e "${checkout}/.git" ]]
grep -Fxq 'host source changes' "${checkout}/host-owned"
grep -Fxq 'work go ' "${HOME}/stages"

# A first run with no --profile asks; CI only lets the test answers file through.
export HOME="${tmp}/questions-home"
checkout="${HOME}/work/me/.dotfiles"
mkdir -p "${checkout}"
tar -xzf "${tmp}/dotfiles.tar.gz" -C "${checkout}" --strip-components 1
touch "${HOME}/git-ready"
bash "${root}/setup.sh" >"${tmp}/unasked" 2>&1 </dev/null
grep -Fxq 'full ' "${HOME}/stages"
printf '%s\n' n y y n n y acme "" "" n y >"${tmp}/answers"
rm "${HOME}/stages"
DOTFILES_TEST_FAIL_CLONE=1 DOTFILES_CONFIGURE_INPUT="${tmp}/answers" bash "${root}/setup.sh" >"${tmp}/asked" 2>&1
grep -Fxq 'work go ' "${HOME}/stages"
grep -Fxq 'root = "~/work/acme"' "${HOME}/.config/dotfiles/contexts.toml"

# Work contexts on the command line replace their namesakes and keep the rest of the file.
export HOME="${tmp}/options-home"
checkout="${HOME}/work/me/.dotfiles"
contexts="${HOME}/.config/dotfiles/contexts.toml"
mkdir -p "${checkout}" "${HOME}/.config/dotfiles"
tar -xzf "${tmp}/dotfiles.tar.gz" -C "${checkout}" --strip-components 1
touch "${HOME}/git-ready"
printf '# mine\n[contexts.acme]\nroot = "~/old"\n\n[contexts.keep]\nroot = "~/work/keep"\n' >"${contexts}"
with_options() {
  DOTFILES_TEST_FAIL_CLONE=1 bash "${root}/setup.sh" --profile work --owner "Ada O'Neil" \
    --context-bundle acme=go --context 'acme=~/work/acme' --context-email acme=me@acme.example \
    --context-bundle acme=web --context-bundle acme=go --context beta=/srv/beta "$@"
}
expected='# mine
[contexts.keep]
root = "~/work/keep"

[contexts.acme]
root = "~/work/acme"
git_email = "me@acme.example"
bundles = ["go", "web"]

[contexts.beta]
root = "/srv/beta"'
with_options >"${tmp}/options" 2>&1
[[ "$(<"${contexts}")" == "${expected}" ]]
with_options >"${tmp}/options" 2>&1
[[ "$(<"${contexts}")" == "${expected}" ]] || { printf 'a second run changed the contexts file\n' >&2; exit 1; }
grep -Fxq 'work ' "${HOME}/stages"
rm "${HOME}/stages"
for bad in "--context-bundle acme=nope" "--context-email ghost=me@ghost.example" "--context personal=~/p" \
  "--context gamma=work/gamma" "--context gamma=~/work/*"; do
  # shellcheck disable=SC2086 # each case is a flag and its value
  if with_options ${bad} >"${tmp}/bad" 2>&1; then printf 'expected setup to reject %s\n' "${bad}" >&2; exit 1; fi
done
[[ ! -e "${HOME}/stages" && "$(<"${contexts}")" == "${expected}" ]]

printf 'bootstrap archives recover after failed and interrupted promotion, edited checkouts fast-forward, existing source trees are preserved, a first run asks its questions, and command-line work contexts are saved\n'
