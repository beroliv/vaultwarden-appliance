#!/usr/bin/env bash
# Vaultwarden Appliance cached USB status (never source persisted state).

usb_status_path_is_safe() {
    local path=$1 kind=$2 owner permissions
    [[ ! -L "${path}" ]] || return 1
    case "${kind}" in file) [[ -f "${path}" ]] ;; directory) [[ -d "${path}" ]] ;; *) return 1 ;; esac || return 1
    owner=$(stat -c '%u' -- "${path}") || return 1
    permissions=$(stat -c '%a' -- "${path}") || return 1
    [[ "${owner}" == 0 && "${permissions}" =~ ^[0-7]{3,4}$ ]] || return 1
    (( (8#${permissions} & 8#022) == 0 ))
}

usb_status_valid_state() {
    case "$1" in detected|read_only|missing|error|unreadable|unchecked|not_configured|checking|ok) return 0 ;; *) return 1 ;; esac
}

usb_status_valid_reason() {
    case "$1" in none|missing|read_only|invalid_config|topology|mount|space|checksum|unreadable|copy|retention|unmount|interrupted|local_backup|checking) return 0 ;; *) return 1 ;; esac
}

usb_status_read() {
    local path=$1 uuid state reason checked success boot_id size
    local -a lines=()
    usb_status_path_is_safe "${path}" file || return 1
    size=$(stat -c '%s' -- "${path}") || return 1
    (( size <= 2048 )) || return 1
    mapfile -t lines < "${path}" || return 1
    (( ${#lines[@]} == 7 )) || return 1
    [[ "${lines[0]}" == '# Vaultwarden Appliance USB status' &&
       "${lines[1]}" == uuid=* && "${lines[2]}" == state=* &&
       "${lines[3]}" == reason=* && "${lines[4]}" == checked=* &&
       "${lines[5]}" == success=* && "${lines[6]}" == boot_id=* ]] || return 1
    uuid=${lines[1]#uuid=}; state=${lines[2]#state=}; reason=${lines[3]#reason=}
    checked=${lines[4]#checked=}; success=${lines[5]#success=}; boot_id=${lines[6]#boot_id=}
    [[ "${uuid}" == - ]] || storage_valid_filesystem_uuid "${uuid}" || return 1
    usb_status_valid_state "${state}" && usb_status_valid_reason "${reason}" || return 1
    [[ "${checked}" =~ ^[1-9][0-9]{0,10}$ && "${success}" =~ ^(0|[1-9][0-9]{0,10})$ &&
       "${boot_id}" =~ ^[0-9a-f-]{36}$ ]] || return 1
    (( success <= checked )) || return 1
    [[ "${state}" != ok || "${success}" == "${checked}" ]] || return 1
    printf '%s|%s|%s|%s|%s|%s\n' "${uuid}" "${state}" "${reason}" "${checked}" "${success}" "${boot_id}"
}

usb_status_boot_id() {
    local boot_id
    boot_id=$(cat /proc/sys/kernel/random/boot_id) || return 1
    [[ "${boot_id}" =~ ^[0-9a-f-]{36}$ ]] || return 1
    printf '%s\n' "${boot_id}"
}

usb_status_write() (
    local path=$1 uuid=$2 state=$3 reason=$4
    local directory temporary previous previous_uuid previous_state previous_reason previous_time success=0 previous_boot now boot_id
    directory=${path%/*}
    usb_status_path_is_safe "${directory}" directory || return 1
    if [[ -e "${path}" || -L "${path}" ]]; then
        usb_status_path_is_safe "${path}" file || return 1
    fi
    [[ "${uuid}" == - ]] || storage_valid_filesystem_uuid "${uuid}" || return 1
    usb_status_valid_state "${state}" && usb_status_valid_reason "${reason}" || return 1
    now=$(date +%s) || return 1
    boot_id=$(usb_status_boot_id) || return 1
    # Preserve last success only for the same medium; boot has its own file.
    if previous=$(usb_status_read "${path}"); then
        IFS='|' read -r previous_uuid previous_state previous_reason previous_time success previous_boot <<<"${previous}"
        [[ "${previous_uuid}" == "${uuid}" ]] || success=0
    fi
    (( success <= now )) || success=0
    [[ "${state}" != ok ]] || success=${now}
    umask 077
    temporary=$(mktemp "${directory}/.usb-status.XXXXXXXX") || return 1
    trap 'rm -f -- "${temporary}"' EXIT
    printf '%s\nuuid=%s\nstate=%s\nreason=%s\nchecked=%s\nsuccess=%s\nboot_id=%s\n' \
        '# Vaultwarden Appliance USB status' "${uuid}" "${state}" "${reason}" "${now}" "${success}" "${boot_id}" >"${temporary}" || return 1
    chmod 0644 "${temporary}" || return 1
    sync -f "${temporary}" || return 1
    mv -fT -- "${temporary}" "${path}" || return 1
    sync -f "${directory}"
)

usb_status_uuid_is_read_only() {
    local topology=$1 uuid=$2 devices device disks disk ro
    devices=$(storage_devices_for_uuid "${topology}" "${uuid}") || return 2
    [[ -n "${devices}" && "${devices}" != *$'\n'* ]] || return 2
    device=${devices}
    ro=$(storage_inventory_node_field "${topology}" "${device}" read_only) || return 2
    [[ "${ro}" != 1 ]] || return 0
    disks=$(storage_resolve_physical_disks "${topology}" "${device}") || return 2
    [[ -n "${disks}" && "${disks}" != *$'\n'* ]] || return 2
    disk=${disks}
    ro=$(storage_inventory_node_field "${topology}" "${disk}" read_only) || return 2
    [[ "${ro}" == 1 ]]
}

usb_status_probe_boot() {
    local config=$1 output=$2 state uuid topology mounts protected devices device disk lookup result ro
    local -a matches=()
    if [[ ! -e "${config}" && ! -L "${config}" ]]; then
        usb_status_write "${output}" - not_configured none
        return
    fi
    if ! usb_status_path_is_safe "${config}" file || ! state=$(storage_read_backup_state "${config}"); then
        usb_status_write "${output}" - error invalid_config
        return
    fi
    uuid=${state%%|*}
    if ! topology=$(storage_collect_topology) ||
       ! mounts=$(storage_collect_system_mounts "${topology}") ||
       ! protected=$(storage_protected_disks_from_mounts "${topology}" "${mounts}") ||
       ! devices=$(storage_devices_for_uuid "${topology}" "${uuid}"); then
        usb_status_write "${output}" "${uuid}" error topology
        return
    fi
    [[ -z "${devices}" ]] || mapfile -t matches <<<"${devices}"
    if (( ${#matches[@]} == 0 )); then
        usb_status_write "${output}" "${uuid}" missing missing
        return
    fi
    if (( ${#matches[@]} != 1 )); then
        usb_status_write "${output}" "${uuid}" error topology
        return
    fi
    device=${matches[0]}
    if usb_status_uuid_is_read_only "${topology}" "${uuid}"; then
        usb_status_write "${output}" "${uuid}" read_only read_only
        return
    fi
    if lookup=$(storage_lookup_configured_backup "${topology}" "${protected}" "${uuid}" VWBACKUP); then
        # Lookup validates physical identity and excludes protected system media.
        device=${lookup%%$'\n'*}; disk=${lookup#*$'\n'}
        ro=$(storage_inventory_node_field "${topology}" "${disk}" read_only) || ro=unknown
        [[ "${ro}" == 0 ]] || { usb_status_write "${output}" "${uuid}" error topology; return; }
        usb_status_write "${output}" "${uuid}" detected none
    else
        result=$?
        case "${result}" in
            2) usb_status_write "${output}" "${uuid}" missing missing ;;
            4|5|6) usb_status_write "${output}" "${uuid}" unreadable unreadable ;;
            *) usb_status_write "${output}" "${uuid}" error topology ;;
        esac
    fi
}

usb_status_text() {
    case "$1" in
        detected) printf 'ERKANNT (keine Schreibpruefung)' ;;
        ok) printf 'OK' ;;
        read_only) printf 'FEHLER - schreibgeschuetzt' ;;
        missing) printf 'NICHT ERKANNT / nicht eingesteckt' ;;
        unreadable) printf 'UNLESBAR' ;;
        not_configured) printf 'NICHT KONFIGURIERT' ;;
        checking) printf 'UNGEPRUEFT - Backup nicht abgeschlossen' ;;
        unchecked) printf 'UNGEPRUEFT' ;;
        error)
            case "${2:-none}" in
                space) printf 'FEHLER - Speicherplatz reicht nicht' ;;
                checksum) printf 'FEHLER - Pruefsumme stimmt nicht' ;;
                unmount) printf 'FEHLER - Synchronisieren/Aushaengen fehlgeschlagen' ;;
                interrupted) printf 'FEHLER - Backup unterbrochen' ;;
                local_backup) printf 'UNGEPRUEFT - lokales Backup fehlgeschlagen' ;;
                invalid_config) printf 'FEHLER - Konfiguration ungueltig' ;;
                topology) printf 'FEHLER - Medium nicht eindeutig/sicher erkennbar' ;;
                copy) printf 'FEHLER - Schreiben/Kopieren fehlgeschlagen' ;;
                retention) printf 'FEHLER - USB-Backup-Aufbewahrung fehlgeschlagen' ;;
                *) printf 'FEHLER' ;;
            esac ;;
    esac
}

usb_status_time() {
    if [[ "$1" == 0 ]]; then printf 'noch keines'; else date -d "@$1" '+%d.%m.%Y %H:%M %Z'; fi
}

usb_status_render() {
    local config=$1 boot_file=$2 backup_file=$3 state uuid record record_uuid status reason checked success boot_id current_boot now
    # Login display reads ONLY local configuration/cache files and the boot ID.
    if [[ ! -e "${config}" && ! -L "${config}" ]]; then
        printf '\nUSB-Backup: NICHT KONFIGURIERT\n'
        return 0
    fi
    if ! usb_status_path_is_safe "${config}" file || ! state=$(storage_read_backup_state "${config}"); then
        printf '\nUSB-Backup: FEHLER - Konfiguration unlesbar/ungueltig\n'
        return 0
    fi
    uuid=${state%%|*}
    current_boot=$(usb_status_boot_id) || current_boot=unknown
    now=$(date +%s)
    printf '\nUSB-Stick beim Boot: '
    if record=$(usb_status_read "${boot_file}"); then
        IFS='|' read -r record_uuid status reason checked success boot_id <<<"${record}"
    else
        record_uuid=unknown; boot_id=unknown; checked=0
    fi
    if [[ "${record_uuid}" == "${uuid}" && "${boot_id}" == "${current_boot}" ]] && (( checked <= now )); then
        usb_status_text "${status}" "${reason}"
        printf ' - %s\n' "$(usb_status_time "${checked}")"
    else
        printf 'UNGEPRUEFT (kein gueltiger Status fuer diesen Boot)\n'
    fi
    printf 'Letztes USB-Backup: '
    if record=$(usb_status_read "${backup_file}"); then
        IFS='|' read -r record_uuid status reason checked success boot_id <<<"${record}"
    else
        record_uuid=unknown; checked=0; success=0
    fi
    if [[ "${record_uuid}" == "${uuid}" ]] && (( checked <= now )); then
        usb_status_text "${status}" "${reason}"
        printf ' - %s\n' "$(usb_status_time "${checked}")"
        printf 'Letztes erfolgreiches USB-Backup: %s\n' "$(usb_status_time "${success}")"
    else
        printf 'UNGEPRUEFT\n'
        printf 'Letztes erfolgreiches USB-Backup: unbekannt\n'
    fi
}

usb_status_short_text() {
    case "$1" in
        detected) printf 'erkannt' ;;
        ok) printf 'OK' ;;
        read_only) printf 'schreibgeschuetzt' ;;
        missing) printf 'nicht erkannt' ;;
        unreadable) printf 'unlesbar' ;;
        not_configured) printf 'nicht konfiguriert' ;;
        checking) printf 'nicht abgeschlossen' ;;
        unchecked) printf 'ungeprueft' ;;
        error)
            case "${2:-none}" in
                space) printf 'Speicher voll' ;;
                checksum) printf 'Pruefsummenfehler' ;;
                unmount) printf 'Aushaengefehler' ;;
                interrupted) printf 'abgebrochen' ;;
                local_backup) printf 'lokales Backup fehlt' ;;
                invalid_config) printf 'Konfigurationsfehler' ;;
                topology) printf 'Erkennungsfehler' ;;
                copy) printf 'Kopierfehler' ;;
                retention) printf 'Aufbewahrungsfehler' ;;
                *) printf 'FEHLER' ;;
            esac ;;
    esac
}

usb_status_render_compact() {
    local config=$1 boot_file=$2 backup_file=$3
    local config_state uuid=- record record_uuid state reason checked success boot_id current_boot now
    local boot_state=unchecked boot_reason=none boot_time=0 backup_state=unchecked backup_reason=none backup_time=0 last_success=0
    local red=$'\033[1;31m' green=$'\033[32m' yellow=$'\033[33m' dim=$'\033[2m' reset=$'\033[0m' color
    if [[ -n "${NO_COLOR:-}" || "${TERM:-}" == dumb ]]; then red=""; green=""; yellow=""; dim=""; reset=""; fi
    now=$(date +%s)
    current_boot=$(usb_status_boot_id) || current_boot=unknown
    if [[ ! -e "${config}" && ! -L "${config}" ]]; then
        boot_state=not_configured
    elif ! usb_status_path_is_safe "${config}" file || ! config_state=$(storage_read_backup_state "${config}"); then
        boot_state=error; boot_reason=invalid_config
    else
        uuid=${config_state%%|*}
        if record=$(usb_status_read "${boot_file}"); then
            IFS='|' read -r record_uuid state reason checked success boot_id <<<"${record}"
            if [[ "${record_uuid}" == "${uuid}" && "${boot_id}" == "${current_boot}" ]] && (( checked <= now )); then
                boot_state=${state}; boot_reason=${reason}; boot_time=${checked}
            fi
        fi
        if record=$(usb_status_read "${backup_file}"); then
            IFS='|' read -r record_uuid state reason checked success boot_id <<<"${record}"
            if [[ "${record_uuid}" == "${uuid}" ]] && (( checked <= now )); then
                backup_state=${state}; backup_reason=${reason}; backup_time=${checked}; last_success=${success}
            fi
        fi
    fi
    printf '%sUSB-Backup%s\n' "${red}" "${reset}"
    for record in boot backup; do
        if [[ "${record}" == boot ]]; then
            state=${boot_state}; reason=${boot_reason}; checked=${boot_time}
            printf '  Stick:  '
        else
            state=${backup_state}; reason=${backup_reason}; checked=${backup_time}
            printf '  Backup: '
        fi
        case "${state}" in ok) color=${green} ;; error|unreadable|read_only) color=${red} ;; *) color=${yellow} ;; esac
        printf '%s%s%s' "${color}" "$(usb_status_short_text "${state}" "${reason}")" "${reset}"
        if (( checked > 0 )); then printf ' %s| %s%s' "${dim}" "$(date -d "@${checked}" '+%d.%m. %H:%M')" "${reset}"; fi
        printf '\n'
    done
    printf '  Erfolg: %s' "${dim}"
    if (( last_success > 0 )); then date -d "@${last_success}" '+%d.%m. %H:%M' | tr -d '\n'; else printf 'unbekannt'; fi
    printf '%s\n' "${reset}"
}
