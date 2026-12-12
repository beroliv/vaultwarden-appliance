#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "${ROOT}/libexec/backup"
TEST_DIR=$(mktemp -d)
trap 'rm -rf -- "${TEST_DIR}"' EXIT
READ_STATUS=0
RESOLVE_STATUS=0
MOUNT_STATUS=0
COPY_STATUS=0
RETENTION_STATUS=0
FINISH_STATUS=0
READ_ONLY=false
WRITE_FAIL=false
usb_status_write() {
    printf '%s|%s|%s\n' "$2" "$3" "$4" >>"${TEST_DIR}/states"
    [[ "${WRITE_FAIL}" == false ]]
}
backup_read_state() { BACKUP_UUID=ABCD-1234; return "${READ_STATUS}"; }
backup_resolve_media() { BACKUP_TOPOLOGY=topology; return "${RESOLVE_STATUS}"; }
usb_status_uuid_is_read_only() { [[ "${READ_ONLY}" == true ]]; }
backup_prepare_mount() { echo mount >>"${TEST_DIR}/operations"; BACKUP_ACTIVE_MOUNTPOINT=/mock/usb; return "${MOUNT_STATUS}"; }
backup_copy_generation_to_usb() { echo copy >>"${TEST_DIR}/operations"; return "${COPY_STATUS}"; }
backup_apply_retention() { return "${RETENTION_STATUS}"; }
backup_clear_usb_partials() { :; }
backup_finish_mount() { echo finish >>"${TEST_DIR}/operations"; return "${FINISH_STATUS}"; }
reset_run() {
    READ_STATUS=0; RESOLVE_STATUS=0; MOUNT_STATUS=0; COPY_STATUS=0
    RETENTION_STATUS=0; FINISH_STATUS=0; READ_ONLY=false; WRITE_FAIL=false
    BACKUP_USB_STATUS_PENDING=0; BACKUP_UUID=""; BACKUP_ACTIVE_MOUNTPOINT=""
    : >"${TEST_DIR}/states"; : >"${TEST_DIR}/operations"
}
check_result() {
    local name=$1 expected_state=$2 expected_result=$3 result=0
    backup_replicate_usb /mock/backup.tar.gz >"${TEST_DIR}/output" 2>&1 || result=$?
    [[ "${result}" == "${expected_result}" ]]
    [[ $(tail -n 1 "${TEST_DIR}/states") == *"|${expected_state}" ]]
    [[ ${BACKUP_USB_STATUS_PENDING} == 0 ]]
    printf 'PASS: %s\n' "${name}"
}
reset_run
check_result 'success recorded only after verified copy, retention and clean unmount' 'ok|none' 0
[[ $(cat "${TEST_DIR}/operations") == $'mount\ncopy\nfinish' ]]
reset_run; READ_STATUS=2
check_result 'optional unconfigured USB status' 'not_configured|none' 0
reset_run; READ_STATUS=1
check_result 'invalid USB configuration' 'error|invalid_config' 1
reset_run; RESOLVE_STATUS=2
check_result 'missing USB leaves local backup successful and reports absence' 'missing|missing' 0
reset_run; RESOLVE_STATUS=4
check_result 'unreadable USB metadata' 'unreadable|unreadable' 1
reset_run; RESOLVE_STATUS=7; READ_ONLY=true
check_result 'write-protected stick' 'read_only|read_only' 1
reset_run; RESOLVE_STATUS=8
check_result 'protected/unsafe storage topology' 'error|topology' 1
reset_run; MOUNT_STATUS=4
check_result 'USB mount failure' 'unreadable|mount' 1
reset_run
for spec in '4 error space' '5 error checksum' '6 unreadable unreadable' '1 error copy'; do
    read -r COPY_STATUS state reason <<<"${spec}"
    check_result "USB copy failure: ${reason}" "${state}|${reason}" 1
    reset_run
done
RETENTION_STATUS=1
check_result 'retention failure is not reported as OK' 'error|retention' 1
reset_run; FINISH_STATUS=1
check_result 'sync/unmount failure is not reported as OK' 'error|unmount' 1
reset_run; WRITE_FAIL=true
if backup_replicate_usb /mock/archive >"${TEST_DIR}/output" 2>&1; then exit 1; fi
[[ ! -s "${TEST_DIR}/operations" ]]
printf 'PASS: failed MOTD persistence stops USB step without claiming success\n'
reset_run
BACKUP_USB_STATUS_PENDING=1
BACKUP_UUID=ABCD-1234
# Empty runtime paths ensure this simulated interruption touches no media.
BACKUP_ACTIVE_MOUNTPOINT=""
if ( backup_cleanup 130 ); then exit 1; else [[ $? == 130 ]]; fi
[[ $(tail -n 1 "${TEST_DIR}/states") == 'ABCD-1234|error|interrupted' ]]
printf 'PASS: interrupted USB backup is persisted by cleanup trap\n'
