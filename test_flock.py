"""Verify deterministic ASCII animation loops without a display or user data."""
from pathlib import Path
import subprocess
import tempfile
import unittest


class CharacterArtTests(unittest.TestCase):
    def run_checks(self, *sources):
        with tempfile.TemporaryDirectory() as tmp:
            binary = Path(tmp) / 'flock'
            subprocess.run(['/usr/bin/swiftc', 'Sources/Flock.swift', *sources,
                            '-o', binary], check=True)
            result = subprocess.run([binary], stderr=subprocess.PIPE, text=True, errors='replace')
            if result.returncode:
                diagnostic = '\n'.join(result.stderr.splitlines()[:5])
                self.fail(f'{sources[-1]} exited with {result.returncode}\n{diagnostic}')

    def test_single_rotating_mark_flight_loop_bounds_and_still_frames(self):
        self.run_checks('Tests/FlockChecks.swift')

    def test_rendered_marks_slow_flight_and_continuous_motion_60fps(self):
        self.run_checks('Sources/MarkSurface.swift', 'Tests/MarkSceneChecks.swift')
