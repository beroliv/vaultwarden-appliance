#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "${ROOT}/lib/common.sh"
source "${ROOT}/lib/storage.sh"
source "${ROOT}/lib/usb-status.sh"
TEST_DIR=$(mktemp -d)
trap 'rm -rf -- "${TEST_DIR}"' EXIT
stat() { if [[ "$1 $2" == '-c %u' ]]; then echo 0; else command stat "$@"; fi; }
BOOT_ID=11111111-1111-1111-1111-111111111111
usb_status_boot_id() { echo "${BOOT_ID}"; }
NOW=1800000000
date() { if [[ "${1:-}" == +%s ]]; then echo "${NOW}"; else command date "$@"; fi; }
CONFIG=${TEST_DIR}/config
BOOT=${TEST_DIR}/boot
BACKUP=${TEST_DIR}/backup
storage_backup_state_content ABCD-1234 >"${CONFIG}"
chmod 0644 "${CONFIG}"

# Parse device metadata without mounting or accessing device contents.
[[ $(usb_status_presence_from_inventory ABCD-1234 '/dev/sdb1 ABCD-1234 0 exfat VWBACKUP') == detected ]]
[[ $(usb_status_presence_from_inventory ABCD-1234 '/dev/sdc1 OTHER-UUID 0 exfat VWBACKUP') == missing ]]
[[ $(usb_status_presence_from_inventory ABCD-1234 '/dev/sdb1 ABCD-1234 1 exfat VWBACKUP') == read_only ]]
[[ $(usb_status_presence_from_inventory ABCD-1234 '/dev/sdb1 ABCD-1234 0 ext4 VWBACKUP') == unreadable ]]
[[ $(usb_status_presence_from_inventory ABCD-1234 $'/dev/sdb1 ABCD-1234 0 exfat VWBACKUP\n/dev/sdc1 ABCD-1234 0 exfat VWBACKUP') == ambiguous ]]
printf 'PASS: live metadata parser detects presence, absence, read-only, unreadable and duplicate UUIDs\n'
PROBE_STATUS=0
timeout() { echo "$*" >"${TEST_DIR}/probe"; (( PROBE_STATUS == 0 )) || return "${PROBE_STATUS}"; echo '/dev/sdb1 ABCD-1234 0 exfat VWBACKUP'; }
[[ $(usb_status_live_presence ABCD-1234) == detected ]]
grep -Fxq -- '--kill-after=1 2 lsblk --paths --noheadings --raw --output NAME,UUID,RO,FSTYPE,LABEL' "${TEST_DIR}/probe"
PROBE_STATUS=124
[[ $(usb_status_live_presence ABCD-1234) == unknown ]]
PROBE_STATUS=1
[[ $(usb_status_live_presence ABCD-1234) == unknown ]]
unset -f timeout
printf 'PASS: metadata query is bounded; timeout/command errors never pretend absence or health\n'

# Exercise the real CLI too: mocks cannot detect incompatible lsblk options.
# This UUID is deliberately outside the inventory; no device contents are read.
REAL_INVENTORY=$(command timeout --kill-after=1 2 lsblk --paths --noheadings --raw \
    --output NAME,UUID,RO,FSTYPE,LABEL)
ABSENT_UUID=00000000-0000-0000-0000-000000000000
while [[ "$REAL_INVENTORY" == *"$ABSENT_UUID"* ]]; do ABSENT_UUID="${ABSENT_UUID}0"; done
[[ $(usb_status_live_presence "$ABSENT_UUID") == missing ]]
printf 'PASS: real lsblk accepts the production options and an absent UUID is missing\n'

LIVE=detected
usb_status_live_presence() { echo "${LIVE}"; }
usb_status_write "${BOOT}" ABCD-1234 detected none
usb_status_write "${BACKUP}" ABCD-1234 ok none
SUCCESS_TIME=${NOW}
TERM=xterm NO_COLOR='' usb_status_render_compact "${CONFIG}" "${BOOT}" "${BACKUP}" >"${TEST_DIR}/colored"
[[ $(wc -l <"${TEST_DIR}/colored") == 4 ]]
grep -Fq $'\033[1;31mUSB Backup\033[0m' "${TEST_DIR}/colored"
grep -Fq $'\033[32mUSB STICK DETECTED\033[0m' "${TEST_DIR}/colored"
grep -q 'Last backup:' "${TEST_DIR}/colored"
printf 'PASS: English compact block has four lines and distinguishes detection from backup success\n'
NO_COLOR=1 usb_status_render_compact "${CONFIG}" "${BOOT}" "${BACKUP}" >"${TEST_DIR}/plain"
! grep -Fq $'\033' "${TEST_DIR}/plain"
awk 'length($0)>54 {exit 1}' "${TEST_DIR}/plain"
printf 'PASS: plain English display remains compact without ANSI escapes\n'
NOW=1800000100
usb_status_write "${BOOT}" ABCD-1234 detected none
SEEN_TIME=${NOW}
NOW=1800000160
usb_status_write "${BACKUP}" ABCD-1234 missing missing
LIVE=missing
TERM=xterm NO_COLOR='' usb_status_render_compact "${CONFIG}" "${BOOT}" "${BACKUP}" >"${TEST_DIR}/colored"
grep -Fq $'\033[1;31mUSB STICK NOT FOUND\033[0m' "${TEST_DIR}/colored"
grep -Fq "$(date -d "@${SEEN_TIME}" '+%d.%m. %H:%M') (saved)" "${TEST_DIR}/colored"
grep -Fq "$(date -d "@${SUCCESS_TIME}" '+%d.%m. %H:%M')" "${TEST_DIR}/colored"
printf 'PASS: Nova regression: older detection cannot mask missing stick; saved history remains\n'
# A subsequent boot without the stick retains the previous positive observation.
NOW=1800000200
usb_status_write "${BOOT}" ABCD-1234 missing missing
[[ $(usb_status_read "${BOOT}") == *"|${SEEN_TIME}|"* ]]
NO_COLOR=1 usb_status_render_compact "${CONFIG}" "${BOOT}" "${BACKUP}" >"${TEST_DIR}/plain"
grep -q 'USB STICK NOT FOUND' "${TEST_DIR}/plain"
printf 'PASS: last-seen boot history survives an absent-stick boot\n'
LIVE=detected
TERM=xterm NO_COLOR='' usb_status_render_compact "${CONFIG}" "${BOOT}" "${BACKUP}" >"${TEST_DIR}/colored"
grep -Fq $'\033[32mUSB STICK DETECTED\033[0m' "${TEST_DIR}/colored"
grep -Fq $'\033[1;31mlast attempt: FAILED\033[0m' "${TEST_DIR}/colored"
[[ $(wc -l <"${TEST_DIR}/colored") == 4 ]]
printf 'PASS: Nova reconnection shows live detection separately from retained failed backup attempt\n'
for LIVE in read_only unreadable ambiguous unknown; do
    TERM=xterm NO_COLOR='' usb_status_render_compact "${CONFIG}" "${BOOT}" "${BACKUP}" >"${TEST_DIR}/colored"
    grep -Fq $'\033[1;31mUSB ' "${TEST_DIR}/colored"
    ! grep -q 'USB STICK DETECTED' "${TEST_DIR}/colored"
done
printf 'PASS: failed/uncertain live checks are visibly red, without reporting detected\n'
# A completed successful backup clears the historical failure, not presence.
LIVE=detected
usb_status_write "${BACKUP}" ABCD-1234 checking checking
NO_COLOR=1 usb_status_render_compact "${CONFIG}" "${BOOT}" "${BACKUP}" >"${TEST_DIR}/plain"
grep -q 'USB STICK DETECTED' "${TEST_DIR}/plain"
grep -q 'last attempt: INCOMPLETE' "${TEST_DIR}/plain"
usb_status_write "${BACKUP}" ABCD-1234 ok none
NO_COLOR=1 usb_status_render_compact "${CONFIG}" "${BOOT}" "${BACKUP}" >"${TEST_DIR}/plain"
grep -q 'USB STICK DETECTED' "${TEST_DIR}/plain"
! grep -q 'last attempt:' "${TEST_DIR}/plain"
grep -q "Last backup: $(date -d "@${NOW}" '+%d.%m. %H:%M')" "${TEST_DIR}/plain"
printf 'PASS: incomplete backup stays separate; verified success clears the old failure\n'
# Display queries must never mount/write USB or change cached history.
sha256sum "${CONFIG}" "${BOOT}" "${BACKUP}" >"${TEST_DIR}/before"
mount() { exit 88; }; fsck() { exit 88; }; dd() { exit 88; }; usb_status_write() { exit 88; }
NO_COLOR=1 usb_status_render_compact "${CONFIG}" "${BOOT}" "${BACKUP}" >"${TEST_DIR}/plain"
sha256sum "${CONFIG}" "${BOOT}" "${BACKUP}" >"${TEST_DIR}/after"
cmp -s "${TEST_DIR}/before" "${TEST_DIR}/after"
printf 'PASS: live MOTD does not mount, repair, write media or alter cached history\n'

# Rewrite installation paths in the wrapper only for this filesystem fixture.
python3 - "${ROOT}/libexec/usb-motd" "${TEST_DIR}" <<'PY'
from pathlib import Path
import sys
root=Path(sys.argv[2])
source=Path(sys.argv[1]).read_text().replace('/etc/update-motd.d/10-infra-status', str(root/'infra'))
source=source.replace('/usr/local/libexec/vaultwarden-appliance-usb-status', str(root/'helper'))
(root/'wrapper').write_text(source)
(root/'helper').write_text('#!/bin/sh\nprintf "helper:%s\\n" "$1"\n')
(root/'helper').chmod(0o755)
PY
[[ $(sh "${TEST_DIR}/wrapper") == helper:compact ]]
printf '#!/bin/sh\n# infra: vaultwarden-usb-column-v1\n' >"${TEST_DIR}/infra"
chmod 0755 "${TEST_DIR}/infra"
[[ -z $(sh "${TEST_DIR}/wrapper") ]]
printf 'PASS: integrated MOTD suppresses duplicate output with cached-only self-check\n'
chmod 0644 "${TEST_DIR}/infra"
[[ $(sh "${TEST_DIR}/wrapper") == helper:compact ]]
printf 'PASS: non-executable infra cannot suppress standalone display\n'
chmod 0755 "${TEST_DIR}/infra"
printf '#!/bin/sh\nexit 1\n' >"${TEST_DIR}/helper"
NO_COLOR=1 sh "${TEST_DIR}/wrapper" >"${TEST_DIR}/fallback"
! grep -Fq $'\033' "${TEST_DIR}/fallback"
grep -q 'STATUS UNAVAILABLE' "${TEST_DIR}/fallback"
printf 'PASS: failed integrated helper shows an English unavailable-status warning\n'
