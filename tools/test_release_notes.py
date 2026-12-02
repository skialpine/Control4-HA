"""Release notes and the pull request gate, built from CHANGELOG.md."""

import subprocess
import tempfile
import unittest
from pathlib import Path

from release_notes import (
    MARKER,
    ReleaseNotesError,
    check,
    check_pr,
    notes,
    release,
    section_text,
)

TEMPLATE = """# Changelog

<!--
## v[Version] - YYYY-MM-DD

### Added
- Added
-->
"""

CHANGELOG = TEMPLATE + """
## Unreleased

### Fixed
- Fixed a later thing.

## v2026120201 - 2026-12-02

### Added
- New Fan driver.

<!-- A comment is not an entry. -->

## v2026112426 - 2026-11-24

### Fixed
- Fixed an older thing.
"""


class SectionTests(unittest.TestCase):
    def test_extraction_stops_at_the_next_heading(self):
        self.assertEqual(
            section_text(CHANGELOG, "2026120201"),
            "## v2026120201 - 2026-12-02\n\n### Added\n- New Fan driver.\n\n"
            "<!-- A comment is not an entry. -->\n",
        )

    def test_missing_section_names_the_revision(self):
        with self.assertRaisesRegex(ReleaseNotesError, "no section for v2026120301"):
            section_text(CHANGELOG, "2026120301")

    def test_section_with_only_headings_and_comments_is_empty(self):
        text = CHANGELOG.replace("- New Fan driver.\n", "")
        with self.assertRaisesRegex(ReleaseNotesError, "v2026120201 has no entries"):
            section_text(text, "2026120201")

    def test_template_comment_is_not_a_section(self):
        # Its "## v[Version] - YYYY-MM-DD" would otherwise be a malformed heading.
        self.assertEqual(check(TEMPLATE + "\n## Unreleased\n"), [])


class NotesTests(unittest.TestCase):
    def test_preview_tag_maps_to_its_revision(self):
        body = notes(CHANGELOG, "owner/repo", "v2026120201-beta.1")
        self.assertTrue(body.startswith(MARKER + "\n### Added\n- New Fan driver.\n"))
        self.assertNotIn("## v2026120201", body)
        self.assertNotIn("older thing", body)
        self.assertIn(
            "\n## Manuals\n\n- [Quick Start](https://github.com/owner/repo/releases"
            "/download/v2026120201-beta.1/",
            body,
        )

    def test_tag_without_a_section_fails(self):
        with self.assertRaisesRegex(ReleaseNotesError, "v2026120301"):
            notes(CHANGELOG, "owner/repo", "v2026120301-beta.1")


class ReleaseTests(unittest.TestCase):
    def test_moves_the_unreleased_entries_under_the_revision(self):
        text = release(CHANGELOG, "2026120301", "2026-12-03")
        self.assertIn(
            "## Unreleased\n\n## v2026120301 - 2026-12-03\n\n### Fixed\n"
            "- Fixed a later thing.\n\n## v2026120201 - 2026-12-02\n",
            text,
        )
        self.assertEqual(check(text), [])
        self.assertIn("v2026120301 - 2026-12-03", section_text(text, "2026120301"))

    def test_refuses_an_empty_unreleased(self):
        text = release(CHANGELOG, "2026120301", "2026-12-03")
        with self.assertRaisesRegex(ReleaseNotesError, "no Unreleased entries"):
            release(text, "2026120302", "2026-12-03")

    def test_refuses_an_existing_revision(self):
        with self.assertRaisesRegex(ReleaseNotesError, "already has .* v2026120201"):
            release(CHANGELOG, "2026120201", "2026-12-03")

    def test_first_release_into_a_changelog_ending_at_unreleased(self):
        text = release(
            TEMPLATE + "\n## Unreleased\n\n- New Fan driver.\n",
            "2026120301",
            "2026-12-03",
        )
        self.assertTrue(
            text.endswith(
                "## Unreleased\n\n## v2026120301 - 2026-12-03\n\n- New Fan driver.\n"
            )
        )


class CheckTests(unittest.TestCase):
    def test_valid_changelog(self):
        self.assertEqual(check(CHANGELOG), [])

    def test_missing_unreleased(self):
        text = CHANGELOG.replace("## Unreleased\n", "")
        self.assertEqual(check(text), ["The first section must be ## Unreleased."])

    def test_malformed_heading(self):
        text = CHANGELOG.replace("## v2026112426 - 2026-11-24", "## v2026112426")
        self.assertIn("must be", check(text)[0])

    def test_revisions_newest_first(self):
        text = CHANGELOG.replace("v2026112426 - 2026-11-24", "v2026120301 - 2026-12-03")
        self.assertEqual(
            check(text), ["v2026120301 must come after v2026120201: newest first."]
        )


class CheckPullRequestTests(unittest.TestCase):
    """The gate against a real repository: a main branch and a change on top."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.repo = Path(self.tmp.name)
        self.git("init", "-q", "-b", "main")
        self.write("CHANGELOG.md", CHANGELOG)
        self.write("drivers/fan/driver.lua", "-- fan\n")
        self.commit("base")

    def tearDown(self):
        self.tmp.cleanup()

    def git(self, *args):
        subprocess.run(
            [
                "git",
                "-c",
                "user.name=t",
                "-c",
                "user.email=t@example.invalid",
                "-c",
                "commit.gpgsign=false",
                *args,
            ],
            cwd=self.repo,
            check=True,
            capture_output=True,
        )

    def write(self, path, text):
        (self.repo / path).parent.mkdir(parents=True, exist_ok=True)
        (self.repo / path).write_text(text)

    def commit(self, message):
        self.git("add", "-A")
        self.git("commit", "-q", "-m", message)

    def test_driver_change_without_an_entry_fails(self):
        self.write("drivers/fan/driver.lua", "-- fan v2\n")
        self.commit("change")
        with self.assertRaisesRegex(ReleaseNotesError, "drivers/fan/driver.lua"):
            check_pr("main~1", False, cwd=self.repo)

    def test_driver_change_with_an_entry_passes(self):
        self.write("drivers/fan/driver.lua", "-- fan v2\n")
        self.write(
            "CHANGELOG.md",
            CHANGELOG.replace(
                "- Fixed a later thing.\n", "- Fixed a later thing.\n- Fixed the fan.\n"
            ),
        )
        self.commit("change")
        self.assertIn("Adds 1", check_pr("main~1", False, cwd=self.repo))

    def test_label_skips_the_gate(self):
        self.write("src/ha/x.lua", "-- x\n")
        self.commit("change")
        self.assertIn("skip-release-notes", check_pr("main~1", True, cwd=self.repo))

    def test_change_outside_the_drivers_passes(self):
        self.write("tools/x.py", "")
        self.commit("change")
        self.assertIn("No change", check_pr("main~1", False, cwd=self.repo))

    def test_unknown_base_fails_rather_than_passing(self):
        with self.assertRaisesRegex(ReleaseNotesError, "git merge-base"):
            check_pr("origin/no-such-branch", False, cwd=self.repo)


if __name__ == "__main__":
    unittest.main()
