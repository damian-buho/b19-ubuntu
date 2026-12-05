#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2026 Damián Búho <damian.buho@proton.me>
#
# SPDX-License-Identifier: MIT

# Test check-mounts: mounted vs unmounted volume paths.

set -euo pipefail

# shellcheck source=/dev/null
. b19-i18n

fail() {
    b19-log error "MOUNT-CHECK-TEST" "$1"
    printf '%s\n' "${TEST_OUTPUT:-}" >&2
    exit 1
}

VOLFILE="${XDG_CACHE_HOME}/b19-mount-check-test.volumes"
UNMOUNTED="/opt/b19-mount-check-unmounted"

b19-log note "MOUNT-CHECK-TEST" "$(_p "Test %s: mounted path produces no warning" "1")"
printf '/dev/shm\n' > "${VOLFILE}"
TEST_OUTPUT="$(B19_MOUNT_CHECK_FILE="${VOLFILE}" check-mounts 2>&1)" || fail "$(_ "Mounted path check failed")"
if grep --quiet --fixed-strings "${UNMOUNTED}" <<<"${TEST_OUTPUT}"; then
    fail "$(_ "Unexpected unmounted warning")"
fi
b19-log good "MOUNT-CHECK-TEST" "$(_p "Test %s passed" "1")"

b19-log note "MOUNT-CHECK-TEST" "$(_p "Test %s: unmounted path is logged" "2")"
printf '/dev/shm\n%s required\n' "${UNMOUNTED}" > "${VOLFILE}"
TEST_OUTPUT="$(B19_MOUNT_CHECK_FILE="${VOLFILE}" check-mounts 2>&1)" || fail "$(_ "Unmounted path check failed unexpectedly")"
grep --quiet --fixed-strings "${UNMOUNTED}" <<<"${TEST_OUTPUT}" \
    || fail "$(_ "Unmounted path was not logged")"
b19-log good "MOUNT-CHECK-TEST" "$(_p "Test %s passed" "2")"

b19-log note "MOUNT-CHECK-TEST" "$(_p "Test %s: B19_REQUIRE_MOUNTS fails on required path" "3")"
if TEST_OUTPUT="$(B19_MOUNT_CHECK_FILE="${VOLFILE}" B19_REQUIRE_MOUNTS=Y check-mounts 2>&1)"; then
    fail "$(_ "Required mount check did not fail")"
else
    grep --quiet --fixed-strings "${UNMOUNTED}" <<<"${TEST_OUTPUT}" \
        || fail "$(_ "Unmounted path was not logged")"
fi
b19-log good "MOUNT-CHECK-TEST" "$(_p "Test %s passed" "3")"

b19-log note "MOUNT-CHECK-TEST" "$(_p "Test %s: B19_SKIP_MOUNT_CHECK disables the hook" "4")"
TEST_OUTPUT="$(B19_MOUNT_CHECK_FILE="${VOLFILE}" B19_SKIP_MOUNT_CHECK=Y check-mounts 2>&1)" || fail "$(_ "Disabled check failed")"
if grep --quiet --fixed-strings "${UNMOUNTED}" <<<"${TEST_OUTPUT}"; then
    fail "$(_ "Disabled check still logged the path")"
fi
b19-log good "MOUNT-CHECK-TEST" "$(_p "Test %s passed" "4")"

b19-log note "MOUNT-CHECK-TEST" "$(_p "Test %s: b19-prepare-volumes makes the directory under a read-only declaration" "5")"
RODIR="${XDG_CACHE_HOME}/b19-mount-check-test.ro"
mkdir -p "${RODIR}"
printf '%s\n' "\${XDG_CACHE_HOME}/b19-mount-check-test.dir" > "${RODIR}/volumes.deps"
chmod 0444 "${RODIR}/volumes.deps"
chmod 0555 "${RODIR}"
b19-prepare-volumes "${RODIR}/volumes.deps" || fail "$(_ "b19-prepare-volumes failed")"
OWNER="$(id -u)"
# Root hands the prepared directory to the image user.
[ "${OWNER}" -eq 0 ] && OWNER="${B19_UID}"
b19-assert equals "MOUNT-CHECK-TEST" "${OWNER}" "$(stat --format '%u' "${XDG_CACHE_HOME}/b19-mount-check-test.dir")"
if [ "$(id -u)" -ne 0 ]; then
    b19-assert equals "MOUNT-CHECK-TEST" "\${XDG_CACHE_HOME}/b19-mount-check-test.dir" "$(< "${RODIR}/volumes.deps")"
fi
chmod 0755 "${RODIR}"
rm -f "${RODIR}/volumes.deps"
rmdir "${RODIR}"
b19-log good "MOUNT-CHECK-TEST" "$(_p "Test %s passed" "5")"

b19-log note "MOUNT-CHECK-TEST" "$(_p "Test %s: an unreadable declaration is skipped, not fatal" "6")"
printf '%s required\n' "${UNMOUNTED}" > "${VOLFILE}"
chmod 0000 "${VOLFILE}"
if [ -r "${VOLFILE}" ]; then
    b19-log info "MOUNT-CHECK-TEST" "$(_p "Test %s skipped: uid %s reads mode 000" "6" "$(id -u)")"
else
    TEST_OUTPUT="$(B19_MOUNT_CHECK_FILE="${VOLFILE}" B19_REQUIRE_MOUNTS=Y check-mounts 2>&1)" \
        || fail "$(_ "Unreadable declaration failed the check")"
    grep --quiet --fixed-strings "${VOLFILE}" <<<"${TEST_OUTPUT}" \
        || fail "$(_ "Unreadable declaration was not logged")"
    b19-log good "MOUNT-CHECK-TEST" "$(_p "Test %s passed" "6")"
fi

rm -f "${VOLFILE}"
rmdir "${XDG_CACHE_HOME}/b19-mount-check-test.dir"
b19-log good "MOUNT-CHECK-TEST" "$(_ "All mount-check tests passed")"
