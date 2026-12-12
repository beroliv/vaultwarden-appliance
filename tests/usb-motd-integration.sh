#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "$ROOT/lib/motd.sh"
TEST_DIR=$(mktemp -d)
trap 'rm -rf -- "$TEST_DIR"' EXIT
mkdir -m 0755 "$TEST_DIR/motd"
BACKUPS=$TEST_DIR/backups
TARGET=$TEST_DIR/motd/10-infra-status
stat() { if [[ "$1 $2" == '-c %u' ]]; then echo 0; else command stat "$@"; fi; }
cat >"$TARGET" <<'FIXTURE'
#!/bin/bash
# Raspberry Infrastructure Node
# ---------- system ----------
echo 'Reboot: not required'
# ---------- resources ----------
RAM="$(awk '/MemAvailable/ {print $2}' /proc/meminfo)"
echo "$RAM"
# ---------- services ----------
for svc in unattended-upgrades dyndns.timer syncthing@admin; do echo "$svc"; done
# ---------- docker ----------
EXPECTED_CONTAINERS=(prusa-monitor prusa-rtsp-live adguardhome wg-easy caddy vaultwarden)
echo "${EXPECTED_CONTAINERS[@]}"
# ---------- footer ----------
echo
FIXTURE
chmod 0755 "$TARGET"
cp -p "$TARGET" "$TEST_DIR/original"
usb_motd_integrate "$TARGET" "$BACKUPS"
awk '/^# BEGIN VAULTWARDEN APPLIANCE USB MOTD$/ {inside=1} !inside {print} /^# END VAULTWARDEN APPLIANCE USB MOTD$/ {inside=0}' "$TARGET" >"$TEST_DIR/stripped"
cmp -s "$TEST_DIR/original" "$TEST_DIR/stripped"
[[ $(stat -c '%a' "$TARGET") == 755 ]]
backup=$(find "$BACKUPS" -type f)
cmp -s "$TEST_DIR/original" "$backup"
printf 'PASS: normal integration inserts only USB block and backs up all existing live display code\n'
usb_motd_integrate "$TARGET" "$BACKUPS"
[[ $(find "$BACKUPS" -type f | wc -l) == 1 ]]
[[ $(grep -Fxc '# BEGIN VAULTWARDEN APPLIANCE USB MOTD' "$TARGET") == 1 ]]
printf 'PASS: installer reruns neither duplicate integration nor create redundant backups\n'
usb_motd_integrate "$TARGET" "$BACKUPS" remove
cmp -s "$TARGET" "$TEST_DIR/original"
printf 'PASS: uninstall removes only owned USB block and restores original content exactly\n'
usb_motd_integrate "$TARGET" "$BACKUPS" remove
printf 'PASS: removal is idempotent\n'
if usb_motd_integrate "$TEST_DIR/motd/absent" "$BACKUPS"; then exit 1; else [[ $? == 2 ]]; fi
printf 'PASS: hosts without infra use standalone fallback\n'
printf '#!/bin/bash\necho custom\n' >"$TEST_DIR/motd/custom"
chmod 0755 "$TEST_DIR/motd/custom"
if usb_motd_integrate "$TEST_DIR/motd/custom" "$BACKUPS"; then exit 1; else [[ $? == 2 ]]; fi
[[ $(cat "$TEST_DIR/motd/custom") == $'#!/bin/bash\necho custom' ]]
printf 'PASS: unrelated MOTD generator is preserved\n'
# Already compatible infra is not adopted or removed by the appliance.
usb_motd_legacy_block >"$TEST_DIR/block"
awk -v block="$TEST_DIR/block" '/^# ---------- docker ----------$/ {while ((getline line < block)>0) print line; close(block)} {print}' "$TEST_DIR/original" >"$TARGET"
chmod 0755 "$TARGET"
cp "$TARGET" "$TEST_DIR/legacy"
usb_motd_integrate "$TARGET" "$BACKUPS"
usb_motd_integrate "$TARGET" "$BACKUPS" remove
cmp -s "$TARGET" "$TEST_DIR/legacy"
printf 'PASS: independently installed compatible infra integration remains untouched\n'
cp -p "$TEST_DIR/original" "$TARGET"
printf '# ---------- docker ----------\n' >>"$TARGET"
cp "$TARGET" "$TEST_DIR/ambiguous"
if usb_motd_integrate "$TARGET" "$BACKUPS"; then exit 1; fi
cmp -s "$TARGET" "$TEST_DIR/ambiguous"
printf 'PASS: ambiguous Docker anchor fails without mutation\n'
rm "$TARGET"
ln -s "$TEST_DIR/original" "$TARGET"
if usb_motd_integrate "$TARGET" "$BACKUPS"; then exit 1; fi
printf 'PASS: symlink generator is refused\n'
rm "$TARGET"
cp -p "$TEST_DIR/original" "$TARGET"
printf 'echo "unterminated\n' >>"$TARGET"
cp "$TARGET" "$TEST_DIR/invalid"
if usb_motd_integrate "$TARGET" "$BACKUPS" >/dev/null 2>&1; then exit 1; fi
cmp -s "$TARGET" "$TEST_DIR/invalid"
printf 'PASS: invalid Bash is never installed\n'
cp -p "$TEST_DIR/original" "$TARGET"
usb_motd_integrate "$TARGET" "$BACKUPS"
sed -i 's/USB_STATUS_OUTPUT=/CUSTOM_USB_STATUS_OUTPUT=/' "$TARGET"
cp "$TARGET" "$TEST_DIR/modified"
if usb_motd_integrate "$TARGET" "$BACKUPS" remove; then exit 1; fi
cmp -s "$TARGET" "$TEST_DIR/modified"
printf 'PASS: modified owned fragment is preserved for diagnosis rather than blindly removed\n'
