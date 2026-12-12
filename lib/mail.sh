#!/usr/bin/env bash
# Vaultwarden Appliance optional mail installer

install_mail_notifications() {
    local source target name marker='# Vaultwarden Appliance optional mail'
    section "Optional email notifications"
    # Mail is optional. Dependency/import/setup failures never undo an installation.
    if ! command_exists python3; then
        if ! (DEBIAN_FRONTEND=noninteractive apt-get update &&
              DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends python3 ca-certificates); then
            warn "Optional email support unavailable; installation continues without email."
            return 0
        fi
    fi
    for name in mail-check.service mail-check.timer mail-monthly.service mail-monthly.timer; do
        source="${SCRIPT_DIR}/systemd/vaultwarden-appliance-${name}"
        target="/etc/systemd/system/vaultwarden-appliance-${name}"
        [[ -f "${source}" && ! -L "${source}" ]] && grep -Fxq "${marker}" "${source}" || {
            warn "Mail unit source missing or unsafe; email setup skipped."; return 0;
        }
        if [[ -e "${target}" || -L "${target}" ]]; then
            usb_status_path_is_safe "${target}" file && grep -Fxq "${marker}" "${target}" || {
                warn "Mail unit target is not appliance-managed; email setup skipped."; return 0;
            }
        fi
    done
    source="${SCRIPT_DIR}/libexec/mail"
    target=/usr/local/libexec/vaultwarden-appliance-mail
    [[ -f "${source}" && ! -L "${source}" ]] && grep -Fxq "${marker}" "${source}" || {
        warn "Mail helper source missing or unsafe; email setup skipped."; return 0;
    }
    if [[ -e "${target}" || -L "${target}" ]]; then
        usb_status_path_is_safe "${target}" file && grep -Fxq "${marker}" "${target}" || {
            warn "Mail helper target is not appliance-managed; email setup skipped."; return 0;
        }
    fi
    if ! install -m 0755 "${source}" "${target}"; then
        warn "Mail helper installation failed; installation continues without email."; return 0
    fi
    for name in mail-check.service mail-check.timer mail-monthly.service mail-monthly.timer; do
        if ! install -m 0644 "${SCRIPT_DIR}/systemd/vaultwarden-appliance-${name}" \
                "/etc/systemd/system/vaultwarden-appliance-${name}"; then
            warn "Mail timer installation failed; check optional email setup."; return 0
        fi
    done
    # The source medium is only accessed here, never by periodic monitoring or MOTD.
    if ! timeout 90 "${target}" install; then
        warn "Recovery email import failed; existing mail settings were preserved."
    fi
    if ! systemctl daemon-reload ||
       ! systemctl enable --now vaultwarden-appliance-mail-check.timer vaultwarden-appliance-mail-monthly.timer; then
        warn "Optional mail timers could not be enabled; appliance installation continues."
        return 0
    fi
    "${target}" status || warn "Mail configuration could not be checked."
    info "Email checks: every 15 minutes; monthly report: first day at 09:00 local time."
    info "Preview: sudo vwctl mail preview | Test delivery: sudo vwctl mail test"
}
