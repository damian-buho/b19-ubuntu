#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2026 Damián Búho <damian.buho@proton.me>
#
# SPDX-License-Identifier: MIT

  # shellcheck source=/dev/null
  . b19-i18n

  BOOTSTRAP_CA="/etc/apt/b19-bootstrap-ca.crt"
  BOOTSTRAP_CONF="/etc/apt/apt.conf.d/00b19-bootstrap-ca"

  # apt verifies https mirrors against the bundle until ca-certificates brings the image store
  if [ -s /etc/ssl/certs/ca-certificates.crt ]
  then
    b19-log info "PACKAGES" "$(_p "Trust store %s present, %s not needed" "/etc/ssl/certs/ca-certificates.crt" "${BOOTSTRAP_CA}")"
  elif [ -s "${BOOTSTRAP_CA}" ]
  then
    printf 'Acquire::https::CAInfo "%s";\n' "${BOOTSTRAP_CA}" > "${BOOTSTRAP_CONF}"
    b19-log info "PACKAGES" "$(_p "apt trusts %s until ca-certificates is installed" "${BOOTSTRAP_CA}")"
  else
    b19-log warn "PACKAGES" "$(_p "No trust store and no %s: https mirrors cannot be verified" "${BOOTSTRAP_CA}")"
  fi
