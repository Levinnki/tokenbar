"""Check the production rotation and flight clock without a display."""
from pathlib import Path
import subprocess
import tempfile
import unittest


class CycleTests(unittest.TestCase):
    def test_half_turn_before_each_transition(self):
        source = Path('Sources/Flock.swift')
        with tempfile.TemporaryDirectory() as tmp:
            sources = [source, 'Tests/CycleChecks.swift']
            binary = Path(tmp) / 'cycle'
            subprocess.run(['/usr/bin/swiftc', *sources, '-o', binary], check=True)
            result = subprocess.run([binary], stderr=subprocess.PIPE, text=True, errors='replace')
            self.assertEqual(result.returncode, 0, '\n'.join(result.stderr.splitlines()[:5]))
