#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "${ROOT}/lib/common.sh"
source "${ROOT}/lib/storage.sh"
source "${ROOT}/lib/usb-status.sh"
TEST_DIR=$(mktemp -d)
trap 'rm -rf -- "${TEST_DIR}"' EXIT
# Production requires root-owned state; fixtures simulate root metadata only.
stat() { if [[ "$1 $2" == '-c %u' ]]; then echo 0; else command stat "$@"; fi; }
NOW=1800000000
BOOT_ID=11111111-1111-1111-1111-111111111111
date() { if [[ "${1:-}" == +%s ]]; then echo "${NOW}"; else command date "$@"; fi; }
usb_status_boot_id() { echo "${BOOT_ID}"; }
CONFIG=${TEST_DIR}/config
BOOT=${TEST_DIR}/boot
BACKUP=${TEST_DIR}/backup
storage_backup_state_content ABCD-1234 >"${CONFIG}"
chmod 0644 "${CONFIG}"
usb_status_write "${BACKUP}" ABCD-1234 ok none
[[ $(usb_status_read "${BACKUP}") == "ABCD-1234|ok|none|1800000000|1800000000|${BOOT_ID}" ]]
NOW=1800000100
usb_status_write "${BACKUP}" ABCD-1234 error checksum
[[ $(usb_status_read "${BACKUP}") == *'|error|checksum|1800000100|1800000000|'* ]]
usb_status_write "${BOOT}" ABCD-1234 detected none
usb_status_render "${CONFIG}" "${BOOT}" "${BACKUP}" >"${TEST_DIR}/output"
grep -q 'USB stick at boot: DETECTED' "${TEST_DIR}/output"
grep -q 'USB BACKUP FAILED - checksum' "${TEST_DIR}/output"
grep -q 'Last successful USB backup:' "${TEST_DIR}/output"
printf 'PASS: boot detection preserves previous backup error and last successful backup\n'
NOW=1800000200
usb_status_write "${BACKUP}" ABCD-1234 ok none
[[ $(usb_status_read "${BACKUP}") == *'|ok|none|1800000200|1800000200|'* ]]
printf 'PASS: only verified backup success resets error and advances last success\n'
usb_status_write "${BACKUP}" OTHER-1234 missing missing
[[ $(usb_status_read "${BACKUP}") == *'|missing|missing|1800000200|0|'* ]]
usb_status_render "${CONFIG}" "${BOOT}" "${BACKUP}" >"${TEST_DIR}/output"
grep -q 'Last USB backup attempt: NOT VERIFIED' "${TEST_DIR}/output"
printf 'PASS: another UUID cannot inherit an earlier medium success\n'
BOOT_ID=22222222-2222-2222-2222-222222222222
usb_status_render "${CONFIG}" "${BOOT}" "${BACKUP}" >"${TEST_DIR}/output"
grep -q 'no valid record for this boot' "${TEST_DIR}/output"
printf 'PASS: stale boot record cannot show detected on a subsequent boot\n'
NOW=1799999999
usb_status_render "${CONFIG}" "${BOOT}" "${BACKUP}" >"${TEST_DIR}/output"
grep -q 'Last USB backup attempt: NOT VERIFIED' "${TEST_DIR}/output"
NOW=1800000200
printf 'PASS: future timestamps fail closed\n'
# No state content is ever executed.
printf '$(touch %s/pwned)\n' "${TEST_DIR}" >"${BACKUP}"
usb_status_render "${CONFIG}" "${BOOT}" "${BACKUP}" >"${TEST_DIR}/output"
[[ ! -e "${TEST_DIR}/pwned" ]]
grep -q 'Last USB backup attempt: NOT VERIFIED' "${TEST_DIR}/output"
printf 'PASS: corrupt/untrusted state is not sourced and is displayed as unchecked\n'
ln -s "${CONFIG}" "${TEST_DIR}/symlink"
if usb_status_write "${TEST_DIR}/symlink" ABCD-1234 ok none; then exit 1; fi
chmod 0666 "${BACKUP}"
if usb_status_read "${BACKUP}"; then exit 1; fi
if usb_status_write "${BACKUP}" ABCD-1234 ok none; then exit 1; fi
chmod 0644 "${BACKUP}"
printf 'PASS: symlink and writable state files are rejected\n'

# Probe functions below simulate topology only; no real devices are touched.
TOPOLOGY_FAIL=false
LOOKUP=0
DEVICES=/dev/test1
PART_RO=0
DISK_RO=0
storage_collect_topology() { [[ "${TOPOLOGY_FAIL}" == false ]] || return 1; echo topology; }
storage_collect_system_mounts() { echo mounts; }
storage_protected_disks_from_mounts() { echo protected; }
storage_devices_for_uuid() { printf '%s\n' "${DEVICES}"; }
storage_resolve_physical_disks() { echo /dev/test; }
storage_inventory_node_field() { if [[ "$2" == /dev/test1 ]]; then echo "${PART_RO}"; else echo "${DISK_RO}"; fi; }
storage_lookup_configured_backup() { (( LOOKUP == 0 )) || return "${LOOKUP}"; printf '/dev/test1\n/dev/test\n'; }
check_probe() {
    local name=$1 expected=$2
    usb_status_probe_boot "${CONFIG}" "${BOOT}"
    [[ $(usb_status_read "${BOOT}") == "ABCD-1234|${expected}|"* ]]
    printf 'PASS: boot probe %s\n' "${name}"
}
check_probe detected detected
PART_RO=1; check_probe 'partition write protection' read_only; PART_RO=0
DISK_RO=1; check_probe 'disk write protection' read_only; DISK_RO=0
DEVICES=''; check_probe missing missing
DEVICES=$'/dev/test1\n/dev/duplicate'; check_probe 'duplicate UUID' error
DEVICES=/dev/test1
LOOKUP=4; check_probe 'unreadable filesystem' unreadable
LOOKUP=8; check_probe 'protected system device' error
LOOKUP=0
TOPOLOGY_FAIL=true; check_probe 'topology failure' error; TOPOLOGY_FAIL=false
printf 'invalid\n' >"${CONFIG}"
usb_status_probe_boot "${CONFIG}" "${BOOT}"
[[ $(usb_status_read "${BOOT}") == '-|error|invalid_config|'* ]]
printf 'PASS: invalid configuration is an error\n'
rm "${CONFIG}"
usb_status_probe_boot "${CONFIG}" "${BOOT}"
[[ $(usb_status_read "${BOOT}") == '-|not_configured|none|'* ]]
printf 'PASS: optional unconfigured USB is distinct from missing media\n'

# MOTD must not invoke a storage probe, mount, repair or write to a device.
storage_backup_state_content ABCD-1234 >"${CONFIG}"
chmod 0644 "${CONFIG}"
usb_status_write "${BOOT}" ABCD-1234 detected none
usb_status_write "${BACKUP}" ABCD-1234 ok none
storage_collect_topology() { echo 'UNEXPECTED PROBE' >&2; exit 88; }
lsblk() { exit 88; }; mount() { exit 88; }; fsck() { exit 88; }; dd() { exit 88; }
usb_status_render "${CONFIG}" "${BOOT}" "${BACKUP}" >"${TEST_DIR}/output"
grep -q 'Last USB backup attempt: OK' "${TEST_DIR}/output"
printf 'PASS: MOTD rendering performs no USB probes, mounts, writes or repair\n'
