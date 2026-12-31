"""Synthetic feed, storage round-trip and independent network-failure counters."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest


def item(content, author='thsottiaux', uid='123', link_author=None):
    return f"""<item><guid>{uid}</guid><dc:creator>@{author}</dc:creator>
    <link>https://www.nitter.cf/{link_author or author}/status/{uid}</link>
    <description><![CDATA[<p>{content}</p>]]></description>
    <pubDate>Thu, 31 Dec 2026 05:36:44 GMT</pubDate></item>"""


def feed(*items):
    return '<rss xmlns:dc="http://purl.org/dc/elements/1.1/"><channel>' + ''.join(items) + '</channel></rss>'


class InboxTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.binary = str(Path(tmp.name) / "inbox")
        subprocess.run(['/usr/bin/swiftc', 'Sources/ResetCore.swift', 'Sources/AnnouncementFeed.swift',
                        'Sources/Inbox.swift', 'Tests/InboxChecks.swift', '-o', cls.binary], check=True)

    def parse(self, rss, channel='tibo', read=False, refreshes=(), now='2026-12-31T06:00:00Z'):
        source = json.dumps(dict(rss=rss, channel=channel, now=now, read=read, refreshes=refreshes))
        return json.loads(subprocess.check_output([self.binary], input=source.encode()))

    def test_reply_timezone_deduplication_read_and_expiry(self):
        rss = feed(item('Tomorrow = Reset'), item('Reset tomorrow.', uid='124'))
        entry = self.parse(rss)
        self.assertEqual(entry['unread'], 1)
        self.assertEqual(entry['notices'][0]['day'], '2026-12-31')
        self.assertEqual(self.parse(rss, read=True)['unread'], 0)
        self.assertEqual(self.parse(rss, now='2027-01-01T08:00:00Z')['notices'], [])

    def test_natural_date_and_immediate_news(self):
        rss = feed(item('Gemini quota resets on January 3.', '_mohansolo'),
                   item('Resetting Gemini quota for all Antigravity users!', '_mohansolo', '780'))
        result = self.parse(rss, channel='varun')
        self.assertEqual(result['immediate'], '780')
        self.assertEqual(result['unread'], 1)
        self.assertEqual(result['notices'][0]['day'], '2027-01-03')

    def test_time_and_model_are_not_sentence_boundaries(self):
        for statement in ['Codex limits for GPT-5.2 will reset tomorrow.',
                          'Codex limits will reset at 09:00 PT tomorrow.']:
            self.assertEqual(self.parse(feed(item(statement)))['unread'], 1)
        rss = feed(item('Antigravity quota for Gemini 2.5 resets on 2027-01-05.', 'antigravity'))
        self.assertEqual(self.parse(rss, 'google')['notices'][0]['day'], '2027-01-05')

    def test_announcement_and_unrelated_login_instructions(self):
        for text in ['Codex limits will reset tomorrow. Sign in to check your updated quota.',
                     'Sorry for the login outage earlier. Codex limits will reset tomorrow.',
                     'Antigravity quota resets on 2027-01-05. Check your email for details.']:
            with self.subTest(text=text):
                self.assertEqual(self.parse(feed(item(text)))['unread'], 1)

    def test_false_positives(self):
        examples = [
            'We will discuss quota reset tomorrow.',
            'We reset Codex limits yesterday, more news tomorrow.',
            'Antigravity quota reset guide launches tomorrow.',
            'Antigravity quota reset for 2026-12-31 is complete.',
            'We have completed the Codex limits reset on 2026-12-31.',
            'We completed the Antigravity quota reset on 2026-12-31.',
            'Codex limits reset earlier today on 2026-12-31.',
            'Cache reset tomorrow reduces memory usage.',
            'Server reset tomorrow restores capacity.',
            'Router reset tomorrow improves capacity.',
            'We might announce a reset tomorrow.',
            'Codex limits reset tomorrow is a rumor.',
            'Please do not reset your limits tomorrow.',
            'We just reset Codex limits, more details tomorrow.',
            'Quota reset announcement coming tomorrow.',
            'No. Codex limits reset tomorrow?',
            'Codex limits do not refresh on January 5.',
            'Quota refresh on January 4 is cancelled.',
            'No reset today or tomorrow.',
            'We hope to reset limits tomorrow.',
            'Our monthly credits reset every January 4.',
            'Gemini credits reset once a year on January 3.',
            'Will there be a reset today?',
            'Reset your password. Codex launch tomorrow.',
            'My laptop froze. Reset tomorrow.',
            'Volcano gateway down. Reset tomorrow.',
            '火山: Codex limits will reset tomorrow.',
            'Not true: Codex limits will reset tomorrow.',
            'Neither Codex limits nor quota will reset tomorrow.',
            'Codex limits will reset tomorrow!?',
            'Your quota looks fine, reset your cache tomorrow.',
            'Quota was successfully reset on 2026-12-31.',
            'Codex limits reset tomorrow has been postponed.',
            'Reset your API key tomorrow to keep your quota active.',
            'Usage is high and the server will reset tomorrow.',
            'Password reset: Reset tomorrow.',
            'Will Codex limits reset tomorrow?',
            'No quota reset tomorrow.',
            'We might reset limits tomorrow.',
            'Maybe a reset tomorrow.',
            'We have reset limits today.',
            'Yesterday we announced a reset. The next release is tomorrow.',
            'News!<hr/><blockquote>Reset tomorrow.</blockquote>',
            'Rate limits are higher today.',
        ]
        for text in examples:
            with self.subTest(text=text):
                self.assertEqual(self.parse(feed(item(text)))['notices'], [])

    def test_reject_wrong_author_broken_feed_and_entities(self):
        for rss in [feed(item('Reset tomorrow.', author='other')), feed(item('Reset tomorrow.', link_author='other')),
                    feed(item('Reset tomorrow.', uid='../456')), '<html>try later</html>', 'bad',
                    '<!DOCTYPE rss [<!ENTITY fake "x">]>' + feed(item('Reset tomorrow.'))]:
            self.assertTrue(self.parse(rss)['rejected'])

    def test_third_failure_blocks_and_each_success_clears_only_its_source(self):
        changes = ['-X', '-X', '+X', '-X', '-AGY', '-X', '-X', '+AGY', '-AGY', '-AGY', '-AGY', '+X', '+AGY']
        result = self.parse(feed(item('Nothing new.')), refreshes=changes)
        self.assertEqual(result['blocks'], [[]]*6 + [['X']]*4 + [['AGY', 'X'], ['AGY'], []])
