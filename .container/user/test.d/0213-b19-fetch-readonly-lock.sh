#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2026 Damián Búho <damian.buho@proton.me>
#
# SPDX-License-Identifier: MIT

  set -eou pipefail

  _stub="/tmp/b19-fetch-readonly-lock.$$"
  mkdir --parents "${_stub}/dl" "${_stub}/out"
  trap 'chmod --recursive u+w -- /tmp/b19-fetch-readonly-lock.$$; rm --recursive --force -- /tmp/b19-fetch-readonly-lock.$$' EXIT

  export B19_FETCH_LOCAL_CACHE=N B19_FETCH_DOCKER_CACHE=Y B19_OFFGRID_MODE=N
  export B19_DOWNLOAD_PATH="${_stub}/dl" B19_TEMP_PATH="${_stub}/out"
  printf 'cached\n' > "${B19_DOWNLOAD_PATH}/ro-file"
  : > "${B19_DOWNLOAD_PATH}/ro-file.lock"
  chmod 0444 "${B19_DOWNLOAD_PATH}/ro-file.lock"
  if [ -w "${B19_DOWNLOAD_PATH}/ro-file.lock" ]; then
    b19-log info "FETCH-RO-LOCK" "Skipped: uid $(id -u) writes mode 0444"
    exit 0
  fi

  NO_COLOR=1 b19-fetch "TEST" "https://example.com/ro.tar.gz" "ro-file" > "${_stub}/fetch.out" 2>&1

  b19-assert equals "FETCH-RO-LOCK" "cached" "$(cat "${_stub}/out/ro-file")"
  b19-assert matches "FETCH-RO-LOCK" "not writable" "$(cat "${_stub}/fetch.out")"
