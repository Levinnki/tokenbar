"""Offline panel navigation with synthetic actions and no application startup."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


class NavigationTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.binary = Path(tmp.name) / "navigation"
        cls.env = dict(os.environ, HOME=tmp.name, CFFIXED_USER_HOME=tmp.name)
        core = Path("Sources/Navigation.swift")
        sources = [core] if core.exists() else ["-D", "LEGACY_NAVIGATION"]
        subprocess.run(["/usr/bin/swiftc", "-parse-as-library", *sources,
                        "Tests/NavigationChecks.swift", "-o", cls.binary], check=True)

    def trace(self, *actions):
        return subprocess.check_output([self.binary, *actions], env=self.env,
                                       text=True).splitlines()

    def test_settings_children_return_to_settings_then_home(self):
        for child in ("services", "details", "txray"):
            with self.subTest(child=child):
                self.assertEqual(self.trace("preferences", child, "back", "back"),
                                 ["preferences usage idle", f"{child} preferences idle",
                                  "preferences usage idle", "usage - idle"])

    def test_direct_from_home(self):
        for child in ("details", "services", "inbox", "txray"):
            with self.subTest(child=child):
                self.assertEqual(self.trace(child, "back"),
                                 [f"{child} usage idle", "usage - idle"])

    def test_alternating_pages_follow_actual_route(self):
        for first, second in (("services", "details"), ("details", "services")):
            with self.subTest(first=first):
                route = ["preferences", first, second, first, second]
                states = self.trace(*route, *(["back"] * len(route)))
                self.assertEqual(states[len(route):], [
                    f"{first} {second} idle", f"{second} {first} idle",
                    f"{first} preferences idle", "preferences usage idle", "usage - idle"])

    def test_repeated_open_and_notice_refresh(self):
        for page in ("inbox", "details", "services", "txray"):
            with self.subTest(page=page):
                self.assertEqual(self.trace(page, page, page, "back"),
                                 [f"{page} usage idle"] * 3 + ["usage - idle"])

    def test_history_keeps_recent_steps_and_home(self):
        route = ["preferences"] + ["services", "details"] * 1024
        states = self.trace(*route, *(["back"] * len(route)))[len(route):]
        home = states.index("usage - idle")
        self.assertGreaterEqual(home, 2)
        self.assertLess(home, len(route) - 1)
        self.assertEqual(states[:home], [
            f"{route[-i-2]} {route[-i-3] if i + 1 < home else 'usage'} idle"
            for i in range(home)])
        self.assertEqual(states[home:], ["usage - idle"] * (len(route) - home))

    def test_editor_back_matches_cancel_without_consuming_history(self):
        for mode in ("add", "edit"):
            for exit_action in ("back", "cancel"):
                with self.subTest(mode=mode, exit_action=exit_action):
                    states = self.trace("preferences", "services", mode, exit_action,
                                        "back", "back")
                    self.assertEqual(states[2:], [
                        "services services editing", "services preferences idle",
                        "preferences usage idle", "usage - idle"])

    def test_done_and_reopen_discard_old_route_and_editor(self):
        for route in (["details", "preferences"], ["preferences", "services", "add"],
                      ["preferences", "services", "edit"]):
            with self.subTest(route=route):
                states = self.trace(*route, "reset", "txray", "back", "services", "back")
                self.assertEqual(states[len(route):], [
                    "usage - idle", "txray usage idle", "usage - idle",
                    "services usage idle", "usage - idle"])


class InboxReturnNavigationTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        root = Path(tmp.name)
        objects = []
        for src in ("Sources/LogReader.c", "Vendor/zstd/zstddeclib.c"):
            obj = root / (Path(src).stem + ".o")
            subprocess.run(["/usr/bin/clang", "-IVendor/zstd", "-c", src, "-o", obj], check=True)
            objects.append(obj)
        sources = [p for p in Path("Sources").glob("*.swift") if p.name != "main.swift"]
        sources += list(Path("Vendor/Txray").glob("*.swift"))
        cls.binary = root / "dashboard-navigation"
        subprocess.run(["/usr/bin/swiftc", "-import-objc-header", "Sources/LogReader.h",
                        "-D", "DASHBOARD_NAVIGATION", *sources,
                        "Tests/NavigationChecks.swift", *objects, "-o", cls.binary], check=True)
        cls.env = dict(os.environ, HOME=tmp.name, CFFIXED_USER_HOME=tmp.name)

    def trace(self, *actions):
        return subprocess.check_output([str(self.binary), *actions], env=self.env,
                                       text=True).splitlines()

    def test_back_to_inbox_marks_read_and_saves_without_requery_or_push(self):
        for origin in ("preferences", "txray"):
            with self.subTest(origin=origin):
                self.assertEqual(self.trace("inbox", origin, "post", "back", "back"), [
                    "inbox usage 0 0 idle",
                    f"{origin} inbox 0 0 idle",
                    f"{origin} inbox 1 1 idle",
                    "inbox usage 0 0 idle",
                    "usage - 0 0 idle",
                ])

    def test_notice_refresh_while_viewing_inbox_stays_read_and_unpushed(self):
        self.assertEqual(self.trace("inbox", "post", "back"), [
            "inbox usage 0 0 idle",
            "inbox usage 0 0 idle",
            "usage - 0 0 idle",
        ])
