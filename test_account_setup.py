"""Check first launch, upgrades, and account actions without a browser or real CLI."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


class AccountSetupTests(unittest.TestCase):
    def test_setup_lifecycle(self):
        with tempfile.TemporaryDirectory() as directory:
            binary = Path(directory) / 'check-setup'
            subprocess.run([
                '/usr/bin/swiftc', 'Sources/AccountLogin.swift', 'Sources/AccountSetup.swift',
                'Vendor/Txray/ManagedSubprocesses.swift', 'Tests/AccountSetupChecks.swift',
                '-o', binary,
            ], check=True)
            subprocess.run([binary], timeout=12, check=True, cwd=directory,
                           env=dict(HOME=directory, CFFIXED_USER_HOME=directory,
                                    TMPDIR=directory, PATH=os.defpath))
