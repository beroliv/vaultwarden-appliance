#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "${ROOT}/lib/common.sh"
source "${ROOT}/lib/storage.sh"
source "${ROOT}/lib/usb-status.sh"
source "${ROOT}/lib/motd.sh"
TEST_DIR=$(mktemp -d)
trap 'rm -rf -- "${TEST_DIR}"' EXIT
# Exercise the real installer function against redirected temporary targets.
eval "$(awk '/^install_usb_status\(\) \{/ {found=1} /^install_appliance_version\(\)/ {exit} found {print}' "${ROOT}/install.sh")"
USB_STATUS_SOURCE=${ROOT}/libexec/usb-status
USB_MOTD_SOURCE=${ROOT}/libexec/usb-motd
USB_STATUS_UNIT_SOURCE=${ROOT}/systemd/vaultwarden-appliance-usb-status.service
USB_STATUS_TARGET=${TEST_DIR}/helpers/usb-status
USB_MOTD_DIRECTORY=${TEST_DIR}/motd
USB_MOTD_TARGET=${USB_MOTD_DIRECTORY}/60-vaultwarden-usb
USB_MOTD_BACKUP_DIRECTORY=${TEST_DIR}/motd-backups
USB_STATUS_UNIT_FILE=${TEST_DIR}/units/usb-status.service
USB_STATUS_UNIT=vaultwarden-appliance-usb-status.service
mkdir -m 0755 "${TEST_DIR}/helpers" "${TEST_DIR}/units" "${USB_MOTD_DIRECTORY}"
printf 'Existing login message\n' >"${USB_MOTD_DIRECTORY}/10-existing"
stat() { if [[ "$1 $2" == '-c %u' ]]; then echo 0; else command stat "$@"; fi; }
section() { :; }; ok() { :; }; info() { :; }; error() { echo "$*" >&2; }
FAIL_ENABLE=false
systemctl() { echo "$*" >>"${TEST_DIR}/systemctl"; [[ "${FAIL_ENABLE}" == false || "$1" != enable ]]; }
timeout() {
    [[ "$*" == "30 ${USB_STATUS_TARGET} boot" ]]
    echo boot >>"${TEST_DIR}/initializations"
}
install_usb_status
[[ -x "${USB_STATUS_TARGET}" && -x "${USB_MOTD_TARGET}" && -f "${USB_STATUS_UNIT_FILE}" ]]
[[ $(cat "${USB_MOTD_DIRECTORY}/10-existing") == 'Existing login message' ]]
grep -Fxq 'enable vaultwarden-appliance-usb-status.service' "${TEST_DIR}/systemctl"
printf 'PASS: fresh install adds only owned MOTD/helper/boot-unit files\n'
install_usb_status
[[ $(wc -l <"${TEST_DIR}/initializations") == 2 ]]
[[ $(cat "${USB_MOTD_DIRECTORY}/10-existing") == 'Existing login message' ]]
printf 'PASS: rerun is idempotent and preserves existing MOTD content\n'
cat >"${USB_MOTD_DIRECTORY}/10-infra-status" <<'INFRA'
#!/bin/bash
# Raspberry Infrastructure Node
echo 'Reboot: not required'
# ---------- docker ----------
echo 'Docker: keep existing details'
INFRA
chmod 0755 "${USB_MOTD_DIRECTORY}/10-infra-status"
cp "${USB_MOTD_DIRECTORY}/10-infra-status" "${TEST_DIR}/original-infra"
install_usb_status
grep -Fxq '# BEGIN VAULTWARDEN APPLIANCE USB MOTD' "${USB_MOTD_DIRECTORY}/10-infra-status"
awk '/^# BEGIN VAULTWARDEN APPLIANCE USB MOTD$/ {inside=1} !inside {print} /^# END VAULTWARDEN APPLIANCE USB MOTD$/ {inside=0}' "${USB_MOTD_DIRECTORY}/10-infra-status" >"${TEST_DIR}/infra-without-usb"
cmp -s "${TEST_DIR}/original-infra" "${TEST_DIR}/infra-without-usb"
install_usb_status
[[ $(grep -Fxc '# BEGIN VAULTWARDEN APPLIANCE USB MOTD' "${USB_MOTD_DIRECTORY}/10-infra-status") == 1 ]]
printf 'PASS: normal installer automatically integrates USB before Docker and preserves live infra code\n'
printf 'Foreign content\n' >"${USB_MOTD_TARGET}"
if install_usb_status >/dev/null 2>&1; then exit 1; fi
[[ $(cat "${USB_MOTD_TARGET}") == 'Foreign content' ]]
printf 'PASS: installer refuses foreign MOTD target without overwriting it\n'
rm "${USB_MOTD_TARGET}"
ln -s "${USB_MOTD_DIRECTORY}/10-existing" "${USB_MOTD_TARGET}"
if install_usb_status >/dev/null 2>&1; then exit 1; fi
[[ $(cat "${USB_MOTD_DIRECTORY}/10-existing") == 'Existing login message' ]]
printf 'PASS: installer refuses symlink targets\n'
rm "${USB_MOTD_TARGET}"
install_usb_status
FAIL_ENABLE=true
before=$(wc -l <"${TEST_DIR}/initializations")
if install_usb_status >/dev/null 2>&1; then exit 1; fi
[[ $(wc -l <"${TEST_DIR}/initializations") == "${before}" ]]
printf 'PASS: unit enable failure aborts before initial probe\n'
FAIL_ENABLE=false

# Source the existing uninstaller, replacing systemctl with a state simulation.
source "${ROOT}/remove.sh"
UNIT_ACTIVE=1
UNIT_ENABLED=1
remove_unit_active_state() { [[ "$1" == "${USB_STATUS_UNIT}" && ${UNIT_ACTIVE} == 1 ]]; }
remove_unit_enabled_state() { [[ "$1" == "${USB_STATUS_UNIT}" && ${UNIT_ENABLED} == 1 ]]; }
remove_systemctl() {
    echo "$*" >>"${TEST_DIR}/remove-systemctl"
    case "$1" in disable) UNIT_ENABLED=0 ;; stop) UNIT_ACTIVE=0 ;; esac
}
remove_stop_disable_unit "${USB_STATUS_UNIT}" 'USB status'
[[ ${UNIT_ACTIVE} == 0 && ${UNIT_ENABLED} == 0 ]]
grep -Fxq "stop ${USB_STATUS_UNIT}" "${TEST_DIR}/remove-systemctl"
printf 'PASS: uninstaller stops and disables its boot unit\n'
remove_owned_file "${TEST_DIR}/helpers/usb-status" '# Vaultwarden Appliance USB status helper'
remove_owned_file "${TEST_DIR}/motd/60-vaultwarden-usb" '# Vaultwarden Appliance USB MOTD'
remove_owned_file "${TEST_DIR}/units/usb-status.service" '# Vaultwarden Appliance USB boot status'
[[ -f "${TEST_DIR}/motd/10-existing" ]]
printf 'PASS: uninstaller removes owned files while retaining other MOTD entries\n'
printf 'Foreign content\n' >"${TEST_DIR}/motd/60-vaultwarden-usb"
if remove_owned_file "${TEST_DIR}/motd/60-vaultwarden-usb" '# Vaultwarden Appliance USB MOTD'; then exit 1; fi
[[ -f "${TEST_DIR}/motd/60-vaultwarden-usb" ]]
printf 'PASS: uninstaller refuses foreign replacement files\n'
printf '%s\n' "${INSTALLED_FILES[@]}" | grep -Fq '/etc/update-motd.d/60-vaultwarden-usb|'
printf '%s\n' "${INSTALLED_LIBRARIES[@]}" | grep -Fq '/usb-status.sh|'
printf '%s\n' "${SYSTEMD_UNITS[@]}" | grep -Fq 'vaultwarden-appliance-usb-status.service|'
! grep -Eq '^On(Calendar|BootSec|UnitActiveSec)=' "${USB_STATUS_UNIT_SOURCE}"
printf 'PASS: lifecycle lists include all new artifacts; no periodic timer is installed\n'
