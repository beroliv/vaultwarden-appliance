#!/usr/bin/env bash
# Native prune commands are recorded, never executed against a Docker daemon.
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "${ROOT}/vwctl"
TEST_DIR=$(mktemp -d)
trap 'rm -rf -- "${TEST_DIR}"' EXIT
CONFIRM=yes
FAIL=''
require_root() { echo root >>"${TEST_DIR}/guards"; }
require_operation_lock() { echo lock >>"${TEST_DIR}/guards"; }
require_appliance() { :; }
require_docker() { :; }
cleanup_confirm() {
    touch "${TEST_DIR}/confirmed"
    case "${CONFIRM}" in yes) return 0 ;; no) return 1 ;; *) return 2 ;; esac
}
docker() {
    printf '%s\n' "$*" >>"${TEST_DIR}/calls"
    case "$*" in
        'system df --verbose')
            [[ "${FAIL}" != inventory ]] || return 1
            echo 'Docker inventory: unused image; stopped Prusa container and its image' ;;
        'image prune --all --force')
            echo prune >>"${TEST_DIR}/removed"
            [[ "${FAIL}" != prune ]] || return 1
            printf 'Deleted Images:\nunused image\nTotal reclaimed space: 123MB\n' ;;
        *) printf 'Unexpected Docker call: %s\n' "$*" >&2; return 99 ;;
    esac
}
reset_run() {
    rm -f -- "${TEST_DIR}/confirmed"
    : >"${TEST_DIR}/removed"
    : >"${TEST_DIR}/guards"
    : >"${TEST_DIR}/calls"
    CONFIRM=yes
    FAIL=''
}

reset_run
command_cleanup check >"${TEST_DIR}/output"
[[ ! -s "${TEST_DIR}/removed" && ! -s "${TEST_DIR}/guards" && ! -e "${TEST_DIR}/confirmed" ]]
grep -q 'also lists resources that will be kept' "${TEST_DIR}/output"
grep -q 'stopped Prusa' "${TEST_DIR}/output"
printf 'PASS: read-only inventory distinguishes retained resources\n'

reset_run
CONFIRM=no
command_cleanup >"${TEST_DIR}/output"
[[ ! -s "${TEST_DIR}/removed" ]]
grep -q 'Cleanup cancelled' "${TEST_DIR}/output"
printf 'PASS: decline removes nothing\n'

reset_run
command_cleanup >"${TEST_DIR}/output"
[[ $(cat "${TEST_DIR}/removed") == prune ]]
[[ $(wc -l <"${TEST_DIR}/calls") == 2 ]]
grep -Fxq 'image prune --all --force' "${TEST_DIR}/calls"
grep -Fxq root "${TEST_DIR}/guards"
grep -Fxq lock "${TEST_DIR}/guards"
grep -q 'Total reclaimed space: 123MB' "${TEST_DIR}/output"
! grep -Eq 'container|system prune|volume|network|builder|image rm' "${TEST_DIR}/calls"
printf 'PASS: only native image prune executes; containers and other resource types are untouched\n'

for failure in inventory prune; do
    reset_run
    FAIL=${failure}
    if ( command_cleanup ) >"${TEST_DIR}/output" 2>&1; then
        echo "FAIL: ${failure} must stop cleanup" >&2
        exit 1
    fi
    ! grep -q 'Docker image cleanup complete' "${TEST_DIR}/output"
    if [[ "${failure}" == inventory ]]; then
        [[ ! -s "${TEST_DIR}/removed" && ! -e "${TEST_DIR}/confirmed" ]]
    fi
    printf 'PASS: %s failure stops cleanup without claiming completion\n' "${failure}"
done

reset_run
CONFIRM=eof
if ( command_cleanup ) >"${TEST_DIR}/output" 2>&1; then exit 1; fi
[[ ! -s "${TEST_DIR}/removed" ]]
printf 'PASS: failed confirmation removes nothing\n'

reset_run
if ( main cleanup invalid ) >"${TEST_DIR}/output" 2>&1; then exit 1; fi
[[ ! -s "${TEST_DIR}/calls" ]]
printf 'PASS: invalid CLI arguments do not reach Docker\n'

reset_run
main cleanup check >"${TEST_DIR}/output"
[[ ! -s "${TEST_DIR}/removed" && ! -s "${TEST_DIR}/guards" ]]
printf 'PASS: CLI preview remains read-only\n'

menu_run_root_command() { echo "$*" >"${TEST_DIR}/menu-action"; }
printf '16\n0\n' | interactive_menu >"${TEST_DIR}/output"
grep -Fxq cleanup "${TEST_DIR}/menu-action"
printf 'PASS: menu item 16 uses existing privilege handling\n'
