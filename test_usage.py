"""Offline Swift test harness. Dates are Unix seconds."""
from datetime import datetime
import json
import pathlib
import subprocess
import tempfile
import unittest


def seconds(iso):
    return int(datetime.fromisoformat(iso).timestamp())


def sample(source, at, tokens):
    return dict(source=source, at=at, tokens=tokens)


class UsageTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.binary = str(pathlib.Path(tmp.name) / 'UsageTest')
        subprocess.run(['/usr/bin/swiftc', 'Sources/UsageCore.swift', 'Tests/main.swift',
                        '-o', cls.binary], check=True)

    def report(self, samples, now, zone='Asia/Shanghai', **kwargs):
        query = dict(now=now, zone=zone, samples=samples, **kwargs)
        return json.loads(subprocess.check_output([self.binary], input=json.dumps(query).encode()))

    def test_empty_counts(self):
        report = self.report([], 1700000000)
        for source in ['agy', 'codex', 'volcano']:
            self.assertEqual(report[source], {'day': 0, 'week': 0, 'month': 0})
        self.assert_money(report, 3000, 0, 20_000_000_000)

    def assert_money(self, report, budget, spent, tokens_left):
        for field in ('weekBudget', 'weekSpent', 'weekLeft', 'weekTokensLeft'):
            self.assertNotIn(field, report)
        self.assertAlmostEqual(report['monthBudget'], budget)
        self.assertAlmostEqual(report['monthSpent'], spent)
        self.assertAlmostEqual(report['monthLeft'], max(budget - spent, 0))
        self.assertEqual(report['monthTokensLeft'], tokens_left)

    def test_monthly_balance_resets_only_at_local_month_start(self):
        midnight = seconds('2027-01-01T00:00:00+08:00')
        samples = [sample('volcano', midnight - 1, 19_999_999_999),
                   sample('volcano', midnight, 100_000_000)]
        shanghai = self.report(samples, midnight)
        utc = self.report(samples, midnight, zone='UTC')
        self.assertEqual(shanghai['volcano']['week'], 20_099_999_999)
        self.assert_money(shanghai, 3000, 15, 19_900_000_000)
        self.assert_money(utc, 3000, 3014.99999985, 0)
        self.assert_money(self.report(samples, midnight - 1), 3000, 2999.99999985, 1)
        monday = seconds('2027-01-04T00:00:00+08:00')
        self.assertEqual(self.report(samples, monday)['volcano']['week'], 0)
        self.assert_money(self.report(samples, monday), 3000, 15, 19_900_000_000)

    def test_inclusive_boundaries_and_sources(self):
        month = seconds('2024-03-01T00:00:00+08:00')
        monday = seconds('2024-03-04T00:00:00+08:00')
        today = seconds('2024-03-06T00:00:00+08:00')
        now = seconds('2024-03-06T12:00:00+08:00')
        report = self.report([
            sample('agy', month - 1, 1), sample('agy', month, 2),
            sample('agy', monday - 1, 4), sample('agy', monday, 8),
            sample('agy', today - 1, 16), sample('agy', today, 32),
            sample('agy', now, 64), sample('agy', now + 1, 128),
            sample('agy', now, -10),
            sample('codex', monday, 4_000_000_000),
            sample('codex', now, 5_000_000_000),
            sample('volcano', month, 100_000_000),
            sample('volcano', now, 1_234_567),
            sample('volcano', now, -500), sample('volcano', now + 1, 5000),
        ], now)
        self.assertEqual(report['agy'], dict(day=96, week=120, month=126))
        self.assertEqual(report['codex'], dict(day=5_000_000_000, week=9_000_000_000,
                                              month=9_000_000_000))
        self.assertEqual(report['volcano'], dict(day=1_234_567, week=1_234_567,
                                                month=101_234_567))
        self.assert_money(report, 3000, 15.18518505, 19_898_765_433)

    def test_zone_changes_all_three_boundaries(self):
        # April 1 is Monday in Shanghai while UTC is still Sunday, March 31.
        now = seconds('2024-04-01T00:30:00+08:00')
        samples = [sample('codex', seconds('2024-03-31T23:59:59+08:00'), 7)]
        shanghai = self.report(samples, now)
        utc = self.report(samples, now, zone='UTC')
        self.assertEqual(shanghai['codex'], dict(day=0, week=0, month=0))
        self.assertEqual(utc['codex'], dict(day=7, week=7, month=7))
        self.assert_money(shanghai, 3000, 0, 20_000_000_000)
        self.assert_money(utc, 3000, 0, 20_000_000_000)

    def test_full_week_across_leap_february(self):
        now = seconds('2024-03-01T00:00:00+08:00')
        report = self.report([
            sample('volcano', seconds('2024-02-26T00:00:00+08:00'), 200_000_000),
            sample('volcano', now - 1, 50_000_000),
            sample('volcano', now, 100_000_000),
        ], now, monthlyYuan=120.5, pricePerYi=12.5)
        self.assertEqual(report['volcano'], dict(day=100_000_000, week=350_000_000,
                                                month=100_000_000))
        self.assert_money(report, 120.5, 12.5, 864_000_000)

    def test_month_overspent_before_current_week(self):
        now = seconds('2024-03-06T12:00:00+08:00')
        report = self.report([
            sample('volcano', seconds('2024-03-03T23:59:59+08:00'), 21_000_000_000),
        ], now)
        self.assert_money(report, 3000, 3150, 0)

    def test_midnight_dst_does_not_remove_monday_first_hour(self):
        report = self.report([
            sample('volcano', seconds('2018-10-29T00:00:00-03:00'), 100_000_000),
            sample('volcano', seconds('2018-10-28T23:59:59-03:00'), 5),
        ], seconds('2018-11-04T12:00:00-02:00'), 'America/Sao_Paulo')
        self.assertEqual(report['volcano'], dict(day=0, week=100_000_000, month=0))
        self.assert_money(report, 3000, 0, 20_000_000_000)
