# Vaultwarden Appliance

**English** | [Deutsch](README.de.md)

Host Vaultwarden yourself with **Caddy for HTTPS**, a **management menu**
and optional **email alerts**. For Raspberry Pi and Debian-based systems
on your local network.

- **Vaultwarden:** password management using the official Vaultwarden and Caddy container images.
- **Menu:** manage status, updates, backups, restore and certificates through `vwctl`.
- **Email:** problem alerts, recovery notifications and a monthly status report.
- **Backups:** daily local backups, with optional copies to a USB stick.

## Installation

Requires Debian or Raspberry Pi OS, ARM64 or x86-64, at least 2 GiB of free
storage, sudo access and an available TCP port 443.

```bash
curl -fsSL https://raw.githubusercontent.com/beroliv/vaultwarden-appliance/main/bootstrap.sh | sudo bash
```

Choose `vaultwarden.local` through mDNS or a name from your local DNS,
such as `vault.lan`. For a DNS name, create the corresponding DNS record
yourself. Local DNS is recommended for VPN access.

Caddy provides HTTPS using a local certificate authority. Download its public
certificate from `https://<your-hostname>/ca.crt` and trust it on your devices.
**First compare its SHA-256 fingerprint with `vwctl cert info` over a trusted
SSH connection.**

The appliance is intended for LAN/VPN use. Public internet access is not configured.

## Management

```bash
vwctl
```

The menu covers status, start/stop, container updates, backups, restore,
USB management, certificates and email functions. You do not need to memorize
the individual commands. Run `vwctl help` when you need them.

Run the same curl command again to update the appliance scripts. Existing data
and the Caddy CA are preserved. Install container updates separately through
the menu.

## Email alerts and monthly report

Store your SMTP credentials on the recovery stick at:

```text
secrets/vaultwarden-mail.conf
```

A [complete example layout](examples/recovery-stick/) with an unfilled GMX mail
template is included. See [recovery-stick structure](docs/RECOVERY-STICK.md).
The stick must be labeled `INFRA-RECOVERY` or the earlier `NOVA-RECOVERY`.

- **Stick with complete settings:** the installer imports them automatically.
- **File missing:** it creates an unfilled template on the stick.
- **No stick or incomplete settings:** installation continues without email.
  Existing local email settings are preserved.

Keep credentials readable only by root (`secrets/`: `0700`, file: `0600`)
and protect the stick. SMTP delivery uses verified TLS.

Problems are checked every 15 minutes. New problems and their resolution
trigger notifications; unchanged problems do not generate repeated emails.

The monthly report arrives on the **first day at 09:00 local time**. It starts
with any required actions, followed by installed versions and available updates,
required reboot indication, services and HTTPS reachability, storage space,
and the last verified local and USB backup successes with current errors.

Report preview and test delivery are available in the menu, or directly:

```bash
sudo vwctl mail preview
sudo vwctl mail test
```

## Backups

Backups run daily at **02:30 local time** into `/opt/vaultwarden/backups`.
The newest **7 local** and optionally **30 USB backups** are retained.
The backup stick labeled `VWBACKUP` is separate from the recovery stick used
for credentials. Setup and restore are available through the menu.

Backups contain sensitive vault data and CA keys and are not encrypted.
Keep independent, protected copies.

## Further information

- [Detailed operations and recovery guide](docs/OPERATIONS.md)
- [Technical specification](SPECIFICATION.md)
- [Latest releases](https://github.com/beroliv/vaultwarden-appliance/releases/latest)
