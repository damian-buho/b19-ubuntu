#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2026 Damián Búho <damian.buho@proton.me>
#
# SPDX-License-Identifier: MIT

  set -eou pipefail

  # shellcheck source=/dev/null
  . b19-i18n

  FAILED=0
  T="$(mktemp --directory "${B19_TEMP_PATH:-/tmp}/secrets-XXXXXX")"
  trap 'rm --recursive --force "${T}"' EXIT

  # Writes one Kubernetes Secret volume generation and points ..data at it, as the kubelet does
  publish() {
    local _gen="..2026_11_25_00_00_00.$1"
    mkdir --parents "${T}/k8s/${_gen}"
    printf '%s\n' "$2" > "${T}/k8s/${_gen}/app.password"
    ln --symbolic --force --no-dereference "${_gen}" "${T}/k8s/..data"
    ln --symbolic --force ..data/app.password "${T}/k8s/app.password"
  }

  # Sources the loader in a subshell and prints the loaded value, the stray dot variable and the log
  load() {
    (
      [ "$1" = "dotglob" ] && shopt -s dotglob
      unset APP_PASSWORD __DATA
      # shellcheck source=/dev/null
      NO_COLOR=1 B19_VERBOSITY=info B19_SECRETS_PATH="${T}/k8s" . b19-load-secrets 2>"${T}/log"
      printf '%s|%s|%s' "${APP_PASSWORD:-}" "${__DATA:-unset}" "$(grep --count --ignore-case 'binary' "${T}/log" || true)"
    )
  }

  # Fails the test when one case does not load exactly the wanted value
  check() {
    local _case="$1" _want="$2" _got
    _got="$(load "$3")"
    if [ "${_got}" != "${_want}|unset|0" ]; then
      b19-log error "b19-load-secrets" "$(_p "Case %s: expected %s, got %s" "${_case}" "${_want}|unset|0" "${_got}")"
      FAILED=$((FAILED + 1))
    fi
  }

  publish 000000001 first
  check "symlinked key" first plain
  check "symlinked key under dotglob" first dotglob
  publish 000000002 rotated
  check "rotated ..data" rotated plain

  [ "${FAILED}" -eq 0 ] || exit 1
  b19-log good "b19-load-secrets" "$(_ "Kubernetes Secret volume layout loads")"
