"""Offline notice and menu logo checks using synthetic posts only."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest


BASELINE = """
import Foundation
struct ResetPost: Codable {
    let id: String
    let source: String
    let text: String
    let published: Date
}
struct ResetNotice: Codable {
    let id: String
    let source: String
    let day: String
    var isRead: Bool
}
func mergeNotices(_ saved: [ResetNotice], posts: [ResetPost], now: Date) -> [ResetNotice] { [] }
func logoFrame(_ tick: Int, reducedMotion: Bool) -> String { "[*]" }
"""

NOW = '2027-01-02T20:00:00Z'


def post(uid, text='Codex limits will reset tomorrow', source='codex', published=NOW):
    return dict(id=uid, source=source, text=text, published=published)


def notice(uid, day='2027-01-03', source='codex', read=False):
    return dict(id=uid, source=source, day=day, isRead=read)


class ResetTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.binary = str(Path(tmp.name) / 'reset')
        core = Path('Sources/ResetCore.swift')
        if not core.exists():
            core = Path(tmp.name) / core.name
            core.write_text(BASELINE)
        subprocess.run(['/usr/bin/swiftc', str(core), 'Tests/ResetChecks.swift',
                        '-o', cls.binary], check=True)

    def check_core(self, posts=(), saved=(), now=NOW, ticks=()):
        data = dict(posts=posts, saved=saved, now=now, ticks=ticks)
        return json.loads(subprocess.check_output([self.binary], input=json.dumps(data).encode()))

    def test_announcements_sorted_and_unread(self):
        posts = [post('a', 'Antigravity quota resets on 2027-01-05', 'agy'), post('001')]
        self.assertEqual(self.check_core(posts)['notices'],
                         [notice('001'), notice('a', '2027-01-05', 'agy')])
        self.assertEqual(self.check_core([post('short', 'Reset tomorrow.')])['notices'],
                         [notice('short')])

    def test_ignore_non_announcements(self):
        posts = [
            post('short', 'Reset tomorrow.', 'agy'),
            post('unrelated', 'Antigravity password resets tomorrow.', 'agy'),
            post('context', 'Quota update. Password resets tomorrow.', 'agy'),
            post('password', 'Reset your password tomorrow.'),
            post('negative', 'Codex limits will not reset tomorrow.'),
            post('contraction', "Antigravity quota won't reset tomorrow.", 'agy'),
            post('question', 'Will Codex limits reset tomorrow?'),
            post('brief', 'Reset tomorrow?'),
            post('done', 'Codex limits have already reset on 2027-01-02.'),
            post('undated', 'Codex limits will reset soon.'),
            post('other', 'Codex launch tomorrow.'),
        ]
        self.assertEqual(self.check_core(posts)['notices'], [])

    def test_date_must_be_attached_to_affirmative_reset_predicate(self):
        posts = [
            post('past', 'We reset Codex limits yesterday, more news tomorrow.'),
            post('past-today', 'We reset Codex limits on 2027-01-02.'),
            post('guide', 'Antigravity quota reset guide launches tomorrow.', 'agy'),
            post('guide-date', 'Antigravity quota reset guide launches on 2027-01-05.', 'agy'),
            post('brief-guide', 'Codex limits reset guide launches tomorrow.'),
        ]
        self.assertEqual(self.check_core(posts)['notices'], [])

    def test_other_sentence_context_does_not_hide_announcement(self):
        cases = [
            (post('signin', 'Codex limits will reset tomorrow. Sign in to check your updated quota.'),
             [notice('signin')]),
            (post('email', 'Antigravity quota resets on 2027-01-05. Check your email for details.', 'agy'),
             [notice('email', '2027-01-05', 'agy')]),
            (post('login', 'Sorry for the login outage earlier. Codex limits will reset tomorrow.'),
             [notice('login')]),
            (post('inline-email', 'Codex limits will reset tomorrow, check your email for details.'),
             [notice('inline-email')]),
        ]
        for item, expected in cases:
            with self.subTest(uid=item['id']):
                self.assertEqual(self.check_core([item])['notices'], expected)

    def test_completed_resets_are_ignored_even_on_today(self):
        posts = [
            post('is-complete', 'Antigravity quota reset for 2027-01-02 is complete.', 'agy'),
            post('have-completed', 'We have completed the Codex limits reset on 2027-01-02.'),
            post('completed', 'We completed the Antigravity quota reset on 2027-01-02.', 'agy'),
            post('earlier', 'Codex limits reset earlier today on 2027-01-02.'),
        ]
        self.assertEqual(self.check_core(posts)['notices'], [])

    def test_unrelated_object_resets_are_ignored(self):
        for source in ('codex', 'agy'):
            for uid, text in [
                ('cache', 'Cache reset tomorrow reduces memory usage.'),
                ('server', 'Server reset tomorrow restores capacity.'),
                ('router', 'Router reset tomorrow improves capacity.'),
            ]:
                with self.subTest(source=source, uid=uid):
                    self.assertEqual(
                        self.check_core([post(uid, text, source)])['notices'], []
                    )

    def test_reset_before_object_remains_supported_and_volcano_is_ignored(self):
        self.assertEqual(
            self.check_core([post('obj', 'Codex will reset limits tomorrow.')])['notices'],
            [notice('obj')],
        )
        volcano = [
            post('v1', 'Codex limits will reset tomorrow in 火山.'),
            post('v2', 'Volcengine quota resets tomorrow.', 'agy'),
        ]
        self.assertEqual(self.check_core(volcano)['notices'], [])

    def test_invalid_sources_ids_and_future_posts(self):
        posts = [post('future', published='2027-01-02T20:00:01Z')]
        saved = []
        for source in ('volcengine', 'unknown', 'CODEX', ''):
            posts.append(post('bad', source=source))
            saved.append(notice('bad', source=source))
        for uid in ('', '  '):
            posts.append(post(uid))
            saved.append(notice(uid))
        self.assertEqual(self.check_core(posts, saved)['notices'], [])

    def test_tomorrow_uses_pacific_post_day(self):
        for published, now, expected in [
            ('2027-01-01T07:59:59Z', '2027-01-01T08:01:00Z', '2027-01-01'),
            ('2027-01-01T08:00:00Z', '2027-01-01T08:01:00Z', '2027-01-02'),
            # Adding 24 hours at these local times would skip or repeat a date.
            ('2027-03-14T07:30:00Z', '2027-03-14T08:00:00Z', '2027-03-14'),
            ('2027-11-07T07:30:00Z', '2027-11-07T09:00:00Z', '2027-11-08'),
        ]:
            with self.subTest(published=published):
                posts = [post('p', published=published)]
                self.assertEqual(self.check_core(posts, now=now)['notices'], [notice('p', expected)])

    def test_strict_dates(self):
        def dated(day):
            return post(day, 'Antigravity quota resets on ' + day, 'agy')

        invalid = ['2027-02-29', '2028-02-30', '2027-04-31', '2027-13-01',
                   '2028-00-01', '2027-02-00', '2027-2-03', '2027-02-031']
        self.assertEqual(self.check_core([dated(d) for d in invalid],
                                        [notice(d, d) for d in invalid])['notices'], [])
        leap = '2028-02-29'
        self.assertEqual(self.check_core([dated(leap)])['notices'], [notice(leap, leap, 'agy')])

    def test_expiry_at_pacific_midnight_with_and_without_posts(self):
        saved = [notice('old', '2027-01-01'), notice('today', '2027-01-02', read=True)]
        posts = [post('p', published='2027-01-01T19:00:00Z')]
        before = '2027-01-03T07:59:59Z'
        after = '2027-01-03T08:00:00Z'
        self.assertEqual(self.check_core(saved=saved, now=before)['notices'], saved[1:])
        self.assertEqual(self.check_core(posts, now=before)['notices'], [notice('p', '2027-01-02')])
        self.assertEqual(self.check_core(saved=saved, now=after)['notices'], [])
        self.assertEqual(self.check_core(posts, now=after)['notices'], [])

    def test_merge_preserves_read_and_original_id_per_source_day(self):
        read = notice('original', read=True)
        saved = [notice('other'), read, notice('later')]
        posts = [post('new'), post('a', 'Antigravity quota resets on 2027-01-03', 'agy')]
        merged = self.check_core(posts * 2, saved)['notices']
        self.assertCountEqual(merged, [read, notice('a', source='agy')])
        self.assertCountEqual(self.check_core(posts, merged)['notices'], merged)
        self.assertEqual(self.check_core([post('replacement')], [notice('first')])['notices'],
                         [notice('first')])

    def test_logo(self):
        ticks = list(range(512)) + [-1, -(2**63), 2**63 - 1]
        output = self.check_core(ticks=ticks)
        animated, reduced = output['animated'], output['reduced']
        for frame in animated + reduced:
            self.assertRegex(frame, r'\A[ -~]{3,5}\Z')
        self.assertEqual(len(set(map(len, animated + reduced))), 1)
        self.assertEqual(len(set(reduced)), 1)
        cycle = animated[:512]
        self.assertGreater(len(set(cycle)), 1)
        self.assertTrue(any(cycle[p:] == cycle[:-p] for p in range(2, 257)))
