"""Exercise discovery and script generation without launching login tools."""
from pathlib import Path
import subprocess
import tempfile
import unittest


class ConnectionToolTests(unittest.TestCase):
    def test_connection_tools(self):
        source = Path('Sources/ConnectionTools.swift')
        self.assertTrue(source.is_file(), f'Missing {source}')
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            binary = root / 'check-connections'
            subprocess.run([
                '/usr/bin/swiftc', source, 'Tests/ConnectionToolChecks.swift',
                '-o', binary,
            ], check=True)
            subprocess.run([binary, root], cwd=root, check=True, timeout=12,
                           env=dict(HOME=directory, CFFIXED_USER_HOME=directory,
                                    TMPDIR=directory, PATH=str(root / 'path-bin')))
