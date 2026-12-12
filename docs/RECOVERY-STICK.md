# Recovery USB stick

The [example stick](../examples/recovery-stick/) mirrors the existing recovery
layout. It contains an unfilled mail configuration, empty placeholders for
infrastructure settings and SSH public keys, and empty backup directories.
It does not contain credentials, private keys or actual backups.

## Layout

The filesystem label is **`INFRA-RECOVERY`**. The legacy label `NOVA-RECOVERY`
is also accepted. Use a separate USB disk; ext4 supports the required Linux
ownership and permissions.

```text
INFRA-RECOVERY/
├── README.txt
├── secrets/
│   ├── secrets.env
│   └── vaultwarden-mail.conf
├── ssh/
│   └── authorized_keys
└── backup/
    ├── adguard/
    ├── caddy/
    ├── syncthing/
    ├── wg-easy/
    └── wg-easy2/
```

`secrets.env`, `ssh/` and the directories under `backup/` belong to the existing
infrastructure recovery workflow. Depending on the services in use, actual
recovery data may include `AdGuardHome.yaml`, Syncthing's `config.xml`, `cert.pem`
and `key.pem`, or WireGuard's `wg0.conf` and `wg-easy.db`. Their contents are
specific to the installation; this example does not generate or restore them.
The `.gitkeep` files only preserve empty directories in Git.

**This appliance imports only `secrets/vaultwarden-mail.conf`.** It does not
consume, replace or configure the other infrastructure files.

## Prepare the mail configuration

On an existing recovery stick, keep all existing contents. Copy only
[`secrets/vaultwarden-mail.conf`](../examples/recovery-stick/secrets/vaultwarden-mail.conf)
if it is not already present, then fill it in directly on the stick. The earlier
single-file template at `examples/vaultwarden-mail.conf` remains available too.
Do not replace existing files with the empty placeholders or commit filled-in
credentials to this repository.

Use `root:root` ownership, mode `0700` for `secrets/`, and mode `0600` for its
files. The mail template contains GMX server defaults; provide the full SMTP
username, password, sender and recipient. Values are data, not shell commands,
and must be entered without quotes. Prefer a dedicated SMTP app password.

## Installer behavior

- A single connected recovery stick with complete, valid mail settings is
  imported automatically during the normal installation or installer rerun.
- If the mail file is absent, the installer creates an unfilled template on a
  writable stick. Existing files are not replaced by a blank template.
- Missing/unusable media or incomplete settings do not block installation.
  Existing local mail settings are preserved when no valid replacement is found.
- Multiple recovery candidates are not guessed. The installer does not format,
  partition or erase media. It unmounts only a temporary mount it created itself.

There is no separate recovery-stick installer or import command.

## Backup stick versus recovery stick

The recovery stick supplies configuration. The separate **`VWBACKUP`** exFAT
filesystem stores verified appliance backups under its root-level `backups/`
directory. That is a different layout from the infrastructure `backup/`
directory shown above. Appliance backup and restore are available in `vwctl`.

See the [operations guide](OPERATIONS.md) for the detailed backup and restore
workflow, and the [main README](../README.md) for installation.
