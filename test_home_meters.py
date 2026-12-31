"""Offline home meter projection using synthetic services, samples and quotas."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


class HomeMetersTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with tempfile.TemporaryDirectory() as root:
            objects = []
            for src in ["Sources/LogReader.c", "Vendor/zstd/zstddeclib.c"]:
                obj = Path(root) / (Path(src).stem + ".o")
                subprocess.run(["/usr/bin/clang", "-IVendor/zstd", "-c", src, "-o", obj], check=True)
                objects.extend(["-Xlinker", obj])
            meters = Path("Sources/HomeMeters.swift")
            projection = [meters] if meters.exists() else ["-D", "EMPTY_HOME_METERS"]
            binary = Path(root) / "home-meters"
            subprocess.run(["/usr/bin/swiftc", "-import-objc-header", "Sources/LogReader.h",
                            "Sources/UsageCore.swift", "Sources/LocalData.swift",
                            "Sources/CodexReminder.swift", "Sources/ServiceCatalog.swift",
                            *projection, "Tests/HomeMetersChecks.swift", *objects, "-o", binary],
                           check=True)
            env = dict(os.environ, HOME=root, CFFIXED_USER_HOME=root, TZ="UTC")
            cls.data = json.loads(subprocess.check_output([binary], cwd=root, env=env))

    def test_legacy_and_explicit_billing(self):
        saved = self.data["saved"]
        self.assertEqual(saved[0]["name"], "legacy")
        self.assertEqual([s.get("billing") for s in saved], [None, "subscription", "tokens"])
        self.assertEqual(self.data.get("modes"), ["subscription"] * 3 + ["tokens"] * 5
                         + ["subscription", "subscription", "tokens"])

    def test_shared_budget_per_driver_and_provider(self):
        rows = self.data["gateways"]
        self.assertEqual([r["id"] for r in rows], ["Codex / lab", "OpenCode / lab", "OpenCode / openai"])
        for row, tokens, money, price, fraction in [
                (rows[0], 80_000_000, 8, 10, .8), (rows[1], 150_000_000, 30, 20, .75)]:
            self.assertEqual(row["tokensLeft"], tokens)
            self.assertAlmostEqual(row["left"], money)
            self.assertEqual(row["price"], price)
            self.assertAlmostEqual(row["fraction"], fraction)
        self.assertNotIn("tokensLeft", rows[2])

    def test_model_usage_shares_and_unpriced_source(self):
        rows = self.data["gateways"]
        self.assertEqual(len(rows), 3)
        self.assertCountEqual(rows[0]["models"], [
            dict(id="shared", tokens=15_000_000, estimated=False, share=.75),
            dict(id="<unknown>", tokens=5_000_000, estimated=True, share=.25)])
        for row, tokens in zip(rows[1:], [50_000_000, 42]):
            self.assertEqual(row["models"], [dict(id="shared", tokens=tokens, estimated=False, share=1)])

    def test_historical_month_excludes_future_and_same_week_december(self):
        rows = self.data["history"]
        self.assertTrue(rows)
        self.assertEqual(rows[0]["id"], "Codex / lab")
        self.assertEqual(rows[0]["tokensLeft"], 95_000_000)
        self.assertEqual(rows[0]["models"], [
            dict(id="<unknown>", tokens=5_000_000, estimated=True, share=1)])
        self.assertEqual([r["id"] for r in self.data["weekOnly"]], ["Codex / lab"])
        for row in rows[1:] + self.data["weekOnly"]:
            self.assertEqual(row["models"], [])
            self.assertNotIn("tokensLeft", row)

    def test_configured_discovered_and_disabled(self):
        self.assertEqual([r["id"] for r in self.data["disabled"]], ["OpenCode / lab"])
        self.assertEqual(self.data["removed"], [])
        manual = self.data["manual"]
        self.assertEqual([r["id"] for r in manual], ["Codex / lab"])
        self.assertNotIn("tokensLeft", manual[0])
        self.assertEqual(manual[0]["models"], [])
        self.assertEqual(manual[0]["quotas"], [])

    def test_current_snapshots_without_usage(self):
        rows = self.data["snapshots"]
        self.assertEqual([r["id"] for r in rows], ["Antigravity / antigravity", "Codex / openai"])
        self.assertEqual(self.data["hidden"], [])
        self.assertTrue(rows[0]["cached"])
        self.assertFalse(rows[1]["cached"])
        self.assertCountEqual([(q["name"], q["remaining"]) for q in rows[0]["quotas"]],
                              [("AGY-" + str(i), i / 10) for i in range(1, 5)])
        self.assertCountEqual(rows[1]["quotas"], [
            dict(name="week", remaining=.6, window="周", current=True, old=True, countdown="2h 0m"),
            dict(name="short", remaining=.4, window="5 小时", current=False, old=False, countdown="-")])

    def test_subscription_grouping_and_snapshot_isolation(self):
        rows = self.data["override"]
        self.assertEqual([r["id"] for r in rows], [
            "Claude Code / anthropic", "Codex / lab", "Antigravity / antigravity", "OpenCode / openai"])
        for row in rows:
            self.assertEqual(row["quotas"], [])
            self.assertNotIn("tokensLeft", row)
        for row in rows[:2]:
            self.assertEqual(row["billing"], "subscription")
            self.assertEqual(row["models"], [])
        self.assertEqual(rows[2]["models"], [dict(id="c", tokens=20, estimated=False, share=1)])
