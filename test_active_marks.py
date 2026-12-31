"""Offline checks for brand selection, half turns, and the rendered transitions."""
from pathlib import Path
import subprocess
import tempfile
import unittest


class ActiveMarkTests(unittest.TestCase):
    def test_ordering_fallback_and_3d_flight(self):
        with tempfile.TemporaryDirectory() as tmp:
            app = Path(tmp) / 'marks'
            files = ['UsageCore', 'ServiceCatalog', 'Flock', 'MarkSurface', 'ActiveMark']
            subprocess.run(['/usr/bin/swiftc', *(f'Sources/{name}.swift' for name in files),
                            'Tests/ActiveMarkChecks.swift', '-o', app], check=True)
            result = subprocess.run([app], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr[:500])
