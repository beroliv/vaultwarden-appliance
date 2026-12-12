INFRA-RECOVERY
==============

Example layout of the existing recovery USB stick.
Filesystem label: INFRA-RECOVERY (legacy NOVA-RECOVERY is also accepted).
Use a separate USB disk; ext4 supports the required Linux permissions.

secrets/
    vaultwarden-mail.conf  SMTP configuration read by the appliance installer.
    secrets.env           Placeholder for existing infrastructure secrets.

ssh/
    authorized_keys       Placeholder for existing infrastructure SSH public keys.

backup/
    adguard/              Existing infrastructure recovery data.
    caddy/
    syncthing/
    wg-easy/
    wg-easy2/

Only secrets/vaultwarden-mail.conf is imported by vaultwarden-appliance.
Other files are part of the surrounding infrastructure and are not managed here.
The backup directories contain empty .gitkeep files to preserve their layout.
They do not contain actual backups. Never overwrite existing recovery data with
this example. No SSH private keys, passwords or real backup data are included.

Copy the mail template to the stick and fill it in there, outside the repository.
Use root:root ownership, mode 0700 for secrets/ and 0600 for its files.

If the stick or complete mail settings are unavailable, appliance installation
continues without email; existing local mail settings remain intact.

Full layout and behavior: docs/RECOVERY-STICK.md in the project repository.
