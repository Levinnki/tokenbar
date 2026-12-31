"""Synthetic data and a local stdio stand-in only. Never run a user's Codex."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


FAKE = r"""#!/usr/bin/python3
import json, os, sys, time
from pathlib import Path

mode = Path(sys.argv[0]).name
assert sys.argv[1:4] == ['app-server', '--listen', 'stdio://']
assert 'TOKENBAR_TEST_PRIVATE' not in os.environ

def send(**message):
    print(json.dumps(message), flush=True)

for line in sys.stdin:
    message = json.loads(line)
    method = message['method']
    data = message.get('params', {})
    if method == 'initialize':
        send(id=1, result={})
    elif method == 'thread/start':
        assert data['model'] == 'gpt-6-luna' and not data['allowProviderModelFallback']
        assert data['ephemeral'] and data['isolatedDynamicTools'] and data['dynamicTools'] == []
        assert data['approvalPolicy'] == 'never' and data['sandbox'] == 'read-only'
        if mode == 'request':
            send(id=54, method='item/commandExecution/requestApproval', params={})
        if mode == 'hang':
            time.sleep(15)
        send(id=2, result=dict(model='different' if mode=='wrong' else 'gpt-6-luna',
             modelProvider='openai', isolatedDynamicTools=mode!='unsafe',
             thread=dict(id='thread', ephemeral=mode!='persistent')))
    elif method == 'turn/start':
        Path(sys.argv[0] + '.sent').touch()
        posts = json.loads(data['input'][0]['text'])
        assert set(posts[0]) == {'id','provider','text','author','postedPT'}
        assert len(posts) == 1 and posts[0]['text'] == 'Extra quota reset tomorrow.'
        assert data['outputSchema']['additionalProperties'] is False
        if mode == 'rerouted':
            send(method='model/rerouted', params=dict(threadId='thread'))
        send(id=3,result=dict(turn=dict(id='t1')))
        answer=dict(results=[dict(id='1',provider='codex',day='2026-12-30',action='confirm',
                                  scope='all',confidence='high')])
        if mode == 'bad_data':
            answer['results'][0]['provider'] = 'agy'
        if mode == 'unknown_fields':
            answer['results'][0]['unrecognized'] = 'untrusted'
        if mode == 'unknown_envelope':
            answer['ignore'] = 'untrusted'
        send(method='item/completed',params=dict(threadId='thread',turnId='t1',
             item=dict(type='agentMessage',text=json.dumps(answer))))
        send(method='turn/completed',params=dict(threadId='thread',
             turn=dict(id='t1',status='failed' if mode=='failed' else 'completed')))
"""


class LunaClientTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.root = Path(temp.name)
        cls.binary = cls.root / 'check'
        swift = ['AnnouncementFeed', 'ResetCore', 'Inbox', 'LunaRules', 'LunaArchive', 'LunaClient']
        subprocess.run(['/usr/bin/swiftc', *(f'Sources/{s}.swift' for s in swift),
                        'Vendor/Txray/ManagedSubprocesses.swift', 'Tests/LunaClientChecks.swift',
                        '-o', cls.binary], check=True)

    def test_persistence_withdrawals_and_backoff(self):
        state = json.loads(subprocess.check_output([self.binary]))
        self.assertEqual(state, dict(pending=4, unverified=0, badgedOnFailure=0, throttled=0,
                                    retry=4, manual=4, stopped=0, override=4, unread=2, review=1, repeat=0, restored=1,
                                    removedByEdit=0, ignoredEdit=0, withdrawn=1, otherRead=0,
                                    expired=0, edited=1, boundedBatch=8, combinedNews=23, unrelated=0))

    def attempt(self, mode):
        fake = self.root / mode
        fake.write_text(FAKE)
        fake.chmod(0o700)
        result = subprocess.check_output([self.binary, fake, '1' if mode == 'hang' else '5'],
                                         env=dict(os.environ, TOKENBAR_TEST_PRIVATE='secret'),
                                         text=True, timeout=8)
        return result.strip(), (self.root / (mode + '.sent')).exists()

    def test_isolated_structured_request(self):
        self.assertEqual(self.attempt('good'), ('confirm', True))

    def test_no_posts_sent_to_another_model_or_unisolated_session(self):
        for mode in ['unsafe', 'wrong', 'persistent', 'request']:
            with self.subTest(mode=mode):
                self.assertEqual(self.attempt(mode), ('isolation', False))

    def test_no_rerouting_or_unexpected_results(self):
        self.assertEqual(self.attempt('rerouted'), ('isolation', True))
        for mode in ['bad_data', 'unknown_fields', 'unknown_envelope']:
            with self.subTest(mode=mode):
                self.assertEqual(self.attempt(mode), ('invalid', True))

    def test_incomplete_turn_and_timeout_never_confirm(self):
        self.assertEqual(self.attempt('failed'), ('unavailable', True))
        self.assertEqual(self.attempt('hang'), ('timeout', False))
