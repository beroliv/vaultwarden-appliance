# Vaultwarden Appliance

A LAN-only Vaultwarden appliance for Debian and Raspberry Pi OS using Docker,
Caddy HTTPS, optional mDNS or existing local DNS, simple `vwctl` management,
verified local-first backups, and an appliance-format restore workflow.

Version 1.2.0 adds optional recovery-stick SMTP provisioning, actionable
email alerts and a monthly status report; see **Optional email alerts and monthly report**.

Version 1.1.0 adds **USB backup status in the login MOTD**. A compact English
block above Docker shows current stick detection, last seen time and the last
successful USB backup. Detected sticks are green; missing or uncertain states
are red. Previous backup failures remain visible separately from current device
presence. Read-only detection runs at boot and MOTD display; existing backups
record their verified USB-copy result. The normal installer update integrates
the block into a supported existing infra MOTD without a separate infra checkout.
No periodic polling, mail setup or additional runtime dependencies are required.

Version 1.0.0 introduced image-only Docker cleanup, corrected containerd/ARM64
image-update detection and added installed Vaultwarden/Caddy version display.

The public Root CA download at
`https://<configured-hostname>/ca.crt` works for both fresh installations and
installer reruns. Existing installations receive a targeted, backed-up and validated
migration of the Vaultwarden site, preserving other proxy hosts and custom
settings. Existing CA handlers are not duplicated. Verify the certificate's
SHA256 fingerprint through a trusted channel before installing it on a client.

Real-system validation on Atlas, a Raspberry Pi, covers the public `curl`
bootstrap, installation, complete removal, reinstallation, manual backup, USB
backup replication, restore from an appliance backup, restored account login,
exact Caddy root CA fingerprint continuity, and post-restore appliance verification.

A complete disaster-recovery exercise starting from a freshly flashed SD card
remains pending. Retain independent verified backup copies.

## What it does

- Runs the official Vaultwarden and Caddy images with Docker Compose.
- Serves Vaultwarden as `https://vaultwarden.local` by default using Caddy's
  internal CA and mDNS, with an existing local DNS server as an alternative.
- Publishes only Caddy on TCP port 443. Vaultwarden has no direct LAN port.
- Provides an interactive `vwctl` menu and direct commands for administration.
- Creates verified local backups and keeps the newest 7 generations.
- Optionally copies backups to a safely initialized `VWBACKUP` USB filesystem
  and keeps the newest 30 USB generations.
- Runs the same verified backup automatically every day at 02:30 local time.
- Restores verified appliance backups from local storage or read-only USB while
  retaining the backup's Caddy internal CA.
- Provides a separate, deliberately destructive `remove.sh` uninstaller.

The appliance does not configure public Internet access, public certificates,
router settings, static addresses, or external backup services.

## Requirements

- Debian, Raspberry Pi OS, or a Debian-derived Linux system
- ARM64/aarch64 or x86-64/amd64 CPU
- At least 2 GiB free space for installation
- Root access through `sudo`
- A LAN with TCP port 443 available on the appliance host
- Internet access for the initial source, package, and container downloads
- An mDNS-capable client for the default `.local` name, or an existing local DNS
  server for a custom name

The normal reference platform is 64-bit Raspberry Pi OS on ARM64. TCP port 80
is not used or required.

## Quick install

The convenient installation path downloads the small bootstrap, which obtains
the complete repository under `/opt/vaultwarden-appliance-src` and then runs
the real installer:

```bash
curl -fsSL https://raw.githubusercontent.com/beroliv/vaultwarden-appliance/main/bootstrap.sh | sudo bash
```

The bootstrap installs Git only when it is missing. It adds the standard CA
certificate bundle only when an HTTPS checkout requires it. It clones over
HTTPS and does not duplicate installation logic from `install.sh`.

Piping a script into a root shell is convenient but requires trusting its
current contents; cryptographic release-signature verification is not yet
implemented. To inspect everything first, use the manual path:

```bash
sudo apt update
sudo apt install -y git

git clone https://github.com/beroliv/vaultwarden-appliance.git
cd vaultwarden-appliance
sudo ./install.sh
```

The complete checkout is required. `install.sh` uses `lib/`, `libexec/`,
`systemd/`, `VERSION`, `vwctl`, `mdns-publisher`, and other project helpers; do
not download `install.sh` by itself.

The installer checks the operating system, architecture, disk space, Docker,
Docker Compose v2, TCP port 443, the LAN address, and any existing appliance.
It can install Docker from Docker's official Debian repository when Docker is
missing. A working Docker installation is reused without modification.

## First use

1. Run the installer, choose the access mode, and then choose its hostname.
   Press Enter twice for the default `vaultwarden.local` via mDNS.
2. Open the selected URL (default: `https://vaultwarden.local`) from a client on
   the same LAN.
3. Trust the exported Caddy root CA on every client that should accept the
   appliance certificate.
4. Run `vwctl` for the interactive menu.

Account registration is enabled initially and the Vaultwarden admin panel is
not configured.

mDNS and HTTPS trust are separate. mDNS resolves `vaultwarden.local` to the
appliance's LAN address; it does not make the certificate trusted. The Caddy
root CA establishes HTTPS trust; installing it does not configure mDNS. Both
must work on a client.

mDNS uses local multicast name resolution, so `.local` normally works on the
local LAN. Normal routed VPN configurations such as WireGuard do not
automatically forward mDNS multicast or its name resolution. The appliance may
therefore be reachable by IP through the VPN while `vaultwarden.local` does not
resolve. External/local DNS is the recommended access mode for VPN use, and VPN
clients must be able to reach and use the DNS server that resolves the selected
Vaultwarden hostname.

If you already operate local DNS, enter a name such as `vault.lan`, answer Yes
to the external-DNS prompt, and manually create `vault.lan -> <Raspberry Pi LAN
IP>` on that DNS server. The appliance never changes DNS, hosts, router, DHCP,
or system-hostname settings. Rerun `sudo ./install.sh` to change the hostname or
switch between mDNS and external DNS later. The installer shows the current
settings as defaults and safely reconciles a changed choice while preserving
appliance data and Caddy's internal CA.

The current choice is stored as root-owned runtime configuration in
`/opt/vaultwarden/.access`:

```text
mode=mdns
hostname=vaultwarden.local
```

The public root certificate is exported to:

```text
/opt/vaultwarden/certs/caddy-root-ca.crt
```

The private CA key is never exported by certificate commands.

### Download and trust the Root CA

On a new installation, open `https://<configured-hostname>/ca.crt`, for example
`https://vaultwarden.local/ca.crt` (mDNS) or `https://vault.lan/ca.crt` (DNS).
The download is named `caddy-root-ca.crt`. The browser may initially warn that
the HTTPS issuer is untrusted: the client does not yet trust the appliance CA.
If local policy permits, make an exception only for this known appliance to
retrieve the certificate. Do not disable HTTPS validation globally. If an
exception is unavailable, transfer `/opt/vaultwarden/certs/caddy-root-ca.crt`
over an already trusted channel such as authenticated SSH instead.

Before installing the downloaded CA, run `vwctl cert info` on the appliance
through a trusted console or authenticated SSH connection. Compare its Root CA
SHA-256 fingerprint with the downloaded certificate, for example:

```bash
openssl x509 -in caddy-root-ca.crt -noout -sha256 -fingerprint
```

**Do not trust a certificate based only on a fingerprint obtained from the same
untrusted browser connection.** Installing a Root CA grants it authority to
identify HTTPS sites. Install it only when the fingerprints match via a trusted
channel. Never download, copy, or install `root.key` or `intermediate.key`.

Import the verified certificate into each client's trusted root certificate
store using its operating-system certificate settings or your organization's
managed certificate deployment. Select trust for identifying websites/TLS;
on systems requiring a separate full-trust switch, enable it for this CA.
Browsers with their own certificate store need the import there as well.
Reopen the browser and verify the configured appliance URL loads without a
certificate warning. Some mobile apps restrict user-installed CAs; follow their
platform or managed-device trust policy rather than bypassing validation.

The exact `/ca.crt` handler rewrites every matching request to the fixed public
`root.crt` inside Caddy's existing `/data` volume. This is the constrained
alternative to an additional certificate bind mount: no request-supplied path
can select another file, directory listing is disabled, and all other paths
continue to Vaultwarden. No services, ports, or public data-directory mounts
are added. The handler rereads Caddy's current public certificate and sends
`Cache-Control: no-store`, including after restore or CA regeneration; clients
must verify and trust a changed CA again. The existing host-side export remains
available through `sudo vwctl cert export`. After CA regeneration, refresh that
export over authenticated SSH before using `vwctl cert info`; the command
displays the exported Root CA fingerprint.

On first startup there is no certificate-file bind mount that could create a
directory or prevent Caddy from starting. Caddy creates its CA during TLS
provisioning; until the public certificate is present, the file handler returns
an error/404, without falling back to another file or the proxy.

### Upgrade an existing Caddyfile

Rerun `sudo ./install.sh` from the updated repository, retaining the current
access mode and hostname when prompted. The installer now migrates the old
Vaultwarden site containing `tls internal` and `reverse_proxy vaultwarden:80`:
it inserts an exact `route /ca.crt` before proxy handling without replacing the
site or wrapping/changing the existing proxy. New installations still receive
the certificate handler automatically.

Only the single site whose header is the configured hostname (with optional
`https://`) is eligible. Every original byte is preserved; the only addition is
the certificate route inside that site. Other reverse-proxy hosts, comments,
and the complete `BEGIN NOVA-INFRA HOSTS` section remain unchanged. The route
serves only the fixed public `root.crt` from Caddy's existing data mount. It
never serves private keys or directory listings, and no Docker mount changes
are needed.

Before changing the file, the installer saves a unique backup next to it as
`/opt/vaultwarden/Caddyfile.before-ca-download.<random-suffix>` and prints its
path. It validates the complete candidate using the running Caddy container
and relative imports from `/etc/caddy`, before atomically replacing the host
file. It then reloads Caddy from the candidate contents; normal deployment
recreates the container to refresh its single-file bind mount. A failed
validation leaves the original file and running configuration untouched. A
failed takeover/reload or interruption during takeover restores the saved
file and attempts to reload it. If rollback reload fails too, the installer
reports this explicitly and retains the original backup for recovery.

An existing exact `/ca.crt` handler in that site makes the migration a no-op:
no additional handler, backup, or reload is created on subsequent reruns.
A handler on a different host does not prevent the Vaultwarden migration.
Data, CA identity, existing Docker configuration and access defaults are retained.

The automatic migration fails without changing the Caddyfile if the configured
site is ambiguous, its header uses an unsupported form, or custom top-level
`handle`, `handle_path`, `route`, or `import` blocks require a manual routing
review. Caddy must already be running for an existing-installation migration;
validation failures stop the installer. Keep the displayed backup until the
upgrade is verified. After a successful rerun, check
`https://<configured-hostname>/ca.crt` and compare its Root CA fingerprint through
a trusted channel as described above.

## Common commands

```bash
vwctl
vwctl status
vwctl backup status
sudo vwctl backup check
sudo vwctl backup
sudo vwctl restore
vwctl update check
sudo vwctl update
vwctl usb status
sudo vwctl usb adopt
sudo vwctl usb setup
```

Use `vwctl help` for the complete direct-command list. Running `vwctl` without
arguments opens the unprivileged terminal menu. A selected mutating operation
is launched directly as `sudo <vwctl-path> <command> ...`; only that operation
is elevated, using the system's normal sudo authentication. The menu does not
handle passwords and never bypasses an existing confirmation.

Removal remains outside the menu:

```bash
cd /opt/vaultwarden-appliance-src
sudo ./remove.sh
```

## Source checkout and installer reruns

The bootstrap stores its root-owned checkout at:

```text
/opt/vaultwarden-appliance-src
```

Running the bootstrap one-liner again validates that this directory is the
expected HTTPS repository on branch `main`, is owned by root, is not
world-writable, and has no local changes. It then performs a fast-forward-only
update and reruns `install.sh`. An unexpected directory, remote, branch,
ownership state, or modified checkout causes a clear abort; the bootstrap never
uses `git reset --hard`.

The equivalent manual source update is:

```bash
cd /opt/vaultwarden-appliance-src
sudo git pull --ff-only origin main
sudo ./install.sh
```

Installer reruns preserve Vaultwarden data, Caddy's persistent internal CA,
local backups, and configured USB state. The default Caddyfile is created only
when absent; existing files receive only the targeted, backed-up `/ca.crt`
migration described above. All original Caddyfile content remains intact.
Reruns reconcile other missing appliance-owned files and containers where safe.

A source update and a container update are different operations:

- Bootstrap or `git pull --ff-only` updates appliance scripts and installer
  source.
- `sudo vwctl update` pulls and applies Vaultwarden and Caddy container images.

The bootstrap never invokes `vwctl update` automatically.

## Backups

Every backup first creates a verified primary archive/checksum pair under:

```text
/opt/vaultwarden/backups
```

The appliance keeps the newest 7 valid local generations. If a configured
`VWBACKUP` filesystem is present and passes its UUID, filesystem, topology, and
system-disk checks, the completed local pair is copied and verified there. The
newest 30 valid USB generations are retained.

The automatic timer runs daily at 02:30 local system time and calls the same
backup path as `sudo vwctl backup`. A missing or disconnected USB medium does
not fail the primary local backup. A present but invalid or failed USB target
is reported without deleting the successful local generation.

Backups contain sensitive Vaultwarden data and persistent Caddy state,
including internal CA private-key material needed to preserve client trust in a
future restore. Local and USB backups are not encrypted and must be protected
accordingly.

External replication remains the administrator's responsibility. Tools such as
Syncthing, rsync, NAS software, or other secure systems may independently copy
`/opt/vaultwarden/backups/`, but they are not configured or managed by this
appliance.

## USB backup media

`vwctl usb status` is read-only. It never mounts, unmounts, partitions, formats,
or changes a disk. If no backup medium is configured, status distinguishes an
existing safe `VWBACKUP` filesystem from a blank disk that would require setup.

`sudo vwctl usb adopt` safely registers an existing exFAT filesystem labeled
`VWBACKUP` by storing only its UUID and label in the appliance state. Adoption
uses the same physical-topology and system-disk exclusions as USB setup, but it
does not mount, write, partition, format, or otherwise modify the medium. This
is the correct command for a previously initialized backup stick.

`sudo vwctl usb setup` is destructive. It lists only real whole physical disks
that are not part of the running system. System-disk protection follows the
actual backing topology for `/`, `/boot`, and `/boot/firmware`, regardless of
whether the system uses SD, SSD, NVMe, SATA, or USB storage.

The selected device is repeatedly revalidated before destructive steps. Setup
continues only after the exact, case-sensitive confirmation:

```text
ERASE USB
```

It then creates one GPT partition with an exFAT filesystem labeled `VWBACKUP`.

### USB status in the login MOTD

SSH logins and manual `motd` calls show a compact English USB block. Missing,
read-only, unreadable, ambiguous or unknown device states are prominently red:

```text
USB Backup
  Status:      USB STICK NOT FOUND | 12.12. 11:57
  Last seen:   12.12. 11:56 (saved)
  Last backup: 12.12. 11:32
```

Each compact display performs a short read-only `lsblk` metadata query for the
configured UUID, filesystem/label and write protection, with a two-second timeout
and a one-second kill grace. No mount, repair, device write or full surface scan
is performed. Query errors/timeouts show `USB STATUS UNKNOWN`, not an assumed
missing or healthy device. Detection is green; it confirms presence, not full storage integrity.
The `Status` line always describes current USB detection. An earlier backup
failure stays red as `last attempt: FAILED` on the `Last backup` line, alongside
the last successful backup time. Reconnecting cannot clear that failure; only a
successful USB backup does. Verified backup timestamps are
green; prior success remains historical when a later failure occurs.

When a supported infra MOTD generator is present, the appliance installer places
this block directly before **Docker**, after **Services**. The separate
appliance entry suppresses its duplicate output
when the compatible generator is executable. Without that integration, the same
compact block appears as its own MOTD entry. `NO_COLOR=1` or `TERM=dumb` disables
color in the USB block.

The normal appliance source update and installer rerun handle this integration;
no separate infra checkout, private-repository access or infra update is needed:

```bash
cd /opt/vaultwarden-appliance-src
sudo git pull --ff-only origin main
sudo ./install.sh
```

When the existing `10-infra-status` generator is recognized, the installer backs
it up under `/var/backups/vaultwarden-appliance-motd/`, inserts only the marked
USB block before Docker, validates Bash syntax and replaces the file atomically.
Existing Reboot/RAM/service/Docker display variants are retained. Reruns do not
duplicate the section. Unsafe or ambiguous targets and modified integration
fragments are refused. Other MOTD/PAM/SSH settings and the infra repository remain
unchanged. Hosts without a recognized infra generator use the standalone block.

On removal, only an intact appliance-owned fragment is removed from the
existing generator; a compatible independently installed infra block is retained.
MOTD migration backups remain available for recovery. Full timestamped status
remains available through the helper's `show` mode; compact timestamps use
day/month and time.

The boot check identifies the configured UUID and device write protection. It
never mounts, repairs, or writes to the USB stick. The installer initializes the
same presence record on installation and reruns. There is no periodic USB check.

Manual and scheduled backups record their existing USB replication result.
`OK` is recorded only after copying, checksum/archive verification, retention,
and successful synchronization/unmount. Missing media, write protection, mount,
copy, space, checksum, retention and unmount errors are retained with timestamps.
A verified later USB backup clears an earlier error; merely detecting the stick
at boot or MOTD display does not clear it. A configured but absent stick shows
`USB STICK NOT FOUND`;
absence cannot distinguish an unplugged stick from one that has failed completely.

The MOTD combines the live metadata query with two root-owned cache files:
`/opt/vaultwarden/.usb-boot-status` and `.usb-backup-status`. `Last backup` means
only the last fully successful USB copy. `Last seen` uses the current uniquely
identified device when present; otherwise `(saved)` denotes the most recent
retained positive boot/backup observation. Display-only observations are not
written to the cache. The original seven-line format remains compatible; the
boot record retains its last positive detection across a later missing-stick
boot, independently of the USB-backup success history.

There is no mail account, push service, SMART requirement, periodic polling or
additional USB test write. Metadata detection cannot prove that every flash
block is readable or predict stick lifetime; full copy verification remains part
of actual backups. The helper's `show` mode remains a cached-only detailed report.

## Updates

Before applying any update, make sure a current backup exists outside the
system being updated.

Kein Backup, keine Gnade. No backup, no mercy.

Update appliance source and management scripts:

```bash
cd /opt/vaultwarden-appliance-src
sudo git pull --ff-only origin main
sudo ./install.sh
```

Check and update Vaultwarden/Caddy container images:

```bash
vwctl update check
sudo vwctl update
```

`vwctl update check` reads registry metadata without pulling images. It compares
config digests for the running image's platform (including ARM64), so changes
to other architectures or the multi-architecture index alone do not report an
update. Missing, ambiguous, or unavailable metadata produces an unknown status
and a nonzero exit code. The current source also handles Docker's containerd
image store: its image IDs can identify an index or manifest, so the installed
config digest is resolved from the container's immutable platform manifest.
If this historical manifest is no longer available in the registry, the check
reports unknown. ARM64 platform metadata with an omitted optional `variant`
field is supported as well as explicit `v8`.

Update-check status lines include the installed application version as
`Ver. <version>`. This is read from the running container's version command;
if unavailable (for example, the container is stopped), it shows `Ver. unknown`
without changing the digest-based update result.

When **Check for updates** in the menu finds updates, it offers to install them
immediately. Enter declines; accepting uses the existing update command with
sudo and its backup reminder and confirmation. The direct check command remains
read-only.

`vwctl update` asks for confirmation, preserves bind-mounted data and Caddy CA
state, and does not update Debian or prune Docker images.

## Docker cleanup

Menu item **16) Clean up Docker images** shows Docker's detailed inventory,
then asks for confirmation before running `docker image prune --all`. The
inventory includes retained resources too; it is not an exact deletion preview.
Docker lists deleted images and reclaimed space after cleanup. The equivalent
commands are:

```bash
vwctl cleanup check
sudo vwctl cleanup
```

Only images unreferenced by any container are removed, including tagged images
and unused images from other projects. All containers remain, including stopped
Prusa services, and their referenced images are protected by Docker. Volumes,
networks, build cache, bind-mounted data and backups remain untouched. Images
that were pulled but have no container yet may be removed and need pulling
again. Cleanup is manual and never runs automatically after updates.

## Certificates

Caddy issues the local server certificate through its persistent internal CA.
The public root certificate must be installed as trusted on each client.
The **Certificate** submenu in `vwctl` displays its browser download URL using
the current hostname from `/opt/vaultwarden/.access`. This works for both DNS
and mDNS configurations, including after an installer rerun. If the access
configuration is missing or invalid, the menu reports the URL as unavailable.

```bash
vwctl cert info
sudo vwctl cert export
```

`cert export` refreshes only the public certificate at
`/opt/vaultwarden/certs/caddy-root-ca.crt`. It never exports private CA keys.

## Removal

Verify an external backup first, then run the separate source script:

```bash
cd /opt/vaultwarden-appliance-src
sudo ./remove.sh
```

The exact confirmation `REMOVE VAULTWARDEN` permanently deletes all local
appliance data, Caddy CA state, configuration, and local backup generations.
There is no keep-data mode. USB backup media remains untouched. Docker, Docker
Compose, Avahi, packages, images, users, and group membership remain installed.

After all critical cleanup and final verification succeed, `remove.sh` also
removes `/opt/vaultwarden-appliance-src` when it can positively identify that
directory as the root-owned canonical bootstrap checkout for this project. An
absent checkout is accepted. A symlink, unsafe ownership or permissions, wrong
Git origin or branch, invalid repository root, or missing project file causes
source cleanup to be skipped without broadening the deletion scope.

Arbitrary/manual Git clones elsewhere are always preserved. For a manual
installation outside the canonical bootstrap path, run `remove.sh` from the
complete checkout used for installation and remove that checkout separately if
desired.

Kein Backup, keine Gnade. No backup, no mercy.

## Restore

Run the root-only restore workflow with:

```bash
sudo vwctl restore
```

The command discovers valid appliance backup generations in
`/opt/vaultwarden/backups` and on a safe `VWBACKUP` USB filesystem. USB media is
mounted read-only with hardened options when necessary; restore never writes to
or deletes from it. An unconfigured but safely identified `VWBACKUP` medium can
be used after a fresh appliance installation. Its UUID is persisted only after
the restore's data and CA integrity checks succeed; running USB setup is not
part of disaster recovery.

The selected archive is copied to root-only staging under `/run` before the
confirmation prompt. Its checksum, tar paths and member types, schema-1
manifest, SQLite snapshot, appliance state, and matching Caddy internal CA
certificate/private key are verified. Restore proceeds only after the exact,
case-sensitive text:

```text
RESTORE VAULTWARDEN
```

The workflow temporarily stops automatic backup, the active appliance mDNS
publisher when applicable, Caddy, and Vaultwarden; replaces the verified
Vaultwarden/Caddy persistent data; preserves the installed `Caddyfile`
byte-for-byte; regenerates only Vaultwarden `DOMAIN` from the currently
installed `.access`; then starts Vaultwarden and Caddy. Restore
preflight does not require DNS, mDNS, HTTPS, or the configured hostname to be
reachable. The restored database and Caddy CA are verified locally before
Vaultwarden is started; network readiness is not part of restore. This preserves a
byte-for-byte snapshot check before Vaultwarden can legitimately write to the
restored SQLite database during startup.
Backups do not contain access configuration or the appliance `Caddyfile`, so
the current hostname, mDNS/external-DNS choice, and any Nova/user Caddy routes
are preserved. Older backups containing a Caddyfile remain accepted, but that
file is ignored. Existing local backup generations are also preserved.
The selected backup's Caddy root CA is restored and re-exported so clients that
already trust that CA remain valid.

If the current DNS, mDNS, LAN address, or HTTPS endpoint is not ready, restore
still reports successful data and CA recovery because it does not use network
readiness as a restore result. It never configures external DNS. After completing
the network configuration, use `vwctl status` and verify the configured HTTPS
URL from a client that trusts the exported root CA.

There is no automatic pre-restore backup or automatic rollback after data
replacement begins. Keep a separate verified copy. Only backups created by
this appliance with `backup_schema=1` are accepted. For a foreign Vaultwarden
installation, use Vaultwarden's supported export/import path and explicitly
transfer any other required data instead of feeding foreign files to this
restore command.

A real restore from an appliance backup has been validated on Atlas: the
restored account login succeeded, the Caddy root CA fingerprint exactly matched
its pre-removal value, and post-restore appliance verification passed. A
complete disaster-recovery exercise starting from a freshly flashed SD card
remains pending.

## Last-resort manual recovery

**Preferred recovery:** `sudo vwctl restore`

**Last-resort recovery:** manually extract a verified appliance backup and
migrate its data into a normal new Vaultwarden installation. This fallback does
not require GitHub, this repository, `bootstrap.sh`, `vwctl`, the appliance
installer, Caddy, DNS, or mDNS after the archive and its adjacent checksum have
been obtained. It uses ordinary SHA-256, gzip/tar, SQLite, persistent files,
and standard PEM certificate/private-key material.

Manual extraction does not perform the appliance restore's strict checks for
duplicate or unsafe member names, unexpected file types, manifest/schema
consistency, or appliance identity. Use only a backup whose source you trust;
the checksum detects changes or corruption, not a malicious original archive.
Never extract an untrusted archive into `/`, `/opt`, or a live application
directory.

### Verify and extract into an empty directory

Set `ARCHIVE` to the obtained archive. Its `.sha256` file must be beside it and
must retain the appliance-generated filename recorded inside the checksum:

```bash
ARCHIVE=/path/to/vaultwarden-appliance-YYYYMMDD-HHMMSS.tar.gz
CHECKSUM="${ARCHIVE}.sha256"
RECOVERY_DIR="${PWD}/vaultwarden-manual-recovery"

cd -- "$(dirname -- "${ARCHIVE}")"
sha256sum --check --strict -- "$(basename -- "${CHECKSUM}")"
tar --list --verbose --gzip --file "$(basename -- "${ARCHIVE}")"

# RECOVERY_DIR must not already exist; stop if mkdir reports an error.
mkdir --mode=0700 -- "${RECOVERY_DIR}"
tar --extract --gzip --file "$(basename -- "${ARCHIVE}")" \
  --directory "${RECOVERY_DIR}" \
  --no-same-owner --no-same-permissions --delay-directory-restore

RECOVERY_ROOT="${RECOVERY_DIR}/vaultwarden-appliance-backup"
```

Before extraction, inspect the verbose listing. Every member in the current
format must be a regular file or directory below
`vaultwarden-appliance-backup/`; stop if it contains an absolute path, `..`, a
link, device, FIFO, or any other unexpected member.

The schema-1 archive has these recovery-relevant locations:

```text
vaultwarden-appliance-backup/
  manifest
  vaultwarden/
    db.sqlite3                    # consistent SQLite snapshot
    data/                         # remaining persistent /data contents
      attachments/               # when attachments existed
      sends/                     # when file-backed sends existed
      ...                         # keys and other persistent files, as present
  caddy/
    data/caddy/pki/authorities/local/root.crt
    data/caddy/pki/authorities/local/root.key
    data/caddy/pki/authorities/local/intermediate.crt
    data/caddy/pki/authorities/local/intermediate.key
    ...                           # complete persistent Caddy data/config state
  appliance/                      # selected appliance metadata/configuration
```

The `manifest` identifies `backup_schema=1`, versions, creation time,
architecture, and the top-level content groups, but it is not a complete path
inventory or a replacement for these recovery instructions. `.access` is
deliberately absent because a recovered installation supplies its own current
hostname and access configuration.

### Recover Vaultwarden into a normal installation

First verify the independent SQLite snapshot. A successful check prints
exactly `ok`:

```bash
sqlite3 "${RECOVERY_ROOT}/vaultwarden/db.sqlite3" 'PRAGMA integrity_check;'
```

Create a normal new Vaultwarden installation using upstream instructions and
identify its persistent `/data` directory. Then:

1. Stop Vaultwarden completely. Never replace a running SQLite database.
2. Back up or move aside the new installation's generated data and prepare an
   empty target data directory.
3. Copy the complete contents of `${RECOVERY_ROOT}/vaultwarden/data/` into that
   target. Do not select only familiar filenames: this directory preserves all
   ordinary persistent Vaultwarden files and directories that existed, except
   the database and explicitly excluded transient files.
4. Copy `${RECOVERY_ROOT}/vaultwarden/db.sqlite3` to `db.sqlite3` at the root of
   the target data directory.
5. Ensure `db.sqlite3-wal` and `db.sqlite3-shm` are absent before startup. The
   backup intentionally contains neither, and stale files from another running
   instance must not be copied.
6. Set ownership and permissions required by the new deployment. The database
   and private key material must remain restricted; files extracted with
   `--no-same-owner` intentionally do not retain the old system's numeric
   owner.
7. Start the new Vaultwarden instance and verify account login plus any
   attachments and sends.

The archive maps the appliance's remaining Vaultwarden `/data` tree directly
under `vaultwarden/data/`. Thus attachments are recovered from
`vaultwarden/data/attachments/`, file-backed sends from
`vaultwarden/data/sends/`, and RSA keys or other required persistent state from
their unchanged relative locations when they existed in the source data.
Always migrate the whole directory. Database-only recovery can lose
file-backed attachments, sends, keys, or other persistent state.

The backup excludes the live `db.sqlite3`, its WAL/SHM files, old built-in
`db_*.sqlite3` snapshots, and `tmp/` from that data tree because the separate
`vaultwarden/db.sqlite3` is the consistent snapshot created by Vaultwarden's
built-in backup command.

### Preserve the Caddy trust anchor

The appliance backup preserves the four-file Caddy CA identity so existing
clients can continue trusting the same private trust anchor. Hostname-specific
leaf/server certificates are disposable and are intentionally discarded by the
appliance restore; Caddy issues a fresh leaf for the current `.access`
hostname.

The backed-up CA identity files are:

```bash
CA_CERT="${RECOVERY_ROOT}/caddy/data/caddy/pki/authorities/local/root.crt"
CA_KEY="${RECOVERY_ROOT}/caddy/data/caddy/pki/authorities/local/root.key"
CA_INTERMEDIATE_CERT="${RECOVERY_ROOT}/caddy/data/caddy/pki/authorities/local/intermediate.crt"
CA_INTERMEDIATE_KEY="${RECOVERY_ROOT}/caddy/data/caddy/pki/authorities/local/intermediate.key"

openssl x509 -in "${CA_CERT}" -noout -subject -issuer -sha256 -fingerprint
openssl pkey -in "${CA_KEY}" -check -noout
cmp <(openssl x509 -in "${CA_CERT}" -pubkey -noout) \
    <(openssl pkey -in "${CA_KEY}" -pubout)
```

The appliance requires all four CA identity files above. The final command is
silent and exits successfully only when the root certificate and private key
match. The CA private keys are highly sensitive: keep the recovery
directory mode `0700`, never publish or casually copy the key, and do not use
insecure TLS workarounds. Manual recovery should restore the four CA identity
files only; do not restore old hostname-specific leaf certificates. The current
`.access` hostname remains authoritative.

The existing manifest is sufficient to identify schema 1 and its top-level
groups, but not to teach this procedure if all project documentation has
disappeared. A future backup format should therefore consider embedding a
small plain-text `RECOVERY.txt`; release 0.1.4 does not add or require one.

## Security and scope

- The appliance is LAN-only and has no public Internet exposure feature.
- Caddy is the only LAN-facing service and publishes only TCP port 443.
- TCP port 80 is neither published nor required.
- Vaultwarden's HTTP port is available only on the internal Docker network.
- HTTPS uses Caddy's internal CA; Let's Encrypt and public ACME are out of scope.
- Router, DHCP, static-IP, public DNS, and dynamic-DNS configuration are out of
  scope.
- Synology, cloud, S3, NAS, and other external backup integrations are not
  included.
- `VWBACKUP` USB media and backup archives are not encrypted.

The appliance favors data safety, predictable behavior, transparent standard
components, and narrowly scoped automation.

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

## Optional email alerts and monthly report

Email is an optional appliance module, installed by the same installer and curl
bootstrap. It uses the existing recovery-stick convention: a **USB disk** labeled
`INFRA-RECOVERY` (also accepts the earlier `NOVA-RECOVERY` label), with settings at
`secrets/vaultwarden-mail.conf`. This recovery medium is distinct from the
`VWBACKUP` backup filesystem. No new download, import command or interactive mail
question is required.

During installation or an installer rerun:

- A single connected recovery stick with complete, valid mail settings is
  imported automatically into `/opt/vaultwarden/.mail.conf` (root:root, `0600`).
- If the file is missing, the installer creates an unfilled template on the
  stick. The public template is also in `examples/vaultwarden-mail.conf`.
- An absent stick, incomplete/invalid settings, ambiguous media, an unwritable
  stick or unavailable optional dependencies never block appliance installation.
  Existing local mail settings are preserved when no valid replacement is found.
- Only an unambiguous, non-system USB disk with a recovery label is used. Existing
  mounts are reused; otherwise a temporary mount uses `nodev,nosuid,noexec` and is
  unmounted afterwards. No partitioning, formatting or disk erasure occurs.

Configuration is a strict data format, **never sourced as shell code**. Do not
quote values. Passwords may contain literal spaces, `=`, `#`, `$` and other
printable characters. The `secrets/` directory must be root-owned with mode `0700`,
and its mail file root-owned with mode `0600`. Keep the recovery stick secure:
these credentials are stored in plaintext. Prefer a dedicated SMTP app password.
SMTP requires verified TLS (`starttls` or `tls`); plaintext SMTP is unsupported.
The template defaults to GMX's `mail.gmx.net`, port `587`, STARTTLS; fill in the
full GMX address (including `@gmx.ch` when applicable), password, sender and
recipient. `MAIL_ALERTS` and `MAIL_MONTHLY_REPORT` independently accept `yes`/`no`.

The report starts with **“Keine Aktion nötig”** or a concrete action list, then
shows all of the following:

- Installed appliance, Vaultwarden and Caddy versions and available appliance /
  container updates. Remote version checks are cached for at most 24 hours.
  Failed checks are reported as unknown, not as “up to date”.
- A required reboot when Debian signals `/run/reboot-required`.
- Vaultwarden/Caddy container state and a local `/alive` HTTPS probe with the
  exported Caddy CA explicitly trusted. This does not test a remote LAN/VPN client.
- Disk utilization and free space; action is required at 90% utilization or less
  than 1 GiB free on `/` or the appliance filesystem.
- Last verified local backup success, latest attempt, overall backup result and
  daily backup-timer state. Local success tracking begins with the next backup
  after installing the module; old archive existence alone is not called verified.
- Configured USB presence, last verified USB success, last USB result/reason and
  free space when available. Unmounted sticks are never mounted by mail checks:
  the free-space value from the most recent backup is shown with its timestamp.
  Missing history and backups older than 36 hours require attention. Reconnecting
  a stick does not clear a failed copy; media replacement is suggested only as a
  response to recurring media errors, not mere absence.

Checks run every 15 minutes, initially five minutes after boot. An alert is sent
for newly observed problem categories; a recovery message is sent when they
clear. Unchanged problems produce no repeated emails. Failed delivery leaves the
notification pending for the next check. Updates, reboot and storage maintenance
are recommendations only; the module does not apply them automatically.

The monthly report runs on the **first day at 09:00 local system time**. The timer
catches up after downtime. Failed monthly deliveries retry hourly; successful
monthly reports are deduplicated per calendar month. This is a snapshot with
backup history, not a month-long availability statistic.

```bash
sudo vwctl mail status
sudo vwctl mail preview
sudo vwctl mail test
```

These operations also appear in the `vwctl` menu. `preview` gathers the report
without sending it; `test` sends it to the configured recipient. Installation does
not send a test email automatically. An enabled timer may send a real alert once
it detects an actionable condition. No SMTP credentials are printed in commands,
reports or SMTP errors. SMTP failures cannot change backup success: the backup
only records a small local outcome file and performs no email/network work.
An entirely offline or powered-off appliance cannot send its own alerts.

Mail settings and notification state are kept outside backup archives; after a
restore, rerun the installer with the recovery stick connected to provision mail
again. Removing the appliance stops/removes its mail timers and helper, deletes
local mail settings with the appliance directory, and preserves the recovery stick.
