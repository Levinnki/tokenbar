"""Exercise offscreen ASCII motion and a disposable OpenCode picker, offline."""
import os
from pathlib import Path
import stat
import subprocess
import tempfile
import unittest


class ConnectionIntegrationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.root = Path(temp.name).resolve()
        cls.binary = cls.root / 'test-tokenbar-connections'
        objects = []
        for source in ['Sources/LogReader.c', 'Vendor/zstd/zstddeclib.c']:
            output = cls.root / (Path(source).stem + '.o')
            subprocess.run(['/usr/bin/clang', '-IVendor/zstd', '-c', source, '-o', output], check=True)
            objects.append(output)
        sources = [p for p in Path('Sources').glob('*.swift') if p.name != 'main.swift']
        subprocess.run(['/usr/bin/swiftc', '-import-objc-header', 'Sources/LogReader.h',
                        *sources, *Path('Vendor/Txray').glob('*.swift'),
                        'Tests/ConnectionIntegrationChecks.swift', *objects, '-o', cls.binary], check=True)
        cls.env = dict(HOME=str(cls.root), CFFIXED_USER_HOME=str(cls.root),
                       TMPDIR=str(cls.root) + '/', PATH='/usr/bin:/bin')

    def test_only_local_keeps_rotating_while_open(self):
        subprocess.run([self.binary, 'motion', '-localOnly', 'YES'], cwd=self.root,
                       env=self.env, check=True, timeout=12)

    def test_picker_handoff_uses_the_detected_executable_and_no_dynamic_arguments(self):
        for relative in ['.opencode/bin/opencode',
                         'Applications/OpenCode.app/Contents/Resources/opencode-cli']:
            with self.subTest(tool=relative), tempfile.TemporaryDirectory(
                    prefix="a b'c $HOME ", dir=self.root) as directory:
                home = Path(directory)
                fake = home / relative
                fake.parent.mkdir(parents=True)
                fake.write_text('#!/bin/sh\npwd\nprintf "%s\\n" "$@"\n')
                fake.chmod(0o700)
                env = dict(self.env, HOME=directory, CFFIXED_USER_HOME=directory)
                path = subprocess.check_output([self.binary, home], cwd=self.root, env=env,
                                               text=True, timeout=5).strip()
                command = Path(path)
                self.assertTrue(command.resolve().is_relative_to(self.root))
                for item in [command, command.parent]:
                    self.assertEqual(stat.S_IMODE(item.stat().st_mode), 0o700)
                result = subprocess.check_output([command], cwd=self.root, env=env,
                                                 text=True, timeout=5)
                self.assertEqual(result.splitlines(), [directory, 'auth', 'login'])
                self.assertFalse(command.exists())
