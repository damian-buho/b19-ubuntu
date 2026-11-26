#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2026 Damián Búho <damian.buho@proton.me>
#
# SPDX-License-Identifier: MIT

  # A root stage deletes the one-shot user hooks a parent's uid could not remove
  if [ "${EUID}" -eq 0 ] && [ "${STAGE}" != "user" ] && [ -d "${B19_BUILD_PATH}/user" ]; then
    B19_STALE_HOOKS="$(fd --hidden --type file --extension sh --exclude '*.i.sh' . "${B19_BUILD_PATH}/user" | wc --lines)"
    b19-log info "HOOK" "$(_p "Stage %s purges %s stale one-shot user hooks" "${STAGE}" "${B19_STALE_HOOKS}")"
    fd --hidden --type file --extension sh --exclude '*.i.sh' . "${B19_BUILD_PATH}/user" --exec-batch rm --force
    unset B19_STALE_HOOKS
  else
    b19-log debug "HOOK" "$(_p "Stage %s as uid %s purges no user hooks" "${STAGE}" "${EUID}")"
  fi
