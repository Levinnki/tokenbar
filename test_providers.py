"""Provider attribution through real scans of an isolated, synthetic home."""
from contextlib import closing
from datetime import datetime
import json
from pathlib import Path
import sqlite3
import subprocess
import tempfile
import unittest

from test_sources import event, frame
from test_usage import seconds, sample


STAMP = '2026-12-01T01:23:45Z'


def line(record):
    return json.dumps(record).encode() + b'\n'


def context(kind, **payload):
    return line(dict(type=kind, timestamp=STAMP, payload=payload))


def claude(uid, amount, model='local/foo:beta', when=STAMP, **usage):
    message = dict(model=model, usage=dict(input_tokens=amount, **usage))
    if uid is not None:
        message['id'] = uid
    return line(dict(type='assistant', timestamp=when, message=message))


def identities(rows):
    return [(s['source'], s.get('providerID'), s.get('modelID'), s['tokens']) for s in rows]


class ProviderTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.binary = str(Path(tmp.name) / 'providers')
        objects = []
        for src in ['Sources/LogReader.c', 'Vendor/zstd/zstddeclib.c']:
            obj = str(Path(tmp.name) / (Path(src).stem + '.o'))
            subprocess.run(['/usr/bin/clang', '-IVendor/zstd', '-c', src, '-o', obj], check=True)
            objects.extend(['-Xlinker', obj])
        subprocess.run(['/usr/bin/swiftc', '-import-objc-header', 'Sources/LogReader.h',
                        'Sources/UsageCore.swift', 'Sources/LocalData.swift',
                        'Tests/ProviderChecks.swift', *objects, '-o', cls.binary], check=True)

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.sessions = self.home / '.codex/sessions'
        self.sessions.mkdir(parents=True)
        (self.sessions / 'main.jsonl').touch()
        self.projects = self.home / '.claude/projects'
        agy = self.home / '.gemini/antigravity-cli/conversations'
        agy.mkdir(parents=True)
        with closing(sqlite3.connect(agy / 'empty.db')) as db:
            db.execute('CREATE TABLE steps (metadata blob,status int,step_payload blob,step_type int)')
        self.db = self.home / '.local/share/opencode/opencode.db'
        self.db.parent.mkdir(parents=True)

    def database(self, modern=(), legacy=()):
        with closing(sqlite3.connect(self.db)) as db, db:
            db.execute('CREATE TABLE message (time_created int,data text)')
            db.executemany('INSERT INTO message VALUES (?,?)', legacy)
            if modern is not None:
                db.execute('CREATE TABLE session_message (type text,time_created int,data text)')
                db.executemany('INSERT INTO session_message VALUES (?,?,?)', modern)

    def scan(self, now=1800000000, legacy=()):
        output = subprocess.check_output([self.binary, str(self.home), str(now)],
                                         input=json.dumps(legacy).encode())
        return json.loads(output)

    def test_codex_context_is_per_rollout_and_event_override_is_temporary(self):
        self.database()
        explicit = json.loads(event(107, 7))
        explicit['payload']['model'] = 'override'
        delta = json.loads(event(116, 1, 61, '2026-12-01T01:30:00Z'))
        del delta['payload']['info']['last_token_usage']
        (self.sessions / 'main.jsonl').write_bytes(
            context('session_meta', model_provider='proxy-a') + context('turn_context', model='one') +
            event(100, 5) + event(100, 5) + line(explicit) + line(delta) +
            context('turn_context', model='two') + event(127, 11) +
            context('session_meta', model_provider='proxy-b') +
            context('turn_context', model='three') + event(140, 13))
        (self.sessions / 'main.jsonl.zst').write_bytes(frame(event(900, 900)))
        (self.sessions / 'archive.jsonl.zst').write_bytes(frame(
            event(1, 1) + context('session_meta', model_provider='private') +
            b'x' * 90000 + b'\n' + context('turn_context', model='z/model') + event(18, 17)))
        (self.sessions / 'plain.jsonl').write_bytes(event(19, 19))
        result = self.scan()
        self.assertEqual(result['issues'], [])
        self.assertCountEqual(identities(result['samples']), [
            ('codex', 'proxy-a', 'one', 5), ('codex', 'proxy-a', 'override', 7),
            ('codex', 'proxy-a', 'one', 9), ('codex', 'proxy-a', 'two', 11),
            ('codex', 'proxy-b', 'three', 13), ('codex', None, None, 1),
            ('codex', 'private', 'z/model', 17), ('codex', None, None, 19)])
        self.assertAlmostEqual(result['codex'][0]['remaining'], .39)

    def test_opencode_prefers_session_table_and_skips_bad_rows(self):
        stamp = 1798695000125
        tokens = dict(input=1, output=2, reasoning=4, cache=dict(read=8, write=16))

        def row(kind, **model):
            return kind, stamp, json.dumps(dict(model=model, tokens=tokens))

        self.database([
            row('assistant', providerID='volcengine', modelID='v'),
            ('assistant', stamp, '{'),
            row('compaction', providerID='custom', id='fallback'),
            row('assistant', providerID='custom', modelID='preferred', id='ignored'),
            row('assistant', providerID='no-model'), row('assistant'),
            row('user', providerID='custom')],
            [(stamp, json.dumps(dict(role='assistant', providerID='old', tokens=tokens)))])
        result = self.scan()
        self.assertCountEqual(identities(result['samples']), [
            ('volcano', 'volcengine', 'v', 31), ('opencode', 'custom', 'fallback', 31),
            ('opencode', 'custom', 'preferred', 31), ('opencode', 'no-model', None, 31),
            ('opencode', None, None, 31)])
        self.assertEqual({s['at'] for s in result['samples']}, {stamp / 1000})
        self.assertIn('volcano', result)
        self.assertEqual(identities(result['volcano']), [('volcano', 'volcengine', 'v', 31)])

    def test_legacy_message_table_uses_top_level_ids(self):
        def row(role, provider):
            return 1798695000000, json.dumps(dict(role=role, providerID=provider, modelID='old',
                tokens=dict(input=3, output=5, reasoning=7, cache=dict(read=11, write=13))))

        self.database(None, [row('assistant', 'local'), row('user', 'local'),
                             row('assistant', 'volcengine')])
        result = self.scan()
        self.assertEqual(result['issues'], [])
        self.assertCountEqual(identities(result['samples']), [
            ('opencode', 'local', 'old', 39), ('volcano', 'volcengine', 'old', 39)])
        self.assertIn('volcano', result)
        self.assertEqual([s['tokens'] for s in result['volcano']], [39])

    def test_claude_cached_candidates_compete_again_after_rewrite(self):
        self.database()
        nested = self.projects / 'project/subagents'
        nested.mkdir(parents=True)
        (self.projects / 'a.jsonl').write_bytes(claude('shared', 50, 'initial') + claude('gone', 7))
        (nested / 'b.jsonl').write_bytes(
            claude('shared', 8, output_tokens=4, cache_creation_input_tokens=16,
                   cache_read_input_tokens=2) + claude('shared', 12, 'partial') +
            claude(None, 3) + claude(None, 3).rstrip())
        (self.home / 'replacement').write_bytes(claude('shared', 20, 'small'))
        result = self.scan()
        anonymous = ('claude', 'anthropic', 'local/foo:beta', 3)
        self.assertCountEqual(identities(result['first']), [
            ('claude', 'anthropic', 'initial', 50), ('claude', 'anthropic', 'local/foo:beta', 7),
            anonymous, anonymous])
        self.assertCountEqual(identities(result['samples']), [
            ('claude', 'anthropic', 'local/foo:beta', 30), anonymous, anonymous])
        self.assertEqual({s['at'] for s in result['samples']}, {seconds('2026-12-01T01:23:45+00:00')})

    def test_claude_corrupt_and_non_usage_records_do_not_hide_valid_usage(self):
        self.database()
        self.projects.mkdir(parents=True)
        (self.projects / 'bad.jsonl').write_bytes(
            b'{"type":"assistant",\n' + b'x' * 210000 + b'\n' +
            claude('overflow', 2**63 - 1, output_tokens=1) +
            claude('bad-date', 11, when='invalid') +
            claude('user', 13).replace(b'"assistant"', b'"user"') +
            line(dict(type='assistant', timestamp=STAMP, message=dict(model='none'))) +
            claude('ok', 23))
        self.assertEqual(identities(self.scan()['samples']), [('claude', 'anthropic', 'local/foo:beta', 23)])

    def test_missing_claude_is_silent_and_old_samples_decode(self):
        self.database()
        result = self.scan(legacy=[sample('codex', 1800000000, 42)])
        self.assertEqual(result['issues'], [])
        self.assertEqual(result['report']['codex']['day'], 42)
        for source in ['claude', 'opencode']:
            self.assertEqual(result['report'].get(source), dict(day=0, week=0, month=0))

    def test_local_boundaries_and_volcano_only_budget(self):
        self.projects.mkdir(parents=True)
        month = seconds('2024-03-01T00:00:00+08:00')
        monday = seconds('2024-03-04T00:00:00+08:00')
        today = seconds('2024-03-06T00:00:00+08:00')
        now = today + 3600
        records = []
        rows = []
        for i, at in enumerate([month - 1, month, monday - 1, monday, today - 1, today, now, now + 1]):
            when = datetime.utcfromtimestamp(at).isoformat() + 'Z'
            records.append(claude(str(i), 2**i, when=when))
            rows.append(('assistant', at * 1000, json.dumps(dict(
                model=dict(providerID='custom'), tokens=dict(input=10 * 2**i)))))
        rows.append(('assistant', now * 1000, json.dumps(dict(
            model=dict(providerID='volcengine'), tokens=dict(input=100_000_000)))))
        self.database(rows)
        (self.projects / 'periods.jsonl').write_bytes(b''.join(records))
        report = self.scan(now)['report']
        self.assertEqual(report.get('claude'), dict(day=96, week=120, month=126))
        self.assertEqual(report.get('opencode'), dict(day=960, week=1200, month=1260))
        self.assertEqual(report['monthSpent'], 15)
        self.assertEqual(report['monthLeft'], 2985)
        self.assertEqual(report['monthTokensLeft'], 19_900_000_000)
