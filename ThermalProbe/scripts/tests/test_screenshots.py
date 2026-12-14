"""Exercise the screenshot check without Xcode, hardware or a simulator."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]
MEDIA = ROOT / 'docs/media/screenshots'


class ScreenshotTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.output = Path(folder.name)
        for path in MEDIA.iterdir():
            if path.is_file():
                (self.output / path.name).write_bytes(path.read_bytes())
        self.manifest = self.output / 'screenshots.json'

    def check(self, expected_error=None):
        result = subprocess.run([ROOT / 'run.sh', '--screenshots', '--check', '--output', self.output],
                                text=True, capture_output=True)
        if expected_error:
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(expected_error, result.stderr)
        else:
            self.assertEqual(result.returncode, 0, result.stderr)

    def test_current_then_changed_or_missing_image(self):
        self.check()
        image = self.output / 'camera.webp'
        image.write_bytes(b'changed')
        self.check('checksums changed')
        image.unlink()
        self.check('camera.webp')

    def test_missing_manifest(self):
        self.manifest.unlink()
        self.check('screenshots.json')

    def test_stale_sources_and_incomplete_set(self):
        saved = json.loads(self.manifest.read_text())
        del saved['images']['gallery.webp']
        self.manifest.write_text(json.dumps(saved))
        self.check('Screenshot set')
        saved['sources']['ThermalProbe/App/Sources/CameraScreen.swift'] = 'old'
        self.manifest.write_text(json.dumps(saved))
        self.check('UI sources changed')
