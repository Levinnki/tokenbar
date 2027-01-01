"""Exercise only synthetic executables in a disposable home."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


MISSING = """
import Foundation
enum AccountProvider: String, CaseIterable, Hashable, Sendable { case codex, agy, claude, opencode }
enum AccountLoginResult: Equatable, Sendable {
    case signedIn, signedOut, unavailable, failed, timedOut, cancelled, providers(Int)
}
enum AccountLogin {
    static func run(_ provider: AccountProvider, executable: URL?, signIn: Bool = false,
                    timeout: TimeInterval) async -> AccountLoginResult { .unavailable }
}
"""

FAKE = r"""#!/usr/bin/python3 -I
import json, os, signal, stat, sys, time
from pathlib import Path

root = Path(sys.argv[0]).parent
login = sys.argv[1:] in (['login'], ['auth', 'login'])
action = json.loads((root / 'plan').read_text())[0 if login else 1]
if action == 'hang':
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
cwd = Path.cwd()
with (root / 'calls').open('a') as log:
    print(json.dumps(dict(args=sys.argv[1:], pid=os.getpid(), cwd=str(cwd),
        private=stat.S_IMODE(cwd.stat().st_mode) == 0o700,
        null=[os.path.samestat(os.fstat(fd), os.stat('/dev/null')) for fd in range(3)],
        home=os.environ.get('HOME'), tmp=os.environ.get('TMPDIR'),
        path=os.environ.get('PATH', ''),
        leaked=any(k in os.environ for k in ['OPENAI_API_KEY', 'TOKENBAR_PRIVATE', 'BROWSER'])
    )), file=log)
if sys.argv[1:] == ['--standalone', 'auth', 'list', '--format', 'json']:
    print((root / 'report').read_text(), flush=True)
else:
    print('synthetic-output', flush=True)
print('synthetic-error', file=sys.stderr, flush=True)
if action == 'hang':
    (root / 'ready').touch()
    time.sleep(10)
elif action == 'signal':
    os.kill(os.getpid(), signal.SIGKILL)
elif action == 'slow':
    time.sleep(1.35)
else:
    sys.exit(action)
"""

STATUS = {'codex': ['login', 'status'], 'agy': ['login', '--status'], 'claude': ['auth', 'status']}


class AccountLoginTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.binary = Path(temp.name) / 'check'
        source = Path('Sources/AccountLogin.swift')
        if not source.exists():
            source = cls.binary.with_suffix('.swift')
            source.write_text(MISSING)
        subprocess.run(['/usr/bin/swiftc', source, 'Vendor/Txray/ManagedSubprocesses.swift',
                        'Tests/AccountLoginChecks.swift', '-o', cls.binary], check=True)

    def attempt(self, provider, expected, calls, mode='check', plan=(0, 0), timeout=5,
                kind='valid', report='[]'):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            home, tmp = root / 'home', root / 'tmp'
            home.mkdir()
            tmp.mkdir()
            fake = root / (provider + ' fake $name')
            sibling = root / 'sibling'
            sibling.write_text('#!/usr/bin/python3 -I\nimport time\ntime.sleep(12)\n')
            sibling.chmod(0o700)
            (root / 'plan').write_text(json.dumps(plan))
            (root / 'report').write_text(report)
            if kind == 'directory':
                fake.mkdir()
            elif kind != 'missing':
                fake.write_text('#!/no/such/interpreter\n' if kind == 'broken' else FAKE)
                fake.chmod(0o600 if kind == 'disabled' else 0o700)
            env = dict(HOME=str(home), TMPDIR=str(tmp), PATH=str(root),
                       OPENAI_API_KEY='synthetic', TOKENBAR_PRIVATE='synthetic', BROWSER='synthetic')
            result = subprocess.run(
                [self.binary, provider, 'nil' if kind == 'nil' else fake, mode, str(timeout),
                 root / 'ready', sibling], cwd=root, env=env, input='synthetic-input',
                capture_output=True, text=True, check=True, timeout=6)
            self.assertEqual(result.stdout.strip(), expected)
            self.assertNotIn('synthetic-error', result.stderr)
            self.assertNotIn('synthetic-output', result.stderr)
            log = root / 'calls'
            records = [json.loads(line) for line in log.read_text().splitlines()] if log.exists() else []
            self.assertEqual([r['args'] for r in records], calls)
            for record in records:
                with self.assertRaises(ProcessLookupError):
                    os.kill(record['pid'], 0)
                self.assertEqual(record['null'], [True, provider != 'opencode', True])
                self.assertFalse(record['leaked'])
                self.assertEqual(Path(record['home']).resolve(), home)
                self.assertEqual(Path(record['tmp']).resolve(), tmp)
                paths = record['path'].split(':')
                self.assertIn('/usr/bin', paths)
                self.assertTrue(all(Path(p).is_absolute() and not Path(p).is_relative_to(root)
                                    for p in paths))
                self.assertTrue(record['private'])
                self.assertFalse(Path(record['cwd']).exists(), 'work directory was not removed')

    def test_default_only_checks_status(self):
        for provider, status in STATUS.items():
            for code, expected in [(0, 'signedIn'), (1, 'signedOut'), (2, 'failed'),
                                   ('signal', 'failed')]:
                with self.subTest(provider=provider, code=code):
                    self.attempt(provider, expected, [status], plan=(0, code))

    def test_login_requires_successful_verification(self):
        for provider, status in STATUS.items():
            for code, expected in [(0, 'signedIn'), (1, 'signedOut'), (3, 'failed')]:
                with self.subTest(provider=provider, code=code):
                    login = ['auth', 'login'] if provider == 'claude' else ['login']
                    self.attempt(provider, expected, [login, status], 'login', (0, code))

    def test_login_failure_skips_verification(self):
        for code in [1, 7, 'signal']:
            with self.subTest(code=code):
                self.attempt('agy', 'failed', [['login']], 'login', (code, 0))

    def test_unavailable_and_launch_error(self):
        for kind in ['nil', 'missing', 'disabled', 'directory', 'broken']:
            with self.subTest(kind=kind):
                self.attempt('codex', 'failed' if kind == 'broken' else 'unavailable', [], kind=kind)

    def test_pre_cancelled_login_never_starts(self):
        self.attempt('codex', 'cancelled', [], 'preCancel')

    def test_cancel_running_login_ignoring_term(self):
        self.attempt('agy', 'cancelled', [['login']], 'cancel', ('hang', 0), timeout=9)

    def test_timeout_reaps_stubborn_status_process(self):
        self.attempt('codex', 'timedOut', [STATUS['codex']], 'timeout', (0, 'hang'), timeout=1.5)

    def test_login_and_verification_share_one_deadline(self):
        self.attempt('agy', 'timedOut', [['login'], STATUS['agy']], 'login',
                     ('slow', 'slow'), timeout=2.2)

    def test_claude_failed_login_does_not_check(self):
        self.attempt('claude', 'failed', [['auth', 'login']], 'login', (1, 0))

    def test_opencode_only_counts_distinct_connected_providers(self):
        check = [['--standalone', 'auth', 'list', '--format', 'json']]
        report = json.dumps([
            dict(id='gateway', connections=[dict(type='api', label='private')] * 2),
            dict(id='gateway', connections=[dict(type='key')]),
            dict(id='empty', connections=[]),
            dict(id='alt', connections=[dict(type='oauth', label='private')])
        ])
        self.attempt('opencode', 'providers=2', check, report=report)
        self.attempt('opencode', 'providers=0', check)

    def test_opencode_unknown_status_is_never_login_success(self):
        check = [['--standalone', 'auth', 'list', '--format', 'json']]
        for report in ['invalid', '{}', '[{}]', ' ' * 300000 + '[]']:
            self.attempt('opencode', 'failed', check, report=report)
        self.attempt('opencode', 'failed', check, plan=(0, 1))
        self.attempt('opencode', 'failed', [], 'login')

    def test_opencode_listing_observes_deadline_with_pipe_open(self):
        check = [['--standalone', 'auth', 'list', '--format', 'json']]
        self.attempt('opencode', 'timedOut', check, mode='timeout', plan=(0, 'hang'), timeout=1.5)
