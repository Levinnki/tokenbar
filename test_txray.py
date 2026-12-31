"""Only synthetic configs, a temporary Txray directory and a stand-in validator."""
from pathlib import Path
import json
import socket
import subprocess
import tempfile
import unittest


class TxrayTests(unittest.TestCase):
    def test_settings_flow(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            core = root / 'Core' / 'xray'
            core.parent.mkdir()
            core.write_text('''#!/bin/sh
test "$1 $2 $3" = "run -test -c" || exit 2
if grep -q "invalid" "$4"; then echo SECRET >&2; exit 1; fi
exit 0
''')
            core.chmod(0o700)
            inbound = dict(protocol='mixed', port='10901', listen='127.0.0.1')
            node = dict(protocol='vmess', streamSettings=dict(network='ws', security='tls'),
                        settings=dict(address='node.example', id='hidden'))
            profile = dict(inbounds=[inbound], outbounds=[node, dict(protocol='freedom')])
            (root / 'config.json').write_text(json.dumps(profile))
            inbound['protocol'] = 'socks'
            (root / 'new.json').write_text(json.dumps(profile))
            (root / 'bad.json').write_text(json.dumps(dict(profile, invalid=True)))
            inbound['settings'] = dict(auth='password')
            (root / 'auth.json').write_text(json.dumps(profile))
            binary = root / 'check'
            subprocess.run(['/usr/bin/swiftc', 'Sources/Txray.swift', *Path('Vendor/Txray').glob('*.swift'),
                            'Tests/TxrayChecks.swift', '-o', binary], check=True)
            with socket.socket() as probe:
                probe.bind(('127.0.0.1', 0))
                port = probe.getsockname()[1]
            subprocess.run([binary, root, str(port)], check=True)
            self.assertEqual(json.loads((root / 'config.json').read_text())['outbounds'][0], node)
            self.assertEqual((root / 'config.json').stat().st_mode & 0o777, 0o600)
