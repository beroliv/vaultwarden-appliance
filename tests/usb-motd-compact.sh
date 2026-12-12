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
usb_status_write "${BOOT}" ABCD-1234 detected none
usb_status_write "${BACKUP}" ABCD-1234 ok none
TERM=xterm NO_COLOR='' usb_status_render_compact "${CONFIG}" "${BOOT}" "${BACKUP}" >"${TEST_DIR}/colored"
[[ $(wc -l <"${TEST_DIR}/colored") == 4 ]]
grep -Fq $'\033[1;31mUSB-Backup\033[0m' "${TEST_DIR}/colored"
grep -Fq $'\033[32mOK\033[0m' "${TEST_DIR}/colored"
grep -Fq $'\033[33merkannt\033[0m' "${TEST_DIR}/colored"
printf 'PASS: compact block has four lines, red title, green OK and yellow detection\n'
NO_COLOR=1 usb_status_render_compact "${CONFIG}" "${BOOT}" "${BACKUP}" >"${TEST_DIR}/plain"
! grep -Fq $'\033' "${TEST_DIR}/plain"
awk 'length($0)>48 {exit 1}' "${TEST_DIR}/plain"
printf 'PASS: plain display is compact and contains no ANSI escapes\n'
usb_status_write "${BACKUP}" ABCD-1234 error checksum
TERM=xterm NO_COLOR='' usb_status_render_compact "${CONFIG}" "${BOOT}" "${BACKUP}" >"${TEST_DIR}/colored"
grep -Fq $'\033[1;31mPruefsummenfehler' "${TEST_DIR}/colored"
grep -q 'Erfolg:' "${TEST_DIR}/colored"
printf 'PASS: failure is red and keeps a separate last-success row\n'
BOOT_ID=22222222-2222-2222-2222-222222222222
NO_COLOR=1 usb_status_render_compact "${CONFIG}" "${BOOT}" "${BACKUP}" >"${TEST_DIR}/plain"
grep -q 'Stick:  ungeprueft' "${TEST_DIR}/plain"
grep -q 'Backup: Pruefsummenfehler' "${TEST_DIR}/plain"
printf 'PASS: compact rendering retains boot freshness and backup-error semantics\n'
# Rewrite fixed installation paths in the wrapper only for this filesystem fixture.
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
printf 'PASS: standalone uses compact mode; integrated infra suppresses duplicate output\n'
chmod 0644 "${TEST_DIR}/infra"
[[ $(sh "${TEST_DIR}/wrapper") == helper:compact ]]
printf 'PASS: non-executable infra script cannot hide the standalone status\n'
chmod 0755 "${TEST_DIR}/infra"
printf '#!/bin/sh\nexit 1\n' >"${TEST_DIR}/helper"
NO_COLOR=1 sh "${TEST_DIR}/wrapper" >"${TEST_DIR}/fallback"
! grep -Fq $'\033' "${TEST_DIR}/fallback"
grep -q 'Status nicht verfuegbar' "${TEST_DIR}/fallback"
printf 'PASS: failed integrated renderer leaves a visible unavailable-status warning\n'
storage_collect_topology() { exit 88; }; lsblk() { exit 88; }; mount() { exit 88; }
NO_COLOR=1 usb_status_render_compact "${CONFIG}" "${BOOT}" "${BACKUP}" >"${TEST_DIR}/plain"
printf 'PASS: compact login display does not probe or mount USB\n'
