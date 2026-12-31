"""Test Dashboard dates and two-finger input using synthetic usage and events."""
from datetime import date, timedelta
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


class ChartTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with tempfile.TemporaryDirectory() as home:
            binary = str(Path(home) / 'chart')
            objs = []
            for name in ['Sources/LogReader.c', 'Vendor/zstd/zstddeclib.c']:
                obj = str(Path(home) / (Path(name).stem + '.o'))
                subprocess.run(['/usr/bin/clang', '-IVendor/zstd', '-c', name, '-o', obj], check=True)
                objs.append(obj)
            sources = sorted(p for p in Path('Sources').glob('*.swift') if p.name != 'main.swift')
            sources.extend(sorted(Path('Vendor/Txray').glob('*.swift')))
            subprocess.run(['/usr/bin/swiftc', '-import-objc-header', 'Sources/LogReader.h',
                            *sources, 'Tests/ChartChecks.swift', 'Tests/TrackpadChecks.swift',
                            *objs, '-o', binary], check=True)
            env = dict(os.environ, HOME=home, CFFIXED_USER_HOME=home, TZ='America/Los_Angeles')
            cls.states = json.loads(subprocess.check_output([binary], cwd=home, env=env))
            env['TZ'] = 'America/Sao_Paulo'
            cls.brazil = json.loads(subprocess.check_output([binary], cwd=home, env=env))

    def check_window(self, name, selected, end=0):
        def day(offset):
            return (date(2026, 11, 2) + timedelta(days=offset)).isoformat()

        def count(offset):
            return {-1: 29, 0: 40}.get(offset, 10 + offset)

        state = self.states[name]
        expected = [[day(i) + ' 00:00:00', count(i)] for i in range(end - 6, end + 1)]
        self.assertEqual(state['bars'], expected, name)
        self.assertEqual(state['date'], day(selected), name)
        self.assertEqual(state['total'], count(selected), name)
        self.assertEqual(state['live'], selected == 0, name)

    def test_two_finger_pan_moves_the_plot_without_changing_selection(self):
        touch = self.states['touch']
        for stage, end, selected in [
            ('partial', 0, 0), ('older', -1, 0), ('pastWeek', -8, 0),
            ('ignored', -8, 0), ('refresh', -8, 0), ('newer', -5, 0),
            ('clicked', -5, -9), ('panHome', 0, -9), ('oldest', -22, 0),
            ('today', 0, 0), ('midnight', 0, 0), ('closed', 0, 0),
        ]:
            with self.subTest(stage=stage):
                self.assertEqual(touch[stage + '.end'], end)
                self.assertEqual(touch[stage + '.tokens'], 40 + end)
                self.assertEqual(touch[stage + '.selected'], selected)

    def test_pan_preserves_fractional_motion_through_refresh_and_midnight(self):
        touch = self.states['touch']
        for stage, points in [
            ('partial', 12), ('older', 62), ('pastWeek', 482), ('ignored', 482),
            ('refresh', 482), ('newer', 302), ('clicked', 302), ('panHome', 0),
            ('today', 0), ('midnight', 97), ('closed', 0),
        ]:
            with self.subTest(stage=stage):
                self.assertEqual(touch[stage + '.points'], points)

    def test_yesterday_preserves_all_bars_including_today(self):
        self.check_window('initial', 0)
        self.assertEqual(self.states['yesterday']['bars'], self.states['initial']['bars'])
        self.check_window('yesterday', -1)

    def test_steps_across_month_change_only_the_report(self):
        for name, selected in [('october', -2), ('november', -1), ('today', 0)]:
            with self.subTest(name=name):
                self.check_window(name, selected)

    def test_window_moves_only_as_far_as_needed(self):
        for name, selected, end in [('leftEdge', -6, 0), ('back', -7, -1), ('older', -8, -2),
                                    ('rightEdge', -2, -2), ('forward', -1, -1), ('restored', 0, 0)]:
            with self.subTest(name=name):
                self.check_window(name, selected, end)

    def test_clear_and_future_restore_live_readout(self):
        for name in ['cleared', 'future']:
            with self.subTest(name=name):
                self.check_window(name, 0)

    def test_repeated_day_selection_publishes_only_once(self):
        self.assertEqual(self.states['selectionChanges'], 1)

    def test_midnight_keeps_history_visible_until_returning_to_today(self):
        before = self.states['leftEdge']['bars']
        past, live = self.states['midnight'], self.states['newToday']
        self.assertEqual([d for d, _ in past['bars']], [d for d, _ in before])
        self.assertEqual(past['bars'][-1][1], 540)
        self.assertEqual(past['date'], '2026-10-27')
        self.assertTrue(live['live'])
        self.assertEqual(live['bars'][-1], ['2026-11-03 00:00:00', 0])
        self.assertEqual(live['bars'][:-1], past['bars'][1:])

    def test_short_day_does_not_take_the_following_midnight(self):
        short, after = self.brazil['shortDay'], self.brazil['afterShortDay']
        self.assertEqual(short['bars'][:2], [['2018-11-04 01:00:00', 9], ['2018-11-05 00:00:00', 12]])
        self.assertEqual((short['date'], short['total']), ('2018-11-04', 9))
        self.assertEqual((after['date'], after['total']), ('2018-11-05', 12))
        self.assertEqual(after['bars'], short['bars'])
