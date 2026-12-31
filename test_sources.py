"""Offline reader integration tests. Only use synthetic files in a temporary home."""
from pathlib import Path
import json
import sqlite3
import subprocess
import tempfile
import unittest


def varint(value):
    data = bytearray()
    while value >= 128:
        data.append(128 | (value & 127))
        value >>= 7
    return bytes(data + bytes([value]))


def field(index, value):
    if isinstance(value, int):
        return varint(index * 8) + varint(value)
    return varint(index * 8 + 2) + varint(len(value)) + value


def frame(data):
    # A single raw block inside a valid Zstandard frame
    return (b'\x28\xb5\x2f\xfd\xa0' + len(data).to_bytes(4, 'little') +
            (8 * len(data) + 1).to_bytes(3, 'little') + data)


def event(total, last, used=38, when='2026-12-01T01:23:45.000Z'):
    event = dict(timestamp=when, type='event_msg', payload=dict(
        type='token_count', info=dict(total_token_usage=dict(total_tokens=total),
                                      last_token_usage=dict(total_tokens=last)),
        rate_limits=dict(limit_id='codex', primary=dict(window_minutes=300, used_percent=99),
                         secondary=dict(window_minutes=10080, used_percent=used, resets_at=1800000000))))
    return json.dumps(event).encode() + b'\n'


class SourceTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.binary = str(Path(tmp.name) / 'read')
        objs = []
        for name in ['Sources/LogReader.c', 'Vendor/zstd/zstddeclib.c']:
            obj = str(Path(tmp.name) / (Path(name).stem + '.o'))
            subprocess.run(['/usr/bin/clang', '-IVendor/zstd', '-c', name, '-o', obj], check=True)
            objs.append(obj)
        subprocess.run(['/usr/bin/swiftc', '-import-objc-header', 'Sources/LogReader.h',
                        'Sources/UsageCore.swift', 'Sources/LocalData.swift', 'Tests/DataChecks.swift',
                        *objs, '-o', cls.binary], check=True)

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.sessions = self.home / '.codex/sessions'
        self.sessions.mkdir(parents=True)
        (self.sessions / 'a.jsonl').write_bytes(
            b'q' * 210000 + b'\n' + event(100000, 25) + event(100000, 25) +
            event(100031, 31, 41, '2026-12-01T01:25:00Z') + b'{"token_count"')
        (self.sessions / 'a.jsonl.zst').write_bytes(frame(event(500, 500)))
        (self.sessions / 'b.jsonl.zst').write_bytes(frame(event(22, 22)))
        for loc, uid, value in [
            ('.gemini/antigravity-cli', 'one', 1024),
            ('.t3/userdata/providers/antigravity/profile/antigravity-acp', 'two', 2048),
        ]:
            folder = self.home / loc / 'conversations'
            folder.mkdir(parents=True)
            db = sqlite3.connect(folder / (uid + '.db'))
            db.execute('CREATE TABLE steps (metadata blob,status int,step_payload blob,step_type int)')
            counter = field(2, value) + field(3, 75) + field(5, 501) + field(9, 70) + field(10, 5)
            stamp = field(1, field(1, 1798695000))
            db.execute('INSERT INTO steps VALUES (?,3,NULL,15)', (stamp + field(9, counter),))
            db.execute('INSERT INTO steps VALUES (?,3,zeroblob(20),15)', (stamp,))
            db.execute('INSERT INTO steps VALUES (?,3,NULL,14)', (stamp + field(9, counter),))
            db.commit()
            db.close()
        self.gateway = self.home / '.local/share/opencode/opencode.db'
        self.gateway.parent.mkdir(parents=True)
        db = sqlite3.connect(self.gateway)
        db.execute('CREATE TABLE session_message (type text,time_created int,data text)')
        for provider, kind in [('volcengine', 'assistant'), ('volcengine', 'compaction'),
                               ('volcengine', 'user'), ('other', 'assistant')]:
            payload = dict(model=dict(providerID=provider),
                           tokens=dict(input=12,output=11,reasoning=10,cache=dict(read=900,write=300)))
            db.execute('INSERT INTO session_message VALUES (?,?,?)', (kind, 1798695000000, json.dumps(payload)))
        db.commit()
        db.close()
        buckets = [dict(window='5h', remaining_fraction=0.22),
                   dict(window='weekly', remaining_fraction=0.74, reset_time='2027-01-06T07:29:52Z')]
        self.limits = self.home / 'limits.json'
        self.limits.write_text(json.dumps({'command': {'data': {'groups': [
            dict(name='Gemini Models', buckets=buckets),
            dict(name='Claude and GPT models', buckets=[dict(window='weekly', remaining_fraction=1)])
        ]}}}))

    def read(self):
        return json.loads(subprocess.check_output([self.binary, str(self.home)]))

    def test_rollouts_and_weekly_limits(self):
        d = self.read()
        self.assertEqual(d['issues'], [])
        self.assertEqual(sorted(s['tokens'] for s in d['samples'] if s['source']=='codex'), [22,25,31])
        self.assertAlmostEqual(d['codex']['remaining'], 0.59)
        self.assertEqual(d['codex']['reset'], 1800000000)
        self.assertEqual([q['remaining'] for q in d['agy']], [0.74, 1])
        self.assertIsNotNone(d['agy'][0].get('reset'))

    def test_agy_input_output_cache_and_missing_counters(self):
        d = self.read()
        self.assertEqual(sorted(s['tokens'] for s in d['samples'] if s['source']=='agy'), [7,7,1600,2624])

    def test_open_code_counts_only_volcano(self):
        d = self.read()
        self.assertEqual([s['tokens'] for s in d['samples'] if s['source']=='volcano'], [1233,1233])

    def test_missing_data_and_corrupt_archive(self):
        self.gateway.unlink()
        (self.sessions / 'broken.jsonl.zst').write_bytes(b'x')
        d = self.read()
        self.assertEqual(len(d['issues']), 2)
        self.assertFalse(self.gateway.exists())
