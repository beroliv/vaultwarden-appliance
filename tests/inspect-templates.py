#!/usr/bin/env python3
"""Optional real Docker CLI template checks; Python stdlib, no Docker daemon.

DOCKER_CLI=/path/to/docker python3 tests/inspect-templates.py
"""
import http.server
import json
import os
from pathlib import Path
import re
import shutil
import socketserver
import subprocess
import tempfile
import threading

cli = os.environ.get('DOCKER_CLI') or shutil.which('docker')
if not cli:
    raise SystemExit('Set DOCKER_CLI to a Docker CLI executable (no daemon needed).')
source = (Path(__file__).resolve().parent.parent / 'vwctl').read_text()
block = source.split('running_image_config_metadata() {', 1)[1].split('\ncaddy_publishes_only_https()', 1)[0]
templates = re.findall(r"'({{[^\n]+}})'", block)
assert len(templates) == 4, 'Expected descriptor/store/platform/container templates'
descriptor_template, _, platform_template, container_template = templates
cleanup_block = source.split('cleanup_container_candidate() {', 1)[1].split('\ncleanup_image_candidate()', 1)[0]
cleanup_template, = re.findall(r"'({{[^\n]+}})'", cleanup_block)
DIGEST = 'sha256:' + 'a' * 64
MANIFEST = 'application/vnd.oci.image.manifest.v1+json'
INDEX = 'application/vnd.oci.image.index.v1+json'
fixtures = {
    'vaultwarden': {'ImageManifestDescriptor': {'mediaType': MANIFEST, 'digest': DIGEST,
                    'platform': {'architecture': 'arm64', 'os': 'linux'}}},
    'caddy': {'ImageManifestDescriptor': {'mediaType': MANIFEST, 'digest': DIGEST,
              'platform': {'architecture': 'arm64', 'os': 'linux', 'variant': 'v8'}}},
    'missing': {},
    'image': {'Id': DIGEST, 'Descriptor': {'digest': DIGEST, 'mediaType': INDEX}},
    'classic': {'Id': DIGEST, 'Os': 'linux', 'Architecture': 'arm64'},
    'cleanup-old': {'Name': '/old_vaultwarden', 'State': {'Status': 'exited'},
                    'Config': {'Image': 'vaultwarden/server:latest', 'Labels': {
                        'com.docker.compose.project.working_dir': '/opt/vaultwarden',
                        'com.docker.compose.service': 'vaultwarden'}},
                    'Mounts': [{'Type': 'bind', 'Source': '/opt/vaultwarden/data/vaultwarden',
                                'Destination': '/data'}]},
    'cleanup-foreign': {'Name': '/other', 'State': {'Status': 'exited'},
                        'Config': {'Image': 'nginx:latest', 'Labels': None}, 'Mounts': []},
}

class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        if self.path == '/_ping':
            body = b'OK'
        elif self.path.endswith('/json'):
            name = self.path.split('/')[-2]
            body = json.dumps(fixtures[name]).encode()
        else:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header('API-Version', '1.52')
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        if self.command != 'HEAD':
            self.wfile.write(body)

with tempfile.TemporaryDirectory(prefix='vwctl-inspect-') as directory:
    sock = str(Path(directory) / 'docker.sock')
    with socketserver.UnixStreamServer(sock, Handler) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        env = dict(os.environ, DOCKER_API_VERSION='1.52')
        cases = [
            ('ARM64 without optional variant (Nova Vaultwarden)', 'container', 'vaultwarden', container_template, f'{MANIFEST} {DIGEST} linux/arm64'),
            ('ARM64 with v8 variant (Nova Caddy)', 'container', 'caddy', container_template, f'{MANIFEST} {DIGEST} linux/arm64/v8'),
            ('missing container descriptor', 'container', 'missing', container_template, ''),
            ('containerd image descriptor', 'image', 'image', descriptor_template, f'{INDEX} {DIGEST}'),
            ('classic image without descriptor', 'image', 'classic', descriptor_template, ''),
            ('classic image without variant', 'image', 'classic', platform_template, 'linux/arm64'),
            ('cleanup: Compose labels and bind mounts', 'container', 'cleanup-old', cleanup_template,
             '/old_vaultwarden\nexited\n/opt/vaultwarden\nvaultwarden\nvaultwarden/server:latest\nbind|/opt/vaultwarden/data/vaultwarden|/data'),
            ('cleanup: unrelated container without labels', 'container', 'cleanup-foreign', cleanup_template,
             '/other\nexited\n\n\nnginx:latest'),
        ]
        failed = False
        for name, kind, fixture, template, expected in cases:
            result = subprocess.run([cli, '--host', 'unix://' + sock, kind, 'inspect', '--format', template, fixture],
                                    env=env, text=True, capture_output=True)
            if result.returncode != 0 or result.stdout.strip() != expected:
                failed = True
                print(f'FAIL: {name}\n{result.stderr}{result.stdout}')
            else:
                print('PASS: ' + name)
        server.shutdown()
        if failed:
            raise SystemExit(1)
