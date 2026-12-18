#!/usr/bin/env bash

set -Eeuo pipefail

if [[ -n "${DOTFILES_DEBUG:-}" ]]; then
	set -x
fi

readonly DEFAULT_GITHUB_HOST="github.com"
readonly DEFAULT_GH_AUTH_SCOPES="repo,read:org,gist,admin:public_key,admin:ssh_signing_key,write:packages"
readonly DEFAULT_GH_EXTENSIONS="nektos/gh-act"
readonly GIT_LOCAL_CONFIG="${HOME}/.config/git/config.local"
# The terminal the sign-in talks to. Overridable so the check can run without one.
readonly LOGIN_TTY="${DOTFILES_GH_LOGIN_TTY:-/dev/tty}"

log() {
	printf '==> %s\n' "$*" >&2
}

activate_mise() {
	if [[ -x "${HOME}/.local/bin/mise" ]]; then
		eval "$("${HOME}/.local/bin/mise" activate bash)"
	elif command -v mise >/dev/null 2>&1; then
		eval "$(mise activate bash)"
	fi
}

require_gh() {
	if command -v gh >/dev/null 2>&1; then
		return 0
	fi

	log "Skipping GitHub CLI setup because gh is not available yet"
	return 1
}

# Only touch host-scoped settings, which live in the unmanaged hosts.yml.
# `gh config set` without --host rewrites ~/.config/gh/config.yml (dropping
# comments and ordering), which would fight with the managed config file.
configure_gh() {
	gh config set git_protocol ssh --host "${DEFAULT_GITHUB_HOST}" >/dev/null
}

is_authenticated() {
	gh auth status --hostname "${DEFAULT_GITHUB_HOST}" >/dev/null 2>&1
}

print_login_hint() {
	local scopes="${GH_AUTH_SCOPES:-${DEFAULT_GH_AUTH_SCOPES}}"

	log "GitHub CLI is not authenticated for ${DEFAULT_GITHUB_HOST}"
	log "Run: gh auth login --hostname ${DEFAULT_GITHUB_HOST} --git-protocol ssh --web --scopes \"${scopes}\""
}

# Signing in needs a person, so only try it with a terminal attached. gh prints
# a one-time code and waits for the confirmation in the browser.
login() {
	local scopes="${GH_AUTH_SCOPES:-${DEFAULT_GH_AUTH_SCOPES}}"

	[[ -z "${DOTFILES_SKIP_GH_LOGIN:-}" ]] || return 1
	(: <"${LOGIN_TTY}") 2>/dev/null || return 1

	log "Signing in to GitHub (set DOTFILES_SKIP_GH_LOGIN=1 to skip this)"
	gh auth login --hostname "${DEFAULT_GITHUB_HOST}" --git-protocol ssh --web --skip-ssh-key \
		--scopes "${scopes}" <"${LOGIN_TTY}" || return 1
	is_authenticated
}

git_identity_has() {
	git config --global --includes --get "user.$1" >/dev/null 2>&1
}

# The tracked Git config carries no identity and includes config.local. Fill
# that in from the signed-in account when this machine has none of its own.
seed_git_identity() {
	local includes account login id

	command -v git >/dev/null 2>&1 || return 0
	includes="$(git config --global --get-all include.path 2>/dev/null || true)"
	# shellcheck disable=SC2088  # Git stores the include path with a literal tilde.
	[[ $'\n'"${includes}"$'\n' == *$'\n''~/.config/git/config.local'$'\n'* ]] || return 0
	if git_identity_has name && git_identity_has email; then
		return 0
	fi

	account="$(gh api user --jq '[.login, (.id | tostring)] | @tsv' 2>/dev/null || true)"
	IFS=$'\t' read -r login id <<<"${account}"
	if [[ -z "${login:-}" || -z "${id:-}" ]]; then
		log "Could not read the GitHub account; set the Git identity in ${GIT_LOCAL_CONFIG}"
		return 0
	fi

	git_identity_has name || git config --file "${GIT_LOCAL_CONFIG}" user.name "${login}"
	git_identity_has email || git config --file "${GIT_LOCAL_CONFIG}" user.email "${id}+${login}@users.noreply.github.com"
	log "Git identity set from the GitHub account ${login} in ${GIT_LOCAL_CONFIG}"
}

extension_installed() {
	local repository="$1"

	gh extension list | awk '{ print $3 }' | grep -Fxq "${repository}"
}

install_extension() {
	local repository="$1"

	if extension_installed "${repository}"; then
		log "gh extension ${repository} already installed"
		return 0
	fi

	log "Installing gh extension ${repository}"
	if ! gh extension install "${repository}"; then
		log "Failed to install gh extension ${repository}"
	fi
}

# Mirrors install/common/git-signing.sh so the key uploaded here is the one
# Git is configured to sign with.
detect_signing_key() {
	local candidate

	for candidate in "${GIT_SSH_SIGNING_KEY:-}" "${HOME}/.ssh/id_ed25519.pub" "${HOME}/.ssh/id_rsa.pub"; do
		[[ -n "${candidate}" ]] || continue
		[[ "${candidate}" == *.pub ]] || candidate="${candidate}.pub"

		if [[ -f "${candidate}" ]]; then
			printf '%s\n' "${candidate}"
			return 0
		fi
	done

	return 1
}

# `gh ssh-key list` prints title, key, date, id, and type separated by tabs.
# GitHub registers a key once per type, so match the type as well.
key_registered() {
	local key_material="$1"
	local key_type="$2"

	gh ssh-key list 2>/dev/null |
		awk -F '\t' -v key="${key_material}" -v type="${key_type}" \
			'index($2, key) && $5 == type { found = 1 } END { exit !found }'
}

# upload_key <authentication|signing> <title>
upload_key() {
	local key_type="$1"
	local title="$2"
	local key_path key_material

	if ! key_path="$(detect_signing_key)"; then
		log "No SSH public key found; skipping GitHub ${key_type} key upload"
		return 0
	fi

	key_material="$(awk '{ print $2 }' "${key_path}")"

	if key_registered "${key_material}" "${key_type}"; then
		log "SSH key ${key_path} already registered on GitHub for ${key_type}"
		return 0
	fi

	log "Uploading ${key_path} to GitHub for ${key_type}"
	if ! gh ssh-key add "${key_path}" --type "${key_type}" --title "${title}"; then
		log "Failed to upload the key; run: gh ssh-key add ${key_path} --type ${key_type}"
	fi
}

install_extensions() {
	local extensions_string="${GH_EXTENSIONS:-${DEFAULT_GH_EXTENSIONS}}"
	local extension

	for extension in ${extensions_string}; do
		install_extension "${extension}"
	done
}

main() {
	activate_mise
	require_gh || return 0
	configure_gh

	if ! is_authenticated && ! login; then
		print_login_hint
		return 0
	fi

	log "GitHub CLI authenticated for ${DEFAULT_GITHUB_HOST}"
	seed_git_identity
	upload_key authentication "$(hostname -s)"
	upload_key signing "$(hostname -s) signing key"
	install_extensions
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
	main "$@"
fi
