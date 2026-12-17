#!/usr/bin/env bash

# Shared nanobrew release pin and version comparison for setup and maintenance.

if [[ -n "${DOTFILES_NANOBREW_VERSION_LOADED:-}" ]]; then
  return 0
fi
readonly DOTFILES_NANOBREW_VERSION_LOADED=1

readonly NANOBREW_PINNED_VERSION="${NANOBREW_PINNED_VERSION:-v0.1.216}"
readonly NANOBREW_MINIMUM_VERSION="${NANOBREW_PINNED_VERSION#v}"

nanobrew_installed_version() {
  local nb_cmd="${1:-nb}"
  if [[ "${nb_cmd}" != */* ]]; then
    nb_cmd="$(command -v "${nb_cmd}" 2>/dev/null || true)"
  fi
  [[ -n "${nb_cmd}" && -x "${nb_cmd}" ]] || return 0
  "${nb_cmd}" --version 2>/dev/null | awk '{print $1}'
}

nanobrew_version_at_least() {
  local actual="${1#v}"
  local required="${2#v}"
  [[ "${actual}" =~ ^[0-9]+(\.[0-9]+)*$ && "${required}" =~ ^[0-9]+(\.[0-9]+)*$ ]] || return 1

  local -a actual_parts=() required_parts=()
  local IFS=.
  read -r -a actual_parts <<<"${actual}"
  read -r -a required_parts <<<"${required}"

  local count="${#actual_parts[@]}"
  if [[ "${#required_parts[@]}" -gt "${count}" ]]; then
    count="${#required_parts[@]}"
  fi

  local i actual_part required_part
  for ((i = 0; i < count; i++)); do
    actual_part="${actual_parts[i]:-0}"
    required_part="${required_parts[i]:-0}"
    if ((10#${actual_part} > 10#${required_part})); then
      return 0
    fi
    if ((10#${actual_part} < 10#${required_part})); then
      return 1
    fi
  done
  return 0
}
