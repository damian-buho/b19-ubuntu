#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2026 Damián Búho <damian.buho@proton.me>
#
# SPDX-License-Identifier: MIT

# Test livecheck.d runs the .live checks, readycheck.d the others and healthcheck.d all of one list.

set -euo pipefail

# shellcheck source=/dev/null
. b19-i18n

ROOT="/tmp/b19-test-health-signals.$$"
mkdir --parents "${ROOT}/checks" "${ROOT}/state" "${ROOT}/runtime"

# Writes check $1 that fails while flag $2 exists and, under the rendezvous flag, starts as $3 and waits for $4
write_check() {
    cat >"$1" <<EOF
#!/usr/bin/env bash
[ ! -e "${ROOT}/$2" ] || exit 1
[ -e "${ROOT}/rendezvous" ] || exit 0
: >"${ROOT}/$3"
for _ in \$(seq 600); do [ ! -e "${ROOT}/$4" ] || exit 0; sleep 0.1; done
exit 1
EOF
}
write_check "${ROOT}/checks/0100-live.live.sh" live-fails live-started ready-started
write_check "${ROOT}/checks/0100-ready.sh" ready-fails ready-started live-started

# Probes runner $1 on the isolated tree and prints "<exit code> <failed names>"
probe() {
    local _code=0 _names
    _names=$(env "B19_HEALTH_PATH=${ROOT}/checks" "B19_TEMP_PATH=${ROOT}/state" \
        "B19_RUNTIME_PATH=${ROOT}/runtime" "B19_HEALTH_DRAIN_FILE=${ROOT}/drain" "B19_HEALTH_CHECK_TIMEOUT=120" \
        "B19_HEALTH_LOCK_TIMEOUT=1" "$1" 2>/dev/null) || _code=$?
    echo "${_code} ${_names}"
}

# Fails naming the case when runners livecheck.d, readycheck.d and healthcheck.d do not answer $2, $3 and $4
expect() {
    local _case="$1" _runner _expected _actual
    for _runner in livecheck.d readycheck.d healthcheck.d; do
        shift
        _expected="$1"
        _actual=$(probe "${_runner}")
        b19-log info "SIGNALS-TEST" "$(_p "Case %s, %s: expected %s, got %s" "${_case}" "${_runner}" "${_expected}" "${_actual}")"
        b19-assert equals "SIGNALS-TEST" "${_expected}" "${_actual}"
    done
}

expect "all pass" "0 " "0 " "0 "

: >"${ROOT}/live-fails"
expect "dead process" "1 0100-live.live.sh" "0 " "1 0100-live.live.sh"
: >"${ROOT}/ready-fails"
expect "both fail" "1 0100-live.live.sh" "1 0100-ready.sh" "2 0100-live.live.sh 0100-ready.sh"
rm --force -- "${ROOT}/live-fails"
expect "slow dependency" "0 " "1 0100-ready.sh" "1 0100-ready.sh"
rm --force -- "${ROOT}/ready-fails"

: >"${ROOT}/drain"
expect "draining" "0 " "1 " "1 "
rm --force -- "${ROOT}/drain"

printf '%s\n' "$$" >"${ROOT}/runtime/bootstrap.d.pid"
expect "bootstrapping" "0 " "1 " "1 "
rm --force -- "${ROOT}/runtime/bootstrap.d.pid"

# Each check waits for the other, so the two runners deadlock if they ever share a lock
: >"${ROOT}/rendezvous"
probe livecheck.d >"${ROOT}/live.verdict" &
LIVE_PID=$!
probe readycheck.d >"${ROOT}/ready.verdict"
wait "${LIVE_PID}"
b19-assert equals "SIGNALS-TEST" "0 " "$(<"${ROOT}/live.verdict")"
b19-assert equals "SIGNALS-TEST" "0 " "$(<"${ROOT}/ready.verdict")"
b19-assert equals "SIGNALS-TEST" "0" "$(head --lines=1 "${ROOT}/state/livecheck.d/last-verdict")"
b19-assert equals "SIGNALS-TEST" "0" "$(head --lines=1 "${ROOT}/state/readycheck.d/last-verdict")"

rm --recursive --force "${ROOT}"
b19-log good "SIGNALS-TEST" "$(_ "livecheck.d, readycheck.d and healthcheck.d split one check list by signal")"
