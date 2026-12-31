"""Offline integration of persisted billing choices and account snapshots."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


class BillingTests(unittest.TestCase):
    def test_mode_switch_preserves_counts_and_hides_inapplicable_balances(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            objects = []
            for src in ['Sources/LogReader.c', 'Vendor/zstd/zstddeclib.c']:
                obj = folder / (Path(src).stem + '.o')
                subprocess.run(['/usr/bin/clang', '-IVendor/zstd', '-c', src, '-o', obj], check=True)
                objects.append(obj)
            binary = folder / 'billing'
            sources = [p for p in Path('Sources').glob('*.swift') if p.name != 'main.swift']
            sources += list(Path('Vendor/Txray').glob('*.swift'))
            subprocess.run(['/usr/bin/swiftc', '-import-objc-header', 'Sources/LogReader.h',
                            *sources, 'Tests/BillingChecks.swift', *objects, '-o', binary], check=True)
            subprocess.run([binary], cwd=tmp, env=dict(os.environ, HOME=tmp, CFFIXED_USER_HOME=tmp), check=True)
