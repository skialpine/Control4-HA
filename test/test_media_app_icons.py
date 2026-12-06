import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import media_apps


class MediaAppIconTest(unittest.TestCase):
    def setUp(self):
        self.apps = media_apps.load()
        self.record = json.loads(media_apps.ICON_LOCK.read_text())
        self.folder = TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)

    def stale(self, record):
        lock = Path(self.folder.name) / "icons.lock.json"
        lock.write_text(json.dumps(record))
        with mock.patch.object(media_apps, "ICON_LOCK", lock):
            return media_apps.stale_icons(self.apps)

    def test_committed_icons_match_their_sources(self):
        self.assertEqual(self.stale(self.record), [])

    def test_an_icon_source_changed_since_rendering_is_stale(self):
        slug = self.apps[0]["slug"]
        self.record[slug]["source"] = "0" * 64
        self.assertEqual(
            self.stale(self.record),
            [f"resources/media-apps/tiles/{slug}/device/experience_90.png"],
        )

    def test_every_app_has_only_its_tile(self):
        for app in self.apps:
            self.assertEqual(media_apps.icon_sizes(app), media_apps.TILE_SIZES)
        self.assertNotIn("custom", self.record)

    def test_an_icon_file_that_differs_from_the_rendering_is_stale(self):
        slug = self.apps[0]["slug"]
        self.record[slug]["files"][media_apps.LOGO_ICON] = "0" * 64
        self.assertEqual(
            self.stale(self.record),
            [f"resources/media-apps/tiles/{slug}/device/experience_90.png"],
        )

if __name__ == "__main__":
    unittest.main()
