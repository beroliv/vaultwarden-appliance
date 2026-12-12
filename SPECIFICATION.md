# Vaultwarden Appliance - Technical Specification

## 1. Purpose and implementation status

Vaultwarden Appliance deploys and operates a LAN-only Vaultwarden service on a
supported Debian-based Linux system. It combines upstream Vaultwarden, Caddy,
Docker, Docker Compose, and Avahi rather than modifying those projects.

The implemented appliance includes installation, local HTTPS, selectable mDNS
or existing local-DNS access, `vwctl` lifecycle management, verified local-first
backups, optional USB replication, automatic retention, restore, and complete
local removal.

Restore is implemented for the appliance's schema-1 backup format and validated
through a real appliance-backup restore on the Atlas reference Raspberry Pi. A
complete disaster-recovery exercise starting from a freshly flashed SD card
remains pending and MUST NOT be claimed as validated for release 1.1.0.

## 2. Supported platform

The installer MUST support:

- Linux;
- Debian, Raspberry Pi OS, or a distribution whose `ID_LIKE` includes Debian;
- ARM64/aarch64 and x86-64/amd64;
- Docker Engine with Docker Compose v2 as `docker compose`;
- a LAN IPv4 address where one can be detected from the default route or a
  suitable non-container interface.

The reference platform is 64-bit Raspberry Pi OS on ARM64. At least 2048 MiB of
free space is required at installation time.

Root privileges are required for installation and every mutating management
operation. Internet access is required for initial source, package, and
container-image downloads. LAN clients require working mDNS support for the
default `.local` name or access to the administrator's selected local DNS
server.

## 3. Scope and exclusions

The appliance MUST remain LAN-only. It MUST NOT automatically configure:

- public Internet exposure or router port forwarding;
- public certificates, ACME, or Let's Encrypt;
- public, dynamic, or third-party DNS;
- router, DHCP-reservation, static-IP, gateway, or interface configuration;
- VPN services;
- Synology, NAS, SMB, NFS, cloud, S3, or other managed backup targets;
- automatic client certificate installation;
- telemetry or proprietary service accounts.

TCP port 80 MUST NOT be published or required. Caddy is the only LAN-facing
container and publishes only TCP port 443. Vaultwarden MUST NOT publish a host
port.

Administrators may inspect and extend the standard Compose and Caddy
configuration at their own responsibility. The appliance MUST fail closed when
it cannot positively identify state that it would modify.

## 4. Filesystem and installed paths

The appliance runtime root is fixed at:

```text
/opt/vaultwarden
```

The bootstrap-managed source checkout is separate and fixed at:

```text
/opt/vaultwarden-appliance-src
```

The runtime layout includes:

```text
/opt/vaultwarden/
  .vaultwarden-appliance
  .appliance-version
  .access
  .backup-device                  # after setup, adoption, or successful USB restore
  docker-compose.yml
  docker-compose.override.yml
  docker-compose.vwctl.yml
  Caddyfile
  backups/
  certs/caddy-root-ca.crt
  data/vaultwarden/
  data/caddy/data/
  data/caddy/config/
```

The non-secret marker MUST contain exactly:

```text
Vaultwarden Appliance
```

Installed management files include:

```text
/usr/local/bin/vwctl
/usr/local/lib/vaultwarden-appliance/*.sh
/usr/local/libexec/vaultwarden-appliance-usb-setup
/usr/local/libexec/vaultwarden-appliance-backup
/usr/local/libexec/vaultwarden-appliance-restore
/usr/local/libexec/vaultwarden-appliance-mdns
/etc/default/vaultwarden-appliance-mdns
/etc/systemd/system/vaultwarden-appliance-mdns.service
/etc/systemd/system/vaultwarden-appliance-backup.service
/etc/systemd/system/vaultwarden-appliance-backup.timer
```

## 5. Source bootstrap

`bootstrap.sh` is a small source-acquisition wrapper. It is not the appliance
installer and MUST NOT duplicate deployment logic from `install.sh`.

The supported convenient invocation is:

```bash
curl -fsSL https://raw.githubusercontent.com/beroliv/vaultwarden-appliance/main/bootstrap.sh | sudo bash
```

The bootstrap MUST:

1. require root;
2. validate a supported Debian-based operating system and CPU architecture
   consistently with `install.sh`;
3. install Git only if it is missing and install the normal CA certificate
   bundle only when required for the HTTPS checkout;
4. verify HTTPS access to the `main` branch of
   `https://github.com/beroliv/vaultwarden-appliance.git`;
5. create a root-owned, non-world-writable checkout at
   `/opt/vaultwarden-appliance-src`;
6. obtain the complete repository rather than downloading individual files;
7. validate all files and directories required by `install.sh`; and
8. change to the checkout and invoke `bash ./install.sh`.

The bootstrap MUST work from standard input and MUST NOT depend on `$0` or the
bootstrap file being executable or locally present. Git errors MUST remain
visible. Cryptographic release-signature verification is not implemented.

For a new checkout, cloning SHOULD use a root-owned temporary directory below
`/opt` and move the complete checkout into place only after Git succeeds. A
partial clone MUST NOT be mistaken for a valid installed source checkout.

For an existing source path, the bootstrap MUST require all of the following:

- a real directory rather than a symbolic link;
- a standalone Git checkout whose top level is exactly the configured source
  path;
- the exact expected HTTPS `origin` URL;
- branch `main` rather than a detached or different branch;
- a clean tracked and untracked working tree;
- root ownership and no world-writable paths.

Only then may it update with `git pull --ff-only` or equivalent fast-forward-only
semantics. It MUST NOT reset, clean, overwrite, or silently discard local
changes. An unknown existing path MUST be left untouched.

The bootstrap MAY be run again for an existing appliance. After a safe source
update it reruns `install.sh`; it does not call `vwctl update`. Installer reruns
preserve runtime data as specified below.

## 6. Manual source installation and source updates

The supported auditable installation path is:

```bash
sudo apt update
sudo apt install -y git

git clone https://github.com/beroliv/vaultwarden-appliance.git
cd vaultwarden-appliance
sudo ./install.sh
```

A complete checkout is mandatory because `install.sh` consumes `lib/`,
`libexec/`, `systemd/`, `VERSION`, `vwctl`, `mdns-publisher`, and helper files.
Downloading `install.sh` alone is unsupported.

The bootstrap checkout can be updated manually with:

```bash
cd /opt/vaultwarden-appliance-src
sudo git pull --ff-only origin main
sudo ./install.sh
```

Source updates change appliance installer and management scripts. They are
distinct from `sudo vwctl update`, which changes configured Vaultwarden and
Caddy container images. Neither path MUST invoke the other implicitly.

## 7. Installer behavior

`install.sh` is the only full installer. Before significant changes it MUST
check:

- root privileges and the global appliance operation lock;
- operating system and architecture;
- required basic commands;
- at least 2048 MiB available space;
- Docker, Docker Compose v2, and Docker daemon availability;
- availability or appliance ownership of TCP port 443;
- the `/opt/vaultwarden` ownership marker;
- a practical LAN IPv4 address;
- required source helpers and systemd unit files.

If Docker is working, the installer MUST reuse it without reinstalling or
changing daemon configuration. If Docker is missing, it asks with Yes as the
default and installs Docker Engine and Compose v2 from Docker's official Debian
repository. Docker Compose v1 is unsupported.

When invoked through `sudo`, the installer validates `SUDO_USER` and `SUDO_UID`.
It may offer to add that existing non-root user to the standard `docker` group.
It MUST explain that membership grants effective root-level Docker control and
requires a new login session or reboot. Rootless Docker is not configured.

The installer installs missing Avahi and storage prerequisites only where the
implemented feature requires them. It MUST NOT make unrelated system changes.

### 7.1 Existing appliance reruns

An existing `/opt/vaultwarden` is normally recognized only when the exact
regular `.vaultwarden-appliance` marker exists. The sole unmarked fresh-install
exception is a Caddy PKI preseed consisting exclusively of the regular,
non-symlink directory hierarchy ending at
`data/caddy/data/caddy/pki/authorities/local/` and exactly the four regular,
non-symlink files `root.crt`, `root.key`, `intermediate.crt`, and
`intermediate.key` there. All four files MUST be present and no other entry may
exist below `/opt/vaultwarden`. Every other unmarked or unsafe directory MUST be
left untouched and MUST NOT be adopted.

The exact preseed MUST be revalidated before initialization. The installer
MUST preserve its files in their final persistent Caddy location, create the
remaining fresh appliance structure and marker around them, and start no Caddy
container before that initialization. Existing Vaultwarden data is never an
eligible preseed and MUST continue to fail closed without a valid marker.

Marked installations are reconciled idempotently. Safe missing project files,
runtime directories, systemd units, managed overrides, and containers may be
recreated. Existing Vaultwarden data, Caddy persistent data and root CA, local
backups and USB state MUST NOT be overwritten or deleted. The default
`/opt/vaultwarden/Caddyfile` MUST be created only when absent; an existing
regular Caddyfile MUST retain all original bytes, with only the targeted
CA-download route insertion described in section 16 permitted on installer
reruns. Restore still preserves the installed Caddyfile unchanged.

Every interactive rerun MUST ask for the access mode before the hostname. It
MUST offer the current mode as the mode default and, when that mode is retained,
the current valid hostname as the hostname default. Unchanged answers are
idempotent; changed answers reconcile only the access-related configuration.

## 8. Docker and network architecture

The Compose project uses:

```text
containers: vaultwarden, caddy
network:    vaultwarden-appliance
```

Both containers use official upstream images and `restart: unless-stopped`.
Vaultwarden persists `/data` below `/opt/vaultwarden/data/vaultwarden` and joins
the internal appliance network without any host port binding.

Caddy persists `/data` and `/config` below `/opt/vaultwarden/data/caddy`, joins
the same Docker network, and binds only `443:443/tcp` on the host. Caddy reaches
Vaultwarden by the service name `vaultwarden`, never by a hard-coded container
IP address. The Caddy admin API is not exposed to the LAN.

## 9. Local HTTPS and name resolution

The default is `https://vaultwarden.local` through mDNS. An administrator may
instead select an existing local DNS server and a valid non-`.local` name such
as `vault.lan` or `vault.home.arpa`.

mDNS is intended for local-LAN multicast name resolution. Normal routed VPN
configurations such as WireGuard generally do not carry that multicast/name
resolution automatically. External/local DNS is therefore the recommended mode
for VPN access, with the chosen DNS server reachable and usable by VPN clients.
The appliance does not configure VPN or DNS infrastructure.

The authoritative runtime access configuration is `/opt/vaultwarden/.access`:

```text
mode=mdns
hostname=vaultwarden.local
```

The only valid modes are `mdns` and `dns`. The file MUST be root-owned,
non-world-writable, atomically written, and strictly parsed without `source` or
`eval`; duplicate, unknown, or malformed keys MUST be rejected. mDNS requires a
`.local` suffix and DNS mode rejects it. IP addresses, URLs, ports, paths,
whitespace, shell syntax, and malformed DNS labels MUST be rejected.

Caddy's generated configuration is equivalent to:

```caddy
{
    auto_https disable_redirects
}

https://vaultwarden.local {
    tls internal
    reverse_proxy vaultwarden:80
}
```

The selected hostname replaces `vaultwarden.local` in DNS mode. `tls internal`
MUST be used. Public ACME issuers MUST NOT be configured. Caddy's persistent
data MUST survive hostname and container changes so its internal root CA remains
stable.

Every interactive installer run explains and asks for the mode first, then asks
for a hostname valid for that mode. Fresh defaults are mDNS with
`vaultwarden.local`; the external-DNS hostname default is `vault.lan`. When
switching modes, a hostname from the old mode MUST NOT become the new mode's
default. In mDNS mode the installer detects remote advertisements, rejects
duplicate ownership, and may propose a conflict-free alternative. It publishes
an explicit hostname-to-LAN-IPv4 mapping through the appliance systemd service
and `avahi-publish-address -R --no-fail`. The publisher declares readiness only
after `avahi-resolve-host-name -4` resolves exclusively to that IPv4 address.

In DNS mode the installer removes/disables only the appliance-owned publisher,
preserves Avahi and its packages, prints the required DNS record, and warns
without aborting when the record is not ready. It MUST NOT configure any DNS
server. Switching back to mDNS reinstalls or re-enables the same publisher
architecture.

The Linux hostname and Avahi global hostname MUST remain unchanged. The
appliance MUST NOT change router, DNS, DHCP, interface, gateway, static-IP,
system-hostname, or client hosts-file configuration.

## 10. Vaultwarden defaults

Fresh installations use:

```text
Account registration: enabled
Admin panel:          not configured
Admin token:          not configured
DOMAIN:               https://<selected-hostname>
```

The external `DOMAIN` and signup state are appliance-managed in
`docker-compose.vwctl.yml`. Changing these settings may recreate the
Vaultwarden container but MUST preserve its bind-mounted data.

## 11. Management interface

The installer copies `vwctl` to `/usr/local/bin/vwctl`. Read-only commands may
run without root when the caller can access Docker. Mutating commands require
root. A direct non-root CLI invocation prints the corresponding `sudo vwctl ...`
instruction rather than elevating itself.

Running `vwctl` without arguments opens a terminal/SSH-friendly interactive
menu. The menu is a UI over the same command functions used by direct commands.
It MUST NOT bypass root checks, safety validation, or confirmations, and it MUST
remain unprivileged. When a user selects a mutating operation, the menu invokes
only that operation through the normal system `sudo` command using the resolved
`vwctl` program path and direct argv arguments. It MUST NOT use a shell command
string, handle passwords, alter sudo policy, or invoke another argument-free
menu. Sudo failure or cancellation reports that the operation was not performed
and returns to the menu. Invalid choices loop, `0` returns or exits, and EOF
exits cleanly. Direct commands remain the automation interface.

Implemented commands are:

```text
vwctl
vwctl help
vwctl status
vwctl logs [vaultwarden|caddy]
sudo vwctl start
sudo vwctl stop
vwctl update check
sudo vwctl update
sudo vwctl restart
vwctl version
vwctl signup status
sudo vwctl signup on|off
vwctl cert info
sudo vwctl cert export
vwctl usb status
sudo vwctl usb adopt
sudo vwctl usb setup
vwctl backup status
sudo vwctl backup check
sudo vwctl backup
sudo vwctl restore
```

Restore is also available from the interactive menu. The menu displays the
same workflow through a single-operation sudo child while preserving the exact
restore confirmation and all restore safety checks.

### 11.1 Global operation lock

The installer, uninstaller, and every mutating `vwctl` operation use a
non-blocking root-owned lock at:

```text
/run/lock/vaultwarden-appliance.lock
```

Concurrent mutation MUST fail clearly rather than wait. Read-only commands do
not acquire the lock.

### 11.2 Status

`vwctl status` reports the selected access mode, URL, applicable mDNS or DNS
resolution, current IPv4, containers, network, images, signup, and public root
CA state.

### 11.3 Lifecycle operations

`start` starts existing containers without unnecessary recreation, starts mDNS
when configured, and verifies the endpoint. `stop` stops the configured mDNS
publisher when applicable and both containers without removing containers, the
network, data, or Caddy CA. Avahi remains running.
`restart` recreates only the appliance containers using existing bind mounts and
verifies the result.

`logs` prints the last 100 lines for both services or one selected service and
does not follow indefinitely.

### 11.4 Hostname and access-mode changes

Hostname and access-mode changes are performed only by rerunning the installer
with `sudo ./install.sh` or through the normal bootstrap/source installer
rerun. The installer shows the current mode and hostname as defaults and safely
reconciles a changed choice while preserving Vaultwarden data and Caddy's
persistent internal CA. `vwctl` does not provide a separate access-change
command.

## 12. Updates

`vwctl update check` is read-only. It compares the running container image's
config digest with `config.digest` from the remote platform-specific manifest
using Docker Buildx. Repository digests, manifest digests and multi-architecture
index digests MUST NOT be compared with config digests. A Docker `.Image`/`.Id`
value MUST NOT be assumed to identify a config: the classic image store uses a
config digest, while the containerd store can use an index or manifest digest.
The local image descriptor identifies this distinction. When an older API omits
it, Docker's storage backend metadata is checked; errors or unknown types fail
the check. For containerd, `ImageManifestDescriptor` identifies the exact
platform manifest used to create the container. Its config digest is resolved
using only immutable registry metadata. A missing container descriptor or an
unavailable historical manifest results in unknown, never an assumed update.
The running container descriptor OS, architecture and variant (or classic image
metadata) determine the platform, rather than the CLI host or a moved local tag.
ARM64 with no variant and ARM64/v8 are equivalent. Docker inspect templates
MUST handle an absent optional JSON `variant` key using `index`, since direct
field access fails in the CLI's strict raw-JSON template fallback.
The selected manifest is addressed by digest for subsequent metadata requests
so a moving tag cannot mix registry states. Changes only to another platform,
attestations or index/manifest metadata do not indicate a changed image config.

Missing or ambiguous platform metadata, unsupported manifest formats and
local/Docker/network/registry errors MUST produce an undetermined status and a
nonzero exit code, never an update or up-to-date result. Missing Buildx also
fails the check. The check does not pull images or layers, change containers,
update Debian, or prune Docker, and requires no additional packages.

Per-image update-check status lines MUST append the installed application
version as `Ver. <version>`, read through the container's existing version
command. This is display-only: a missing/stopped container or failed/unrecognized
version command yields `Ver. unknown` and MUST NOT affect the digest comparison
or its status. No image download or remote version lookup is needed.

After a successful interactive menu check with available updates, the menu
MUST offer installation in the same context. Enter or any answer other than
`y`/`Y` returns to the menu without changes. Acceptance invokes the existing
privileged `update` command, retaining sudo handling and its backup reminder and
confirmation. Failed/undetermined checks and up-to-date results MUST NOT offer
installation. The direct `vwctl update check` command remains read-only.

`sudo vwctl update` displays:

```text
Make sure you have a current backup.

Kein Backup, keine Gnade.
No backup, no mercy.

Continue? [y/N]
```

Only `y` or `Y` continues. The command pulls only configured Vaultwarden and
Caddy images and applies them with Docker Compose. Existing bind-mounted data,
access state, backups, and Caddy CA remain. It does not update appliance source,
operating-system packages, or remove images.

Source/bootstrap updates and container updates MUST remain separate and MUST
never invoke each other automatically.

### Manual Docker image cleanup

Menu item 16 delegates to `sudo vwctl cleanup` through the existing privilege
handling. `vwctl cleanup check` is read-only. Both display `docker system df
--verbose`: this is a full inventory, including retained resources, not an exact
prune dry run. An inventory error MUST abort before confirmation or deletion.
Applying cleanup MUST require root, the appliance operation lock and affirmative
`y`/`Y` confirmation from the terminal.

After confirmation, cleanup runs only `docker image prune --all --force`.
Docker determines unused images and prints deleted images and reclaimed space.
`--force` suppresses the redundant Docker prompt; it MUST NOT be used to remove
referenced images manually. All containers, including stopped Prusa and
appliance services, MUST remain, and Docker protects their referenced images.
Unreferenced tagged images and unused images from other projects may be removed,
including newly pulled images without a container. The preview MUST explain this
scope. Volumes, networks, build cache, bind-mounted data and backups MUST NOT be
removed. No system/container/volume/network/builder prune or individual resource
removal is permitted. Cleanup MUST NOT run automatically after updates or
installer reruns. Prune failures return nonzero without claiming completion;
Docker may have made partial progress before a failure.

## 13. Certificates

Caddy's persistent internal public root certificate is exported to:

```text
/opt/vaultwarden/certs/caddy-root-ca.crt
```

The exported file is public and readable for transfer to clients. Private CA
keys remain only in Caddy's persistent data and MUST NOT be exported by
certificate operations.

`vwctl cert info` validates and reports the public root and live HTTPS leaf
certificate without reading private keys. `sudo vwctl cert export` atomically
refreshes only the public certificate, validates it as X.509 when OpenSSL is
available, and verifies it byte-for-byte against Caddy's persistent public root.

Each client must explicitly trust the public root CA before Caddy's server
certificate is trusted.

## 14. Block-device discovery

`vwctl usb status` is read-only. It uses `lsblk`, `findmnt`, and Linux block
topology to identify every physical disk backing `/`, `/boot`, and
`/boot/firmware`. Partition and supported device-mapper/LVM parentage MUST be
followed conservatively to all physical backing disks.

System-disk protection is transport-independent. A protected SD, USB, SATA,
NVMe, or other physical disk MUST never be offered. If complete backing
topology cannot be established, including unsupported multi-device layouts,
discovery MUST fail closed.

Candidates MUST be writable, non-zero-size, real whole physical disks.
Partitions, loop, RAM, zram, optical, device-mapper, and other virtual or
composition devices MUST not be selectable. Missing or unknown `TRAN` metadata
MUST NOT by itself exclude a real physical disk.

Discovery reports available device path, vendor/model, serial, size, transport,
removable state, partitions, filesystems, and mounts. It MUST NOT assume stable
names such as `/dev/sda`. When no medium is configured, it distinguishes safe
existing `VWBACKUP` filesystems that can be adopted from disks that would need
destructive setup. The root-owned mode-0644 `.backup-device` state remains
readable by unprivileged status commands and MUST NOT be group- or world-writable.

### 14.1 Non-destructive adoption

`sudo vwctl usb adopt` uses the global operation lock and a fresh inventory. It
accepts only writable exFAT partition filesystems labeled `VWBACKUP` with a
valid UUID, one supported real physical backing disk, and no protected system
backing. Virtual, composite, ambiguous, duplicate-UUID, wrong-label, and
wrong-filesystem candidates are excluded. Multiple safe media require explicit
numbered selection; a single safe candidate still requires `y` or `Y`
confirmation.

Adoption does not mount or write to the filesystem and contains no partition,
format, wipe, repair, or backup-content operation. After revalidating the same
device, topology, and UUID, it atomically creates `.backup-device` with only the
filesystem UUID and `VWBACKUP` label. Existing configured state is never
silently replaced.

## 15. USB backup-media setup

`sudo vwctl usb setup` uses the global lock and accepts only a numbered entry
from the freshly generated safe candidate list. It records device path,
major/minor number, exact size, resolved non-virtual sysfs path, and available
serial/model/transport identity.

Topology and identity are rescanned before confirmation, after confirmation,
after unmounting, and immediately before filesystem creation. Disappearance,
device-path reuse, identity mismatch, new protected status, unsupported child
layout, or uncertain topology MUST abort without selecting another disk.

The command displays selected device identity and mount state. It proceeds only
after the exact, case-sensitive confirmation:

```text
ERASE USB
```

Any other input cancels without modifying the device. After confirmation, only
filesystems belonging to the selected simple device topology may be unmounted.
The command then creates GPT, one Microsoft Basic Data partition using available
capacity, and an exFAT filesystem labeled `VWBACKUP`. It MUST NOT use `dd`,
perform a full-device wipe, or assume a `${device}1` partition name.

Final verification requires unchanged device identity and system-disk
protection, GPT, exactly one expected partition, expected GPT type, exFAT,
label `VWBACKUP`, a non-empty UUID, and no unexpected mount.

Only after verification is the root-owned mode-0644 state file written:

```text
/opt/vaultwarden/.backup-device
filesystem_uuid=<UUID>
filesystem_label=VWBACKUP
```

UUID is authoritative. USB setup creates no backup, no `/etc/fstab` entry, and
does not leave the filesystem mounted.

## 16. Backup architecture

`sudo vwctl backup` always creates a local primary generation first under:

```text
/opt/vaultwarden/backups
```

The local directory is root-owned, group-readable by `docker`, mode `0750`, and
not world-writable. Managed archives and checksums are `root:docker` mode
`0640`. Root-only staging is below `/run`.

Filenames use UTC and never overwrite an existing generation:

```text
vaultwarden-appliance-YYYYMMDD-HHMMSS.tar.gz
vaultwarden-appliance-YYYYMMDD-HHMMSS.tar.gz.sha256
```

A valid generation is an exact regular non-symlink archive/checksum pair whose
SHA-256 checksum, gzip/tar integrity, required members, and safe archive paths
all verify.

### 16.1 Backup contents and consistency

The archive layout is:

```text
vaultwarden-appliance-backup/
  manifest
  vaultwarden/
    db.sqlite3
    data/
  caddy/
  appliance/
```

Vaultwarden's supported built-in backup command creates the SQLite snapshot
with `VACUUM INTO`. Live `db.sqlite3`, WAL, and SHM files MUST NOT be copied as
the snapshot. Vaultwarden remains running.

The archive contains remaining persistent Vaultwarden files, selected
non-access appliance configuration/state, and complete Caddy persistent data so
a future restore can preserve the internal root CA. `/opt/vaultwarden/.access`
and `/opt/vaultwarden/Caddyfile` MUST NOT be included. The manifest uses
`backup_schema=1` and records version,
UTC time, signup state, image/version data where available, architecture, CA
inclusion, and expected contents. It contains no hostname/mode field,
credential, or private-key content itself.

Schema 1 MUST remain independently recoverable as ordinary SHA-256 plus
gzip/tar content without executing appliance code. The verified SQLite snapshot
is exactly `vaultwarden-appliance-backup/vaultwarden/db.sqlite3`. Every ordinary
file and directory from the Vaultwarden persistent `/data` tree is mapped below
`vaultwarden-appliance-backup/vaultwarden/data/`, preserving relative paths,
except the live `db.sqlite3`, `db.sqlite3-wal`, `db.sqlite3-shm`, built-in
`db_*.sqlite3` snapshots, and `tmp/`, which are intentionally excluded. This
includes attachments, file-backed sends, RSA keys, and other persistent state
when present; a manual recovery MUST migrate the complete data tree and install
the separate snapshot as the target `db.sqlite3` while Vaultwarden is stopped.

The complete Caddy persistent tree is mapped below
`vaultwarden-appliance-backup/caddy/`. Every valid appliance backup MUST contain
the four CA identity files
`caddy/data/caddy/pki/authorities/local/root.crt`,
`root.key`, `intermediate.crt`, and `intermediate.key` relative to the archive
root. These files preserve the long-lived private trust anchor; no additional
certificate-chain validation is required. Hostname-specific leaf/server
certificates are disposable and are not restored by the appliance restore.
Manual extraction is a last resort and does not replace the restore command's
stronger archive, schema, CA, and filesystem validation.

Complete Caddy data includes sensitive CA private-key material as opaque backup
files. Backups are not encrypted and MUST be protected physically and by access
controls.

### 16.2 Capacity, retention, and USB replication

Before local creation, the backup engine requires the source estimate plus 25
percent and 64 MiB overhead to fit in currently available space. Before a USB
copy, it requires the completed archive size plus 64 MiB overhead. Older
backups MUST NOT be deleted first to manufacture space.

After the new local generation verifies, retention keeps the newest 7 valid
local generations. It removes only older exact verified managed pairs from the
managed directory. Unrelated files, directories, symlinks, incomplete pairs,
ambiguous names, and the new generation MUST be preserved. Ambiguity fails
closed.

If the configured `VWBACKUP` UUID is absent, local backup remains successful
and USB replication is skipped. If present, it must resolve uniquely through
the full filesystem, virtual-device, topology, and system-disk safety checks.

A unique existing safe mount is reused and left mounted. Otherwise the
appliance temporarily mounts at `/run/vaultwarden-appliance/backup` with
`nodev`, `nosuid`, and `noexec`, copies the verified local pair through temporary
filenames, flushes, renames, verifies, and unmounts. It MUST NOT write into an
unmounted empty directory on the system disk.

After a successful USB copy, retention keeps the newest 30 valid USB
generations under the USB root-level `backups/` directory. A present configured
USB copy or retention failure is non-zero but MUST preserve the successful
local generation.

### 16.3 Automatic backup and status

`vaultwarden-appliance-backup.timer` runs every day at 02:30 local system time
with `Persistent=true`. Its one-shot service invokes `/usr/local/bin/vwctl
backup`; scheduled and manual backups therefore share consistency, validation,
replication, retention, capacity, and locking behavior.

`vwctl backup status` is read-only. It validates/counts readable local
generations and reports USB configuration, presence, and timer state. It never
mounts USB. USB generations are inspected only when the validated medium is
already mounted at one unique safe mountpoint.

Administrators may independently replicate `/opt/vaultwarden/backups` with
Syncthing, rsync, NAS tools, or other secure systems. Those tools and targets are
not configured by the appliance.

### 16.4 USB status in MOTD

The appliance MUST record USB presence/write protection at boot and the result
of existing USB replication during manual/scheduled backups. No periodic probe,
additional USB mount at login/boot, test write, repair or mail service is allowed.
`vaultwarden-appliance-usb-status.service` is a boot-only oneshot after local
filesystems/udev triggering, ordered before the automatic backup service. A
bounded udev-settle wait may precede inventory; the unit has a 30-second timeout.
The installer enables it and initializes presence metadata on installation/rerun.

Boot inspection uses the configured UUID and existing topology/system-device
validation. It reports detected, missing, write-protected or invalid/unreadable
metadata without claiming full backup health. Backup status MUST report missing
media, mount/copy/space/checksum/retention/sync/unmount errors. Success is recorded
only after the existing copy verification, retention and finish-mount sequence
succeeds. Signal/interruption cleanup records an incomplete USB attempt; an
uncatchable termination may leave an explicit incomplete/unchecked record. A
missing optional medium continues to preserve successful local-backup behavior.
Status persistence failure MUST be reported as a failure; it MUST NOT produce
a newly successful record or jeopardize the verified local backup.

Records are independent root-owned 0644 files under `/opt/vaultwarden`:
`.usb-boot-status` and `.usb-backup-status`. They contain a fixed marker followed
by validated UUID, state, reason, checked/success epoch timestamps and boot ID.
The boot record's success field retains its most recent positive detection;
the backup record's success field means only a fully verified USB backup. Old
seven-line records remain readable, including detected boot records with zero
success. They MUST be atomically replaced, never sourced/evaluated, and reject symlink,
non-regular or group/world-writable paths. Backup last-success time is retained
only for the same configured UUID. Boot updates MUST NOT overwrite backup errors
or backup last-success time. Invalid/future/mismatched data is displayed as
unchecked. A previous-boot presence record MUST NOT be reported as current.
Cache records are operational state and MUST NOT change the schema-1 archive.

The managed `/etc/update-motd.d/60-vaultwarden-usb` entry invokes the helper's
compact English display: four lines (`USB Backup`, `Status`, `Last seen`,
`Last backup`). A live metadata query of NAME/UUID/RO/FSTYPE/LABEL through `lsblk`
checks the configured UUID at each MOTD display. The query has a two-second
timeout with a one-second kill grace. It MUST NOT mount/unmount media, repair
filesystems, perform test writes or scan all flash blocks. Missing media is red
`USB STICK NOT FOUND`; read-only/unreadable/duplicate UUIDs are red as well.
Query failure/timeout yields red `USB STATUS UNKNOWN`, never assumed absence or
health. The `Status` line MUST describe current detection independently of backup
history. Detected presence is green, without claiming complete storage integrity. A failed backup attempt MUST remain red as
`last attempt: FAILED` on the `Last backup` line, alongside the last successful
backup timestamp. An incomplete attempt is yellow `last attempt: INCOMPLETE`.
Reconnection MUST NOT clear an earlier failed USB backup; a successful later USB
backup is required. Verified last-backup time
is green. `Last backup` means only a fully successful USB copy. `Last seen` uses
a current uniquely identified device, or a saved positive boot/backup timestamp
explicitly labeled `(saved)` when no current detection is possible. Rendering
MUST NOT rewrite history or cache its own observations.

`NO_COLOR` and `TERM=dumb` allow plain text. Compact timestamps use day/month and
time; the detailed English `show` mode remains cached-only with full timestamps.
The integrated duplicate-suppression self-check uses `show`, not a second live
metadata query. Cached healthy data MUST NOT override missing/unreadable/uncertain
current detection. Metadata-only presence is not proof of complete flash health
or remaining lifetime; existing backup verification remains the data-integrity
check. No periodic timer, mail or account integration is introduced.

The existing `beroliv/infra` generator renders this block directly before its
Docker section, after Services. The normal appliance installer/rerun MUST handle
this integration without a separate infra checkout, pull or credentials. The
appliance bundles its own fragment and migration library. It recognizes the
root-owned regular executable `10-infra-status` by its existing infrastructure
header and unique Docker anchor. Only the marked USB block is inserted; all
other live display code is preserved. The original is backed up under
`/var/backups/vaultwarden-appliance-motd/`; Bash syntax is validated before an
atomic replacement that retains executable permissions and checks for concurrent
content changes. Reruns MUST NOT duplicate the block. Absent/unrecognized
generators use the standalone entry. Unsafe/ambiguous targets or modified owned
fragments fail closed. Already compatible, independently installed infra blocks
are validated and left unchanged rather than adopted.

The compatibility marker `# infra: vaultwarden-usb-column-v1` suppresses the
separate appliance entry after a successful cached render; a failed render
leaves an unavailable-status warning. The new owned block is bounded by
`# BEGIN VAULTWARDEN APPLIANCE USB MOTD` and its matching END marker. Removal
strips only an intact matching owned fragment, backing up the live generator;
it MUST NOT delete or replace the entire infra MOTD or remove independently
installed integrations. Modified fragments are preserved and reported as an
error. Migration backups remain available. Other PAM/SSH/MOTD files and the
infra repository MUST remain unchanged. MOTD visibility relies on normal PAM
MOTD configuration.

Installer/bootstrap validation and managed library/helper installation MUST
include all new artifacts. Reruns preserve backup result records. Removal stops
and disables only the managed USB boot-status unit and removes the owned helper,
MOTD entry, libraries and unit; caches leave with the installation tree. Foreign
replacement files are refused, and unrelated login messages remain.

### Browser Root CA distribution

The existing Caddy container MUST serve the current public Root CA at
`https://<configured-hostname>/ca.crt` in DNS and mDNS modes, with
`Content-Type: application/x-x509-ca-cert` and
`Content-Disposition: attachment; filename="caddy-root-ca.crt"`.
Responses MUST use `Cache-Control: no-store` to avoid retaining a replaced CA.

The generated configuration uses an exact `/ca.crt` handle, an ordered route,
and a fixed rewrite to `/root.crt`. Its file server reads from
`/data/caddy/pki/authorities/local` through Caddy's existing Compose `/data`
volume. This constrained handler is the secure alternative to another bind
mount: no caller-controlled filesystem paths, browse mode, or pass-through are
permitted. The only file selectable by this handler is `root.crt`; private keys,
intermediate certificates and the data directory MUST NOT be exposed. A hide
list for keys and the intermediate certificate is only defense in depth.
All other paths retain the Vaultwarden reverse proxy. No services or ports are
added and Compose's existing bind mounts remain compatible with installer reruns.

Reading the current Caddy certificate per request MUST preserve correctness
after restore and CA regeneration without a stale export or per-file mount
inode. Missing certificates MUST NOT be created as bind-mount directories:
Caddy starts and provisions its CA normally, and the handler fails closed with
an error/404 until the file exists. The host-side certificate export remains
available independently. Neither download nor installer rerun changes CA identity.

Existing installations MUST receive an idempotent targeted CA-route migration.
The installer MUST identify exactly one site with the configured hostname (bare
or `https://` header) and insert an exact `route /ca.crt` within that site,
ordered before the existing standalone reverse proxy. It MUST preserve every
original byte, including other reverse-proxy hosts, comments, and the complete
`BEGIN NOVA-INFRA HOSTS` section. It MUST NOT regenerate the whole Caddyfile or
change Vaultwarden data, CA identity, access defaults or Docker configuration.
New installations retain the generated certificate handler.

Before changing an existing Caddyfile, the installer MUST retain a unique
`Caddyfile.before-ca-download.*` backup with original file metadata and report
its path. The complete staged candidate MUST be validated by the running Caddy
container before atomic replacement, using stdin and `/etc/caddy` as the working
directory so relative imports retain their meaning. Validation errors MUST leave
the original file and running configuration unchanged. After replacement,
Caddy MUST reload the candidate from stdin to avoid its old single-file bind
inode; deployment then recreates the container with the new file. Takeover or
reload failure, including interruption during takeover, MUST restore the saved
file and attempt an original-configuration reload. A failed rollback reload
MUST be reported, and the backup MUST remain available.

An existing exact `/ca.crt` handler in the selected site MUST prevent duplicate
insertion, new backups, and migration reloads on subsequent runs. Handlers in
other sites MUST NOT suppress the migration. Ambiguous/unsupported site headers,
unbalanced syntax, or custom top-level handle/route/import routing without an
existing CA handler MUST fail without changing the original. Existing-installation
migration requires a running Caddy container; no unvalidated candidate may be
adopted. Comments, quoted braces and request placeholders MUST NOT change parser
scope. All non-target bytes, including an unterminated final line, MUST survive.

Client setup MUST explain the initial HTTPS trust warning and import of the
verified public certificate into the client's trusted root/TLS store (including
browser-specific stores or full-trust settings where required). Before import,
operators MUST compare the downloaded certificate's SHA256 fingerprint with
`vwctl cert info` obtained via a trusted console or authenticated SSH channel.
After CA regeneration, refresh the host export using `sudo vwctl cert export`
before consulting `vwctl cert info`. The download connection alone is not a
trusted fingerprint channel. Root CA
trust grants authority over HTTPS identities; private keys MUST never be
installed on clients. A changed CA requires fingerprint verification and client
trust updates again. README contains the concrete download, fingerprint,
client-installation and targeted Caddyfile upgrade instructions.

## 17. Complete removal

Uninstallation is deliberately separate from `vwctl` and its menu:

```bash
cd /opt/vaultwarden-appliance-src
sudo ./remove.sh
```

There is no keep-data mode. Before any destructive action, `remove.sh` MUST:

- require root and acquire the common non-blocking lock;
- positively validate the exact root-owned runtime marker and safe path;
- validate expected containers and network with Compose project/service labels;
- validate systemd fragment paths and installed project-file markers; and
- display the complete deletion scope.

Only the exact, case-sensitive confirmation continues:

```text
REMOVE VAULTWARDEN
```

After confirmation, removal stops/disables only the appliance backup and mDNS
units, removes only positively identified `vaultwarden` and `caddy` containers
and the `vaultwarden-appliance` network, removes explicitly owned management
files, reloads systemd, and deletes `/opt/vaultwarden` only after revalidation
and successful service/container shutdown. After all critical cleanup and final
appliance verification succeed as far as practical, it MUST remove the
canonical bootstrap source checkout at `/opt/vaultwarden-appliance-src` as the
final cleanup step when that checkout is positively identified as described
below.

This intentionally deletes Vaultwarden data, database, attachments, sends,
keys, Caddy persistent CA and private keys, exported CA, local backups,
configuration, and USB state. It MUST NOT mount, unmount, format, erase, or
delete data from the actual USB medium.

Removal MUST preserve Docker, Compose, images, Avahi, packages, users, groups,
and unrelated resources. Partial removal must remain safely rerunnable where
ownership can still be proven. No automatic backup is created.

The canonical bootstrap source checkout is eligible for automatic removal only
when it is a real, non-symlink directory owned by root and not world-writable;
its resolved Git repository root is exactly
`/opt/vaultwarden-appliance-src`; its `origin` URL is exactly
`https://github.com/beroliv/vaultwarden-appliance.git`; its branch is `main`;
and the expected project files `bootstrap.sh`, `install.sh`, `remove.sh`,
`vwctl`, and `VERSION` are present as regular non-symlink files. Ownership is
revalidated immediately before deletion. If any check fails, source cleanup is
skipped and reported without making the otherwise successful appliance removal
broader or deleting the uncertain directory.

Arbitrary or manual Git clones outside `/opt/vaultwarden-appliance-src` MUST be
preserved. Cancellation and any partial failure before final verification MUST
also preserve the canonical source checkout. The deletion step MUST use only
absolute paths and MUST NOT depend on files in the checkout after it removes the
directory from which `remove.sh` may itself be running.

## 18. Restore

`sudo vwctl restore` uses the global operation lock and restores only backups
created by the current appliance schema (`backup_schema=1`). It discovers valid
generations under `/opt/vaultwarden/backups` and on a safely identified
`VWBACKUP` filesystem. A configured UUID is preferred. On a newly installed
appliance without USB state, an unconfigured medium may be offered only when
its label, exFAT filesystem, UUID, partition topology, physical backing disk,
and system-disk exclusion all validate. Multiple safe media require an explicit
selection.

USB restore access is read-only. The helper reuses only one unambiguous mount
that already has `ro,nodev,nosuid,noexec`; otherwise it mounts below `/run` with
those options and unmounts only that appliance-created mount. Restore MUST NOT
write to, delete from, format, partition, or otherwise modify USB media.

Before displaying the destructive confirmation, restore copies the selected
archive/checksum pair into a root-only staging directory below `/run` and
verifies all of the following:

- exact managed filename and one-line SHA-256 checksum;
- gzip and tar readability;
- no absolute or parent-traversal member names and no duplicate members;
- regular files and directories only (no symlinks, hardlinks, devices, or
  FIFOs);
- the exact schema-1 manifest keys and safe values without sourcing or
  evaluating backup content;
- a valid SQLite snapshot header;
- the appliance marker, version, official-image Compose, internal network, and
  signup state agree with the manifest; and
- Caddy's internal root certificate and private key are present, parseable,
  and form one cryptographic key pair.

Restore preflight and backup selection MUST NOT require hostname resolution,
DNS resolution, mDNS readiness, an active mDNS publisher, a working HTTPS
endpoint, a current server certificate, or the configured hostname to resolve
to the current LAN IPv4 address. Data recovery MUST remain possible before DNS
configuration and after LAN, address, DNS-server, or router changes.

Manifest metadata and the source are shown before the exact, case-sensitive
confirmation:

```text
RESTORE VAULTWARDEN
```

Any other input cancels before appliance data is changed. The selected source,
checksum, USB identity, topology, and read-only mount are revalidated after
confirmation.

Restore records and suspends the automatic-backup timer, stops the backup
service and the appliance mDNS publisher when active, then stops Caddy and
Vaultwarden. It
replaces only `/opt/vaultwarden/data/vaultwarden` and
`/opt/vaultwarden/data/caddy` from the verified staging tree and installs the
verified database snapshot without stale WAL/SHM files. Existing local backup
generations under `/opt/vaultwarden/backups` are outside that replacement and
MUST remain intact.

The currently installed management code, `.access`, `Caddyfile`, and base/Caddy
Compose files remain authoritative. Restore MUST preserve `.access` and
`Caddyfile` byte-for-byte, regenerate only Vaultwarden `DOMAIN` from the current
hostname, and reconcile mDNS only when its current mode is `mdns`. A Caddyfile
present in an older backup MUST be ignored. External DNS mode remains free of
an appliance publisher. Backed-up scripts or executables are never run or
installed.

The restored Caddy data includes the selected backup's four-file internal CA
identity and private keys. Before Caddy starts, generated hostname-specific
leaf/server state below `data/caddy/certificates` is discarded. The public root
is exported again, preserving trust for clients that already trust that backup's
CA. Vaultwarden and Caddy are started; Caddy then issues a fresh leaf for the
current `.access` hostname.
the mDNS publisher is started only when the current mode is `mdns`. Successful
data recovery requires local verification of the restored SQLite database,
Caddy CA certificate/private-key pair, exported public root, unchanged current
`.access`, unchanged current `Caddyfile`, and regenerated Vaultwarden `DOMAIN`
override.
USB UUID state may be adopted and the prior timer state restored after those
local recovery checks succeed.

The installed SQLite database MUST be validated and compared byte-for-byte with
the selected backup snapshot before Vaultwarden is started. Vaultwarden may
legitimately modify SQLite runtime state during startup, so that strict snapshot
comparison MUST NOT be deferred until after container startup. The running
container's `DOMAIN` is verified separately against the current `.access` and
does not require name resolution or HTTPS reachability.

Name resolution, mDNS publisher readiness, container reachability, and HTTPS
MUST NOT be restore success conditions. Their failure MUST NOT prevent, roll
back, or invalidate an otherwise verified Vaultwarden data and Caddy CA restore.
Restore MUST report success for the recovered data and CA and preserve the
current access configuration. The installer is the reconciliation path when
the current hostname or access mode needs correction. External DNS MUST NOT be
modified automatically. Network readiness remains independent of restore
success.

Restore does not create an automatic pre-restore backup and does not perform an
automatic data rollback after replacement begins. A critical post-confirmation
failure is explicit and leaves recovery evidence rather than guessing at an
unverified rollback. Administrators MUST retain an independent verified backup.

Foreign Vaultwarden backups, raw database copies, other archive layouts, and
future unknown schemas are rejected. Migration from another installation must
use Vaultwarden's supported export/import facilities and explicit transfer of
other required data rather than pretending a foreign archive is an appliance
restore.

A real restore from an appliance backup has been validated on Atlas: restored
Vaultwarden account login succeeded, the restored Caddy root CA fingerprint
exactly matched its pre-removal fingerprint, and post-restore appliance verification
passed. A complete disaster-recovery exercise starting from a freshly flashed
SD card remains a release-readiness task.

## 19. Error handling and safety

Critical failures MUST be explicit and non-zero. Destructive or mutating
operations MUST NOT silently continue when validation fails. Missing optional
USB media is informational only after local backup success.

Symbolic links, unexpected file types, ambiguous topology, foreign same-named
Docker/systemd resources, unknown installation paths, and concurrent mutation
MUST fail closed. A failure MUST NOT broaden deletion or storage-selection
scope.

The appliance MUST NOT automatically remove images or invoke system, container,
volume, network or builder prune operations. Explicitly confirmed image-only
prune is defined in section 12. Other operations MUST NOT uninstall shared
packages during removal or change unrelated users, groups, services, network
configuration, or storage.

## 20. Release readiness

USB MOTD implementation checks cover cached-state validation, independent boot
and backup history, missing/read-only/unsafe media, backup failures and signals,
bounded read-only detection without mounts/writes, fresh install/rerun/refused foreign files and
owned-file removal (`tests/usb-status.sh`, `tests/usb-backup-status.sh`, and
`tests/usb-status-lifecycle.sh`). Hardware/systemd/PAM operations use fixtures;
user-supplied Nova diagnostics confirm matching configured/device UUID and a
current last-seen observation with the stick inserted. Complete boot/login and
hardware-fault validation on Nova remains pending. The installer
integration/migration checks (`tests/usb-motd-integration.sh`) additionally cover
preserved live display content, backups, idempotent updates/removal, standalone
fallback, independently installed blocks, syntax errors and modified fragments.
Release 1.1.0 publishes the USB status functionality. Compact-display checks
(`tests/usb-motd-compact.sh`) include real `lsblk` option compatibility, absent
UUID detection, green detected presence, red missing/unknown states and retained
backup failures independent of current presence. The existing 1.0.0 tag remains
unchanged.

Manual Docker image cleanup has offline checks (`bash tests/cleanup.sh`)
covering inventory/cancel, native image-only prune, preservation of stopped
containers, errors and menu/CLI delegation. Destructive Docker operations are
simulated in these tests. User-supplied Nova output confirms a successful native
image cleanup run that reclaimed 2.137 GB. No independent post-cleanup service
health verification was recorded.

Shell scripts MUST remain readable and Bash-specific where required. Changes to
storage, bootstrap, or removal behavior require a targeted audit for prohibited
destructive commands.

Release 1.0.0 adds manual image-only Docker cleanup as menu item 16, with a
full inventory, confirmation and native `docker image prune --all` output.
All containers, including stopped Prusa services, remain, and their referenced
images are protected by Docker. Volumes, networks, build cache and bind-mounted
data remain. Cleanup never runs automatically.

Update detection compares config digests for the running platform, with explicit
handling of Docker's containerd image store and omitted ARM64 variants. Missing
or ambiguous registry metadata yields an undetermined status. Status lines show
the installed Vaultwarden/Caddy versions. Checks fetch only metadata and require
no new runtime dependencies; installation offers retain the existing sudo
handling and backup confirmation.

Release 0.1.8 fixed public Caddy Root CA download at
`https://<configured-hostname>/ca.crt` for fresh installations and installer
reruns. Generated Caddyfiles include the certificate route. Reruns back up,
validate and migrate only the configured Vaultwarden site when its CA route is
missing; existing handlers are not duplicated. Other hosts, including the
`BEGIN NOVA-INFRA HOSTS` section, original configuration content, CA identity,
Vaultwarden data and Docker configuration are preserved. Failed validation
leaves the original untouched; failed takeover/reload restores the saved file.

Release 1.0.0 distinguishes classic and containerd image stores.
Nova's Docker 29.10.2 output demonstrated that `.Image` held OCI index digests,
causing false updates in 0.1.9. Registry metadata checks confirmed that Nova's
installed Vaultwarden and Caddy ARM64 manifests and configs matched the current
tags; these values are retained as offline regression fixtures.

Release validation includes 26 classic-store image-update checks,
20 containerd checks (`bash tests/update-check-containerd.sh`), nine menu-flow
checks (`bash tests/menu-update-check.sh`) and nine cleanup checks
(`bash tests/cleanup.sh`), plus Bash syntax checks and `git diff --check`.
The classic-store checks run with `bash tests/update-check.sh`.
An additional six-case test runs
actual Docker CLI inspect templates against a temporary local API fixture
(`DOCKER_CLI=/path/to/docker python3 tests/inspect-templates.py`); it needs only
Python's standard library and a Docker CLI, without a running Docker daemon.
It reproduces the missing optional `variant` failure for Vaultwarden and checks
ARM64 with/without v8, absent descriptors and classic-store metadata. These are
test tools only; the appliance requires no additional runtime dependencies.
These 70 checks use simulated Docker responses/operations or real CLI templates
against API fixtures. Live registry metadata has also been checked. User-supplied
Nova output confirms correct up-to-date results with installed Vaultwarden
1.37.5 and Caddy 2.11.9 version display. Earlier focused migration,
Caddy and rollback checks also used simulated Docker operations. The results
below describe previously validated appliance workflows.

Real-system validation on the Atlas reference Raspberry Pi includes the public
`curl` bootstrap, installation, complete removal, reinstallation, manual
backup, USB backup replication, restore from an appliance backup, restored
Vaultwarden account login, exact Caddy root CA fingerprint continuity across
removal and restore, and passing post-restore appliance verification. Complete disaster
recovery starting from a freshly flashed SD card remains pending as stated in
section 18.

## 21. Project principles

Implementation decisions follow this order:

1. Data safety
2. Predictable behavior
3. Simple installation
4. Simple maintenance
5. Understandable implementation
6. Compatibility with upstream Vaultwarden, Caddy, Docker, and Avahi
7. Additional features

The project is not a general-purpose server-management platform. It is a small,
transparent, LAN-first appliance built from standard upstream components.

### Backup integrity check

Run `sudo vwctl backup check`, or select **Backup check** directly after
**Backup status** in the interactive menu. Root access and the existing operation
lock protect discovery and temporary mounts; Docker need not be running.
The installer supplies `sqlite3`; rerun the installer when upgrading an appliance
that does not yet have it.

The command automatically checks every `.tar.gz` entry in the local backup
directory and in `backups/` on every attached safe `VWBACKUP` exFAT USB medium.
It also reports orphan `.tar.gz.sha256` files as failed generations. Unsafe paths,
unrecognized archive names, and missing, unreadable or mismatched checksums fail
visibly rather than being excluded from the totals.

Each generation is checked for SHA256, gzip/tar readability and safe member
structure, schema-1 manifest and required nonempty files, the extracted SQLite
snapshot using `PRAGMA quick_check`, and all four Caddy CA files (`root.crt`,
`root.key`, `intermediate.crt`, `intermediate.key`), including certificate/key
pair matching. Existing restore validators are shared. Archives are copied to private staging, verified again, streamed
and extracted one at a time into private temporary storage, with an available
space check; complete archive contents are never loaded into memory.

Live progress and a final local/USB, checked, valid and failed summary include
failure reasons. An individual failed generation does not prevent subsequent
checks. Exit status is 0 only if all discovered generations pass and discovery
and cleanup complete reliably; an empty successful scan also returns 0.
Absent USB media produce `[SKIP] USB not available`; local checks continue.
Unsafe topology, duplicate UUIDs, unsafe configured state, enumeration errors,
mount failures or insufficient temporary space cause a nonzero result.

USB mounts use `ro,nodev,nosuid,noexec`. Existing mounts are reused only with
these options and a unique validated source; writable existing mounts are
rejected without remounting. Only mounts created by the check are unmounted.
Backups, retention, live databases, containers and backup-device configuration
are never modified. Temporary extracted copies and listings are removed on
completion or interruption; a failed unmount preserves staging for recovery.

## 23. Optional mail notifications

The optional mail module extends the earlier USB-MOTD feature; the restrictions
on mail, polling and USB writes in that feature continue to apply to MOTD/boot
status collection itself. Mail runs in separate explicit systemd units and MUST
NOT be invoked by login/MOTD, or perform SMTP as part of a backup.

The standard installer/bootstrap MUST install the module without a separate
repository, bootstrap URL or interactive email prompt. A single non-system USB
disk labeled INFRA-RECOVERY or legacy NOVA-RECOVERY supplies
`secrets/vaultwarden-mail.conf`. Valid complete settings are imported
automatically into root-only `/opt/vaultwarden/.mail.conf`. Missing files receive
an unfilled template on a writable stick. Missing/unusable media, invalid or
incomplete values and optional setup errors MUST NOT block appliance installation
or replace existing settings. Multiple candidate media MUST NOT be guessed.
Recovery access MUST NOT partition, format, erase or change existing mount options;
only an installer-created temporary mount may be unmounted by this module.
Failed unmount MUST preserve the mountpoint and all media contents.

Config MUST be parsed strictly as data, never executed, and preserve literal
password characters. Unknown/duplicate keys, header/control injection, invalid
addresses, unencrypted SMTP, unsafe file types, symlinks and permissive secret
permissions MUST be rejected. Credentials MUST NOT be printed or copied into
reports, SMTP diagnostics, the source repository or appliance backup archives.
TLS MUST verify the SMTP server's certificate.

A monthly report on day 1 at 09:00 local time MUST provide a concrete action
summary followed by service state/local HTTPS reachability, installed component
versions, update availability, Debian reboot-required flag, disk usage/free space,
last verified local and USB backup successes, attempts/errors, configured USB
presence, known USB free space and backup-timer state. Unknown checks MUST NOT be
presented as healthy. Existing archive existence MUST NOT be treated as a new
verification. USB presence MUST NOT imply media integrity. Replacement advice
MUST distinguish missing media, low capacity and recurring I/O/checksum errors.
USB free space may be captured during the existing safe backup mount and shown
with its timestamp; mail checks MUST NOT mount backup media themselves.

Checks run every 15 minutes after an initial five-minute boot delay; remote image
and appliance version checks are cached for at most 24 hours. Problems are keyed
by stable categories: a transition to a problem sends an alert, clearance sends a
recovery message, and unchanged problems MUST NOT send repeated mail. Notification
state advances only after SMTP acceptance, so failed delivery is retried. An
unavailable check MUST NOT clear an earlier problem for that component. Monthly
reports MUST catch up after downtime, retry failed sends hourly, and deduplicate
successful delivery per calendar month independently of alert state.

No full availability history is required. No reboot, update or disk maintenance
is applied automatically. No external monitoring service is configured. Optional
`sudo vwctl mail status|preview|test` commands and corresponding menu actions MUST
show configuration state, preview a report without delivery, or send a test report.
Uninstallation MUST stop and remove owned mail units/helper and local state while
preserving recovery media. Recovery credentials are reprovisioned by the installer
from the stick after a restore; backup schema is unchanged.
