#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2026 Damián Búho <damian.buho@proton.me>
#
# SPDX-License-Identifier: MIT

  set -euo pipefail

  # shellcheck source=/dev/null
  . b19-i18n

  _stub="$(mktemp --directory)"
  trap 'kill "${_server:-}" 2>/dev/null || true; wait 2>/dev/null || true; rm --recursive --force -- "${_stub}"' EXIT
  mkdir --parents "${_stub}/www" "${_stub}/dl" "${_stub}/tmp"

  # self-signed TLS for a local file server, trusted through the build CA bundle
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 1 \
    -subj "/CN=127.0.0.1" -addext "subjectAltName=IP:127.0.0.1"                      \
    -keyout "${_stub}/key.pem" -out "${_stub}/cert.pem" 2>/dev/null
  printf 'fresh bytes\n' > "${_stub}/www/payload"
  _fresh="$(sha512sum "${_stub}/www/payload" | cut -d' ' -f1)"

  # first port in the range nothing listens on
  _port=""
  for _try in $(seq 20000 20100); do
    if ! { exec 7<>"/dev/tcp/127.0.0.1/${_try}"; } 2>/dev/null; then _port="${_try}"; break; fi
    exec 7>&-
  done
  b19-assert matches "FETCH-STALE" '^[0-9]+$' "${_port}"
  ( cd "${_stub}/www" && exec openssl s_server -quiet -WWW -accept "127.0.0.1:${_port}" \
      -cert "${_stub}/cert.pem" -key "${_stub}/key.pem" ) > "${_stub}/server.log" 2>&1 &
  _server=$!
  for _try in $(seq 300); do
    if { exec 7<>"/dev/tcp/127.0.0.1/${_port}"; } 2>/dev/null; then exec 7>&-; break; fi
    sleep 0.1
  done
  if ! { exec 7<>"/dev/tcp/127.0.0.1/${_port}"; } 2>/dev/null
  then
    b19-log error "FETCH-STALE" "$(_p "File server never listened on %s: %s" "${_port}" "$(cat "${_stub}/server.log")")"
    exit 1
  fi
  exec 7>&-
  b19-log info "FETCH-STALE" "$(_p "File server on port %s after %s tries" "${_port}" "${_try}")"

  export B19_FETCH_LOCAL_CACHE=N B19_FETCH_DOCKER_CACHE=Y B19_OFFGRID_MODE=N B19_DOWNLOAD_ATTEMPTS=1
  export B19_DOWNLOAD_DISK_CACHE=64m B19_DOWNLOAD_MAX_TRIES=1 B19_DOWNLOAD_RETRY_WAIT=1
  export B19_DOWNLOAD_PATH="${_stub}/dl" B19_TEMP_PATH="${_stub}/tmp" B19_BUILD_CA_FILE="${_stub}/cert.pem"
  unset M6E_NEAR_CACHE_HOST

  # a stale cached copy under the target name is replaced, never copied out
  printf 'stale bytes\n' > "${_stub}/dl/payload"
  b19-fetch "TEST" "https://127.0.0.1:${_port}/payload" "payload" "${_fresh}"
  b19-assert equals "FETCH-STALE" "${_fresh}" "$(sha512sum "${_stub}/tmp/payload" | cut -d' ' -f1)"
  b19-assert equals "FETCH-STALE" "" "$(fd --hidden --glob 'payload.*' "${_stub}/dl" --exclude '*.lock')"

  # a hash the source never matches fails the call
  rm --force -- "${_stub}/tmp/payload"
  if b19-fetch "TEST" "https://127.0.0.1:${_port}/payload" "payload" "$(printf '0%.0s' $(seq 128))" > "${_stub}/bad.out" 2>&1
  then
    b19-log error "FETCH-STALE" "$(_p "A wrong hash passed: %s" "$(cat "${_stub}/bad.out")")"
    exit 1
  fi
  b19-assert equals "FETCH-STALE" "" "$(fd --hidden --glob payload "${_stub}/tmp")"
