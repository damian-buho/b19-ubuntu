#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2026 Damián Búho <damian.buho@proton.me>
#
# SPDX-License-Identifier: MIT

  set -euo pipefail

  # shellcheck source=/dev/null
  . b19-i18n

  _available="$(locale --all-locales)"
  _missing=""
  for _loc in ${B19_LOCALES:-}; do
    _name="${_loc%.UTF-8}"
    if ! grep --quiet --line-regexp "${_name%.utf8}.utf8" <<<"${_available}"; then _missing="${_missing} ${_loc}"; fi
  done
  b19-assert equals "LOCALES" "" "${_missing# }"
  b19-log info "LOCALES" "$(_p "Every locale of %s is generated" "${B19_LOCALES:-}")"
