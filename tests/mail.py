#!/usr/bin/env python3
"""Offline behavior tests; no SMTP, real USB mount or appliance changes."""
import contextlib
import importlib.machinery
import importlib.util
import io
import json
import os
from pathlib import Path
import smtplib
import stat
import tempfile
import time
import unittest
from unittest.mock import Mock, patch

SOURCE = Path(__file__).resolve().parents[1]
loader = importlib.machinery.SourceFileLoader('appliance_mail', str(SOURCE / 'libexec/mail'))
spec = importlib.util.spec_from_loader(loader.name, loader)
mail = importlib.util.module_from_spec(spec)
loader.exec_module(mail)
CONFIG = mail.TEMPLATE.replace('SMTP_USER=\n', 'SMTP_USER=test@gmx.ch\n').replace(
    'SMTP_PASSWORD=\n', 'SMTP_PASSWORD=secret=$ # literal spaces\n').replace(
    'MAIL_FROM=\n', 'MAIL_FROM=test@gmx.ch\n').replace('MAIL_TO=\n', 'MAIL_TO=recipient@example.org\n')


class MailTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.addCleanup(self.temp.cleanup)
        self.patches = [patch.object(mail, 'ROOT', self.root)]
        # Simulate root ownership only. File type and permission checks remain real.
        fstat, lstat = os.fstat, Path.lstat
        def root_stat(meta):
            fields = list(meta)
            fields[4] = 0
            return os.stat_result(fields)
        self.patches += [patch.object(mail.os, 'fstat', side_effect=lambda fd: root_stat(fstat(fd))),
                         patch.object(Path, 'lstat', lambda p: root_stat(lstat(p)))]
        for item in self.patches:
            item.start()
            self.addCleanup(item.stop)
        self.config = mail.parse_config(CONFIG)

    def write(self, path, text):
        path.write_text(text)
        path.chmod(0o600)

    def test_literal_password_never_executed(self):
        config = mail.parse_config(CONFIG.replace('secret=$ # literal spaces', '$(touch /tmp/mail-should-not-execute)=#'))
        self.assertEqual(config['SMTP_PASSWORD'], '$(touch /tmp/mail-should-not-execute)=#')
        self.assertFalse(Path('/tmp/mail-should-not-execute').exists())

    def test_reject_incomplete_duplicate_unknown_and_header_injection(self):
        for value in [mail.TEMPLATE, CONFIG + 'SMTP_USER=second\n', CONFIG + 'UNEXPECTED=yes\n',
                      CONFIG.replace('test@gmx.ch', 'test@gmx.ch\nBcc: bad@example.com'),
                      CONFIG.replace('SMTP_SECURITY=starttls', 'SMTP_SECURITY=none'),
                      CONFIG.replace('SMTP_PORT=587', 'SMTP_PORT=0')]:
            with self.subTest(value=value), self.assertRaises(mail.MailError):
                mail.parse_config(value)

    def test_secret_permissions_and_symlink(self):
        path = self.root / 'conf'
        self.write(path, CONFIG)
        self.assertEqual(mail.read_file(path, private=True), CONFIG)
        path.chmod(0o644)
        with self.assertRaises(mail.MailError):
            mail.read_file(path, private=True)
        link = self.root / 'link'
        link.symlink_to(path)
        with self.assertRaises(OSError):
            mail.read_file(link, private=True)

    def recovery(self, mount):
        return patch.object(mail, 'recovery_stick', lambda: contextlib.nullcontext(mount))

    def test_no_stick_preserves_local_config(self):
        self.write(self.root / mail.CONFIG_NAME, CONFIG)
        with self.recovery(None):
            mail.install_config()
        self.assertEqual((self.root / mail.CONFIG_NAME).read_text(), CONFIG)

    def test_blank_template_and_import_and_incomplete_preserves_existing(self):
        stick = self.root / 'stick'
        stick.mkdir(mode=0o700)
        with self.recovery(stick):
            mail.install_config()
        source = stick / 'secrets' / mail.RECOVERY_NAME
        self.assertEqual(source.read_text(), mail.TEMPLATE)
        self.assertEqual(stat.S_IMODE(source.stat().st_mode), 0o600)
        self.assertFalse((self.root / mail.CONFIG_NAME).exists())
        self.write(source, CONFIG)
        with self.recovery(stick):
            mail.install_config()
        self.assertEqual((self.root / mail.CONFIG_NAME).read_text(), CONFIG)
        self.assertEqual(stat.S_IMODE((self.root / mail.CONFIG_NAME).stat().st_mode), 0o600)
        self.write(source, mail.TEMPLATE)
        with self.recovery(stick):
            mail.install_config()
        self.assertEqual((self.root / mail.CONFIG_NAME).read_text(), CONFIG)

    def test_recovery_secrets_symlink_rejected(self):
        stick = self.root / 'stick'
        stick.mkdir()
        (stick / 'secrets').symlink_to(self.root, target_is_directory=True)
        with self.recovery(stick):
            mail.install_config()
        self.assertFalse((self.root / mail.RECOVERY_NAME).exists())

    def test_no_mount_without_unique_usb_recovery_label(self):
        with patch.object(mail, 'inventory', return_value=[]), patch.object(mail, 'run') as run:
            with mail.recovery_stick() as mount:
                self.assertIsNone(mount)
            run.assert_not_called()
        disk = {'name': '/dev/example', 'type': 'disk', 'tran': 'usb', 'children': [
            {'name': '/dev/example1', 'label': 'INFRA-RECOVERY', 'mountpoints': []},
            {'name': '/dev/example2', 'label': 'NOVA-RECOVERY', 'mountpoints': []}]}
        with patch.object(mail, 'inventory', return_value=[disk]), self.assertRaises(mail.MailError):
            with mail.recovery_stick():
                self.fail('Ambiguous stick must not be used')
        disk['children'] = [dict(disk['children'][0], mountpoints=['/'])]
        with patch.object(mail, 'inventory', return_value=[disk]):
            with mail.recovery_stick() as mount:
                self.assertIsNone(mount)

    def test_unmount_failure_never_deletes_mounted_contents(self):
        mount = self.root / 'mount'
        mount.mkdir()
        (mount / 'keep').write_text('important')
        disk = {'name': '/dev/example', 'type': 'disk', 'tran': 'usb',
                'label': 'INFRA-RECOVERY', 'mountpoints': []}
        with patch.object(mail, 'inventory', return_value=[disk]), \
             patch.object(mail.tempfile, 'mkdtemp', return_value=str(mount)), \
             patch.object(mail, 'run', side_effect=[(0, ''), (1, '')]), \
             self.assertRaises(mail.MailError):
            with mail.recovery_stick() as got:
                self.assertEqual(got, mount)
        self.assertEqual((mount / 'keep').read_text(), 'important')

    def test_alert_dedup_and_recovery_and_failed_delivery_retry(self):
        with patch.object(mail, 'send') as send:
            mail.deliver(self.config, 'check', {'disk': 'Free disk space'}, [])
            send.assert_called_once()
            mail.deliver(self.config, 'check', {'disk': 'Still low; different free count'}, [])
            self.assertEqual(send.call_count, 1)
            mail.deliver(self.config, 'check', {}, [])
            self.assertEqual(send.call_count, 2)
            self.assertIn('Entwarnung', send.call_args.args[1])
            send.side_effect = smtplib.SMTPException('private response')
            with self.assertRaises(smtplib.SMTPException):
                mail.deliver(self.config, 'check', {'usb': 'Missing'}, [])
            self.assertEqual(mail.read_json(self.root / '.mail-state.json')['issues'], {})
            send.side_effect = None
            mail.deliver(self.config, 'check', {'usb': 'Missing'}, [])
            self.assertEqual(mail.read_json(self.root / '.mail-state.json')['issues'], {'usb': 'Missing'})

    def test_unknown_checks_do_not_send_false_recovery(self):
        previous = {'container-updates': 'Install updates', 'appliance-update': 'Update appliance',
                    'usb-missing': 'Connect USB'}
        with patch.object(mail, 'send') as send:
            mail.deliver(self.config, 'check', previous, [])
            mail.deliver(self.config, 'check', {'update-check': 'Unknown registry',
                         'appliance-update-check': 'Unknown source', 'usb-check': 'Unknown USB'}, [])
            self.assertNotIn('BEHOBEN', send.call_args.args[2])
            state = mail.read_json(self.root / '.mail-state.json')
            for key in previous:
                self.assertIn(key, state['issues'])
            mail.deliver(self.config, 'check', {}, [])
            self.assertIn('Entwarnung', send.call_args.args[1])

    def test_monthly_once_and_independent_of_alerts(self):
        with patch.object(mail, 'send') as send:
            mail.deliver(self.config, 'monthly', {'disk': 'Low'}, [])
            mail.deliver(self.config, 'monthly', {'disk': 'Low'}, [])
            self.assertEqual(send.call_count, 1)
            # Monthly delivery does not suppress the separate alert.
            mail.deliver(self.config, 'check', {'disk': 'Low'}, [])
            self.assertEqual(send.call_count, 2)
            config = dict(self.config, MAIL_ALERTS='no', MAIL_MONTHLY_REPORT='no')
            mail.deliver(config, 'check', {'other': 'new'}, [])
            mail.deliver(config, 'monthly', {}, [])
            self.assertEqual(send.call_count, 2)

    def test_tls_verified_starttls_before_login(self):
        smtp = Mock()
        smtp.__enter__ = Mock(return_value=smtp)
        smtp.__exit__ = Mock(return_value=False)
        with patch.object(mail.smtplib, 'SMTP', return_value=smtp), \
             patch.object(mail.ssl, 'create_default_context', return_value='verified-context'):
            mail.send(self.config, 'Test', 'No secrets')
        self.assertLess([c[0] for c in smtp.method_calls].index('starttls'),
                        [c[0] for c in smtp.method_calls].index('login'))
        smtp.starttls.assert_called_once_with(context='verified-context')
        message = smtp.send_message.call_args.args[0]
        self.assertNotIn(self.config['SMTP_PASSWORD'], message.as_string())

    def test_backup_success_survives_later_failure(self):
        with patch.object(mail.time, 'time', return_value=100):
            mail.backup_result(0, 1)
        with patch.object(mail.time, 'time', return_value=200):
            mail.backup_result(1, 0)
        record = mail.read_json(self.root / '.mail-backup.json')
        self.assertEqual(record, {'attempt': 200, 'success': 100, 'result': 'error'})
        with patch.object(mail.time, 'time', return_value=300):
            mail.backup_result(1, 1)  # Local verified; USB/retention failed.
        record = mail.read_json(self.root / '.mail-backup.json')
        self.assertEqual(record['success'], 300)
        self.assertEqual(record['result'], 'error')

    def test_update_unknown_does_not_report_all_clear_and_caches(self):
        self.write(self.root / '.appliance-version', '1.1.0\n')
        with patch.object(mail, 'run', return_value=(1, '[WARN] unavailable')), \
             patch.object(mail, 'remote_version', side_effect=OSError):
            result = mail.update_status(time.time())
        self.assertIn('update-check', result['issues'])
        self.assertIn('appliance-update-check', result['issues'])
        with patch.object(mail, 'run') as run:
            self.assertEqual(mail.update_status(time.time()), result)
            run.assert_not_called()

    def test_updates_available_and_semver(self):
        self.write(self.root / '.appliance-version', '1.1.0\n')
        with patch.object(mail, 'run', return_value=(0, '[UPDATE] Caddy: update available')), \
             patch.object(mail, 'remote_version', return_value='1.10.0'):
            result = mail.update_status(time.time())
        self.assertIn('container-updates', result['issues'])
        self.assertIn('appliance-update', result['issues'])

    def test_usb_missing_readonly_and_historical_failure(self):
        self.write(self.root / '.backup-device', 'filesystem_uuid=1234-ABCD\nfilesystem_label=VWBACKUP\n')
        self.write(self.root / '.usb-backup-status', '# Vaultwarden Appliance USB status\nuuid=1234-ABCD\nstate=error\nreason=checksum\nchecked=200\nsuccess=100\nboot_id=x\n')
        with patch.object(mail, 'inventory', return_value=[]):
            issues, details = mail.usb_status()
        self.assertIn('usb-missing', issues)
        self.assertIn('usb-backup', issues)
        self.assertIn('usb-stale', issues)
        device = {'uuid': '1234-ABCD', 'label': 'VWBACKUP', 'fstype': 'exfat', 'ro': True}
        with patch.object(mail, 'inventory', return_value=[device]):
            issues, _ = mail.usb_status()
        self.assertIn('schreibgeschuetzt', issues['usb-readonly'])
        device.update(ro=False, mountpoints=[])
        with patch.object(mail, 'inventory', return_value=[device]):
            issues, details = mail.usb_status()
        self.assertNotIn('usb-missing', issues)
        self.assertIn('usb-backup', issues)  # Reconnect cannot erase a failed copy.
        self.assertTrue(any('nicht ermittelt' in line for line in details))

    def test_full_snapshot_actions_reboot_versions_backup_and_services(self):
        now = time.time()
        self.write(self.root / '.access', 'mode=mdns\nhostname=vaultwarden.local\n')
        self.write(self.root / '.mail-backup.json', json.dumps({'success': now, 'attempt': now, 'result': 'ok'}))
        reboot = self.root / 'reboot-required'
        reboot.touch()
        calls = []
        def run(args, timeout=20):
            calls.append(args)
            if args[0] == 'docker':
                return 0, json.dumps({'Running': True})
            if args[0] == 'curl':
                return 0, ''
            if args[0] == 'systemctl':
                return 0, 'active'
            return 0, 'Vaultwarden Appliance: 1.2.0\nVaultwarden: 1.35.0\nCaddy: 2.10.0'
        disk = type('Disk', (), {'total': 10 * 2**30, 'free': 8 * 2**30})()
        with patch.object(mail, 'REBOOT_REQUIRED', reboot), \
             patch.object(mail, 'run', side_effect=run), \
             patch.object(mail.shutil, 'disk_usage', return_value=disk), \
             patch.object(mail, 'update_status', return_value={'issues': {}, 'checked': now,
                               'appliance': 'installiert 1.2.0', 'containers': 'aktuell'}):
            issues, details = mail.collect(now)
            self.assertEqual(set(issues), {'reboot'})
            body = mail.render(issues, details)
            for field in ('VERSIONEN UND UPDATES', 'NEUSTART', 'DIENSTE UND ERREICHBARKEIT',
                          'SPEICHER', 'LOKALES BACKUP', 'USB-BACKUP'):
                self.assertIn(field, body)
            curl = next(args for args in calls if args[0] == 'curl')
            self.assertIn('--cacert', curl)
            self.assertNotIn('--insecure', curl)
            reboot.unlink()
            issues, _ = mail.collect(now)
            self.assertEqual(issues, {})
            disk.free = 100
            issues, _ = mail.collect(now)
            self.assertIn('space-/', issues)

    def test_usb_free_space_snapshot_preserved_and_used_without_mount(self):
        self.write(self.root / '.backup-device', 'filesystem_uuid=1234-ABCD\nfilesystem_label=VWBACKUP\n')
        mail.backup_result(0, 1, usb_free=123, usb_uuid='1234-ABCD')
        mail.backup_result(0, 1)  # Missing USB on later run retains historical sample.
        record = mail.read_json(self.root / '.mail-backup.json')
        self.assertEqual(record['usb_free'], 123)
        device = {'uuid': '1234-ABCD', 'label': 'VWBACKUP', 'fstype': 'exfat', 'ro': False, 'mountpoints': []}
        with patch.object(mail, 'inventory', return_value=[device]):
            issues, details = mail.usb_status()
        self.assertIn('usb-space', issues)
        self.assertTrue(any('beim letzten Backup' in line for line in details))

    def test_missing_configuration_no_network_and_backup_record_independent(self):
        (self.root / '.vaultwarden-appliance').touch()
        with patch.object(mail.os, 'geteuid', return_value=0), \
             patch.object(mail, 'run') as run, patch.object(mail, 'send') as send:
            for command in ('status', 'check', 'monthly'):
                with patch.object(mail.sys, 'argv', ['mail', command]), contextlib.redirect_stdout(io.StringIO()):
                    mail.main()
            run.assert_not_called()
            send.assert_not_called()
            with patch.object(mail.sys, 'argv', ['mail', 'backup-result', '0', '1']):
                mail.main()
            self.assertEqual(mail.read_json(self.root / '.mail-backup.json')['result'], 'ok')
            run.assert_not_called()
            send.assert_not_called()

    def test_report_has_actions_and_all_agreed_fields(self):
        self.assertIn('keine Aktion noetig', mail.render({}, []))
        body = mail.render({'reboot': 'Neustart einplanen'}, ['VERSIONEN', 'SPEICHER', 'LOKALES BACKUP', 'USB-BACKUP'])
        self.assertIn('AKTION ERFORDERLICH', body)
        self.assertIn('Neustart einplanen', body)
        for field in ('VERSIONEN', 'SPEICHER', 'LOKALES BACKUP', 'USB-BACKUP'):
            self.assertIn(field, body)


if __name__ == '__main__':
    unittest.main()
