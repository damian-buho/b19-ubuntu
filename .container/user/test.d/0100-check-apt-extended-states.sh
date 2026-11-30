#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2026 Damián Búho <damian.buho@proton.me>
#
# SPDX-License-Identifier: MIT

  set -eou pipefail

  # shellcheck source=/dev/null
  . b19-i18n

  STATES="/var/lib/apt/extended_states"

  # The apt cache mount covers only the lists, so the image layer keeps apt’s auto-installed marks
  if ! grep -q '^Auto-Installed: 1$' "${STATES}" 2>/dev/null; then
    b19-log error "TEST" "$(_p "%s carries no auto-installed mark" "${STATES}")"
    exit 1
  fi

  b19-log good "TEST" "$(_p "%s carries %s auto-installed marks" "${STATES}" "$(grep -c '^Auto-Installed: 1$' "${STATES}")")"
