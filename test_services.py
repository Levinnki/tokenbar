"""Model attribution and custom service settings in a disposable, offline home."""
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import tempfile
import unittest
from test_sources import field, event, frame


class ServicesTest(unittest.TestCase):
    def test_usage_and_settings(self):
        with tempfile.TemporaryDirectory() as root:
            home = Path(root)
            folder = home / ".gemini/antigravity-cli/conversations"
            folder.mkdir(parents=True)
            db = sqlite3.connect(folder / "demo.db")
            db.execute("CREATE TABLE steps(metadata blob,status int,step_payload blob,step_type int)")
            stamp = field(1, field(1, 1798733100))
            for suffix in [field(24, field(8, b"gemini-test")) + field(9, field(2, 10)),
                           field(11, 4821)]:
                db.execute("INSERT INTO steps VALUES (?,3,zeroblob(20),15)", (stamp + suffix,))
            db.commit()
            db.close()
            # Instructions and tool output can easily exceed the old 64 KiB cap.
            extra = home / "more"
            codex = extra / ".codex/sessions"
            claude = extra / ".claude/projects"
            codex.mkdir(parents=True)
            claude.mkdir(parents=True)
            large = "x" * 87000
            turn = dict(type="turn_context", payload=dict(model="large-context", text=large))
            meta = dict(type="session_meta", payload=dict(model_provider="lab"))
            raw = (json.dumps(meta) + "\n" + json.dumps(turn) + "\n").encode()
            final = json.loads(event(10, 10))
            final["payload"].update(model="", model_provider=False)
            raw += json.dumps(final).encode()
            (codex / "one.jsonl.zst").write_bytes(frame(raw))
            msg = dict(type="assistant", timestamp="2027-01-01T00:00:00Z",
                       message=dict(id="large", model="claude", content=[dict(text=('文\\"' + large) * 31)],
                                    usage=dict(input_tokens=12, output_tokens=7)))
            damaged = json.dumps(msg).replace('"content": [', '"content": [invalid, ').replace(
                '"input_tokens": 12', '"input_tokens": 1200')
            bad_escape = json.dumps(msg).replace("x" * 20000, "x" * 4000 + r"\q", 1).replace(
                '"input_tokens": 12', '"input_tokens": 1500')
            (claude / "large.jsonl").write_text("\n".join([json.dumps(msg), damaged, bad_escape]))
            (codex / "negative.jsonl").write_bytes(event(17, 17) + event(-(2**63), 5) + event(19, None))
            opencode = extra / ".local/share/opencode"
            opencode.mkdir(parents=True)
            db = sqlite3.connect(opencode / "opencode.db")
            db.execute("CREATE TABLE session_message (type text,time_created int,data text)")
            for key in [False, {}, ""]:
                record = dict(model=dict(providerID=key, modelID=key, id="fallback"), tokens=dict(input=10))
                db.execute("INSERT INTO session_message VALUES ('assistant',?,?)", (1798733100000, json.dumps(record)))
            db.commit()
            db.close()
            # A modern table with an invalid schema cannot authorize use of stale legacy rows.
            broken = home / "broken/.local/share/opencode"
            broken.mkdir(parents=True)
            db = sqlite3.connect(broken / "opencode.db")
            db.execute("CREATE TABLE session_message (type text)")
            db.execute("CREATE TABLE message (time_created int, data text)")
            legacy = dict(role="assistant", providerID="volcengine", tokens=dict(input=90))
            db.execute("INSERT INTO message VALUES (?,?)", (1798733100000, json.dumps(legacy)))
            db.commit()
            db.close()
            objects = []
            for src in ["Sources/LogReader.c", "Vendor/zstd/zstddeclib.c"]:
                obj = home / (Path(src).stem + ".o")
                subprocess.run(["/usr/bin/clang", "-IVendor/zstd", "-c", src, "-o", obj], check=True)
                objects.append(obj)
            sources = [p for p in Path("Sources").glob("*.swift") if p.name != "main.swift"]
            sources += list(Path("Vendor/Txray").glob("*.swift"))
            binary = home / "services"
            subprocess.run(["/usr/bin/swiftc", "-import-objc-header", "Sources/LogReader.h",
                            *sources, "Tests/ServiceChecks.swift", *objects, "-o", binary], check=True)
            env = dict(os.environ, HOME=root, CFFIXED_USER_HOME=root, TZ="Asia/Shanghai")
            subprocess.run([binary, home], env=env, cwd=root, check=True)
