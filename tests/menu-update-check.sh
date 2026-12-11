#!/usr/bin/env bash
# Exercise the menu flow without Docker, sudo, or an installed appliance.
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "${ROOT}/vwctl"
TEST_DIR=$(mktemp -d)
trap 'rm -rf -- "${TEST_DIR}"' EXIT

command_update_check() {
    UPDATE_CHECK_AVAILABLE=${AVAILABLE}
    return "${CHECK_STATUS}"
}
menu_run_root_command() { printf '%s\n' "$*" >>"${TEST_DIR}/actions"; }
menu_pause() { echo pause >>"${TEST_DIR}/actions"; }

check() {
    local name=$1 available=$2 status=$3 input=$4 expected=$5 offer=$6
    local actual
    : >"${TEST_DIR}/actions"
    AVAILABLE=${available}
    CHECK_STATUS=${status}
    printf '%s' "${input}" | ( menu_update_check ) >"${TEST_DIR}/output" 2>&1
    actual=$(cat "${TEST_DIR}/actions")
    [[ "${actual}" == "${expected}" ]] || { echo "FAIL: ${name}: ${actual}" >&2; exit 1; }
    if [[ "${offer}" == yes ]]; then
        grep -q 'Install available updates now? \[y/N\]' "${TEST_DIR}/output"
    else
        ! grep -q 'Install available updates now?' "${TEST_DIR}/output"
    fi
    printf 'PASS: %s\n' "${name}"
}

check 'available update: accept' 1 0 $'y\n' update yes
check 'available update: uppercase accept' 2 0 $'Y\n' update yes
check 'available update: Enter returns directly to menu' 1 0 $'\n' '' yes
check 'available update: decline' 1 0 $'n\n' '' yes
check 'available update: invalid answer declines' 1 0 $'yes\n' '' yes
check 'current images: normal pause' 0 0 '' pause no
check 'unknown status: no offer' 0 1 '' pause no
check 'partially failed check: no offer' 1 1 '' pause no
AVAILABLE=1
CHECK_STATUS=0
: >"${TEST_DIR}/actions"
if ( menu_update_check ) </dev/null >"${TEST_DIR}/output" 2>&1; then
    echo 'FAIL: EOF must end menu interaction' >&2
    exit 1
else
    [[ $? == 2 ]]
fi
[[ ! -s "${TEST_DIR}/actions" ]]
printf 'PASS: EOF does not install updates\n'
