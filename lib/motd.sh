#!/usr/bin/env bash
# Vaultwarden Appliance MOTD integration

# Keep the v1 fragment byte-identical for safe migration/removal. Its historical
# cached-only comment is retained; current live/cache policy belongs to the helper.
usb_motd_legacy_block() {
    cat <<'MOTD'
# ---------- USB backup ----------
# infra: vaultwarden-usb-column-v1
# Compatibility marker retained for installed appliance MOTD wrappers.
# The optional helper reads cached status only; no USB probing at login.
USB_STATUS_HELPER=/usr/local/libexec/vaultwarden-appliance-usb-status
if [ -x "$USB_STATUS_HELPER" ]; then
  USB_STATUS_OUTPUT="$("$USB_STATUS_HELPER" compact 2>/dev/null)" || USB_STATUS_OUTPUT=""
  if [ -n "$USB_STATUS_OUTPUT" ]; then
    printf '\n%s\n' "$USB_STATUS_OUTPUT"
  fi
fi

MOTD
}

usb_motd_block() {
    printf '# BEGIN VAULTWARDEN APPLIANCE USB MOTD\n' || return 1
    usb_motd_legacy_block || return 1
    printf '# END VAULTWARDEN APPLIANCE USB MOTD\n'
}

usb_motd_path_safe() {
    local path=$1 kind=$2 owner permissions
    [[ ! -L "$path" ]] || return 1
    case "$kind" in file) [[ -f "$path" ]] ;; directory) [[ -d "$path" ]] ;; *) return 1 ;; esac || return 1
    owner=$(stat -c '%u' -- "$path") || return 1
    permissions=$(stat -c '%a' -- "$path") || return 1
    [[ "$owner" == 0 && "$permissions" =~ ^[0-7]{3,4}$ ]] || return 1
    (( (8#$permissions & 8#022) == 0 ))
}

# install: 0 integrated/already integrated, 2 absent/unrecognized (use fallback).
# remove: remove only our exact marked fragment; leave the infra generator.
usb_motd_integrate() (
    local target=$1 backup_directory=$2 action=${3:-install}
    local begin='# BEGIN VAULTWARDEN APPLIANCE USB MOTD' end='# END VAULTWARDEN APPLIANCE USB MOTD'
    local anchor='# ---------- docker ----------' heading='# ---------- USB backup ----------'
    local marker='# infra: vaultwarden-usb-column-v1'
    local block='' temporary='' backup='' owned=false
    trap 'rm -f -- "$block" "$temporary"' EXIT
    [[ "$action" == install || "$action" == remove ]] || return 1
    if [[ ! -e "$target" && ! -L "$target" ]]; then
        [[ "$action" != install ]] || return 2
        return 0
    fi
    usb_motd_path_safe "${target%/*}" directory && usb_motd_path_safe "$target" file || return 1
    if [[ "$action" == install ]]; then
        [[ -x "$target" ]] && grep -Fq 'Raspberry Infrastructure Node' "$target" || return 2
        [[ $(grep -Fxc -- "$anchor" "$target") == 1 ]] || return 1
    elif ! grep -Fq -- "$begin" "$target" && ! grep -Fq -- "$end" "$target"; then
        return 0
    fi
    if [[ ! -e "$backup_directory" && ! -L "$backup_directory" ]]; then
        install -d -m 0700 "$backup_directory" || return 1
    fi
    usb_motd_path_safe "$backup_directory" directory || return 1
    block=$(mktemp "$backup_directory/.usb-block.XXXXXXXX") || return 1
    temporary=$(mktemp "${target%/*}/.10-infra-status.XXXXXXXX") || return 1
    usb_motd_block >"$block" || return 1
    if grep -Fq -- "$begin" "$target" || grep -Fq -- "$end" "$target"; then
        [[ $(grep -Fxc -- "$begin" "$target") == 1 && $(grep -Fxc -- "$end" "$target") == 1 ]] || return 1
        awk -v begin="$begin" -v end="$end" '$0 == begin {inside=1} inside {print} $0 == end {inside=0}' "$target" >"$temporary" || return 1
        cmp -s -- "$block" "$temporary" || return 1
        owned=true
        if [[ "$action" == install ]]; then
            # Ensure our intact block is still immediately before Docker.
            awk -v begin="$begin" -v anchor="$anchor" '$0 == begin {inside=1} $0 == anchor {inside=0} inside {print}' "$target" >"$temporary" || return 1
            cmp -s -- "$block" "$temporary" || return 1
            return 0
        fi
    elif grep -Fq -- "$marker" "$target"; then
        # Already supported by infra itself: retain that independently owned block.
        [[ $(grep -Fxc -- "$marker" "$target") == 1 && $(grep -Fxc -- "$heading" "$target") == 1 ]] || return 1
        usb_motd_legacy_block >"$block" || return 1
        awk -v heading="$heading" -v anchor="$anchor" '$0 == heading {inside=1} $0 == anchor {inside=0} inside {print}' "$target" >"$temporary" || return 1
        cmp -s -- "$block" "$temporary" || return 1
        return 0
    elif grep -Fq -- "$heading" "$target"; then
        return 1
    fi
    backup=$(mktemp "$backup_directory/10-infra-status.XXXXXXXX") || return 1
    cp -p -- "$target" "$backup" || return 1
    cp -p -- "$backup" "$temporary" || return 1
    if [[ "$owned" == true && "$action" == remove ]]; then
        awk -v begin="$begin" -v end="$end" '$0 == begin {inside=1} !inside {print} $0 == end {inside=0}' "$backup" >"$temporary" || return 1
    else
        awk -v anchor="$anchor" -v block_file="$block" '
            $0 == anchor {while ((getline line < block_file) > 0) print line; close(block_file)}
            {print}
        ' "$backup" >"$temporary" || return 1
    fi
    bash -n "$temporary" || return 1
    cmp -s -- "$target" "$backup" && [[ ! -L "$target" ]] || return 1
    mv -fT -- "$temporary" "$target" || return 1
    printf 'USB MOTD integration %s; original backed up to %s\n' "$action" "$backup"
)
