#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2026 Damián Búho <damian.buho@proton.me>
#
# SPDX-License-Identifier: MIT

# Installs livecheck.d and readycheck.d, the signal names of the healthcheck.d runner
for _runner in livecheck.d readycheck.d; do
  b19-run "HEALTH.D" "$(_p "Link %s to healthcheck.d" "${B19_TOOLS_PATH}/${_runner}")" -- \
    ln --symbolic --force healthcheck.d "${B19_TOOLS_PATH}/${_runner}"
done
