"""An npm-style launcher must not leave the real login process running."""
import os
from pathlib import Path
import signal
import subprocess
import tempfile
import time
import unittest


LAUNCHER = """#!/usr/bin/python3 -I
from pathlib import Path
import os, subprocess, sys
base = Path(sys.argv[0]).parent
(base / 'parent.pid').write_text(str(os.getpid()))
subprocess.run([base / 'worker'])
"""

WORKER = """#!/usr/bin/python3 -I
from pathlib import Path
import os, signal, sys, time
signal.signal(signal.SIGTERM, signal.SIG_IGN)
base = Path(sys.argv[0]).parent
(base / 'worker.pid').write_text(str(os.getpid()))
(base / 'ready').touch()
time.sleep(10)
"""


class LoginWrapperTests(unittest.TestCase):
    def test_cancel_and_timeout_stop_worker(self):
        with tempfile.TemporaryDirectory() as directory:
            driver = Path(directory) / 'check'
            subprocess.run(['/usr/bin/swiftc', 'Sources/AccountLogin.swift',
                            'Vendor/Txray/ManagedSubprocesses.swift',
                            'Tests/AccountLoginChecks.swift', '-o', driver], check=True)
            for mode, expected in [('cancel', 'cancelled'), ('timeout', 'timedOut')]:
                with self.subTest(mode=mode):
                    self.check_cleanup(driver, mode, expected)

    def check_cleanup(self, driver, mode, expected):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            for name, script in [('codex', LAUNCHER), ('worker', WORKER),
                                 ('other', '#!/bin/sh\nexec /bin/sleep 10\n')]:
                (root / name).write_text(script)
                (root / name).chmod(0o700)
            try:
                result = subprocess.run(
                    [driver, 'codex', root / 'codex', mode, '2', root / 'ready', root / 'other'],
                    env=dict(HOME=str(root), TMPDIR=str(root), PATH=os.defpath),
                    cwd=root, capture_output=True, text=True, timeout=6, check=True)
                self.assertEqual(result.stdout.strip(), expected)
                for name in ['parent.pid', 'worker.pid']:
                    pid = int((root / name).read_text())
                    deadline = time.monotonic() + 1
                    while time.monotonic() < deadline:
                        try:
                            os.kill(pid, 0)
                        except ProcessLookupError:
                            break
                        time.sleep(.02)
                    else:
                        self.fail(f'{name} remained alive after {mode}')
            finally:
                # Also clean up this test's own processes when exercising a broken build.
                for marker in root.glob('*.pid'):
                    pid = int(marker.read_text())
                    process = subprocess.run(['/bin/ps', '-p', str(pid), '-o', 'command='],
                                             text=True, capture_output=True)
                    if str(root) in process.stdout:
                        try:
                            os.kill(pid, signal.SIGKILL)
                        except ProcessLookupError:
                            pass
