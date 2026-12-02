#!/usr/bin/env python3
"""Tests for the installer manual checks and assembly."""

import contextlib
import io
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))

import manuals  # noqa: E402


class InFakeRepository(unittest.TestCase):
    """A repository with two drivers and one manual, so checks can be broken on purpose."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        for name in ("light", "fan"):
            folder = self.root / "drivers" / name
            (folder / "www" / "documentation").mkdir(parents=True)
            (folder / "driver.c4zproj").write_text("<Driver/>")
            (folder / "www" / "documentation" / "index.md").write_text(
                f"# {name.title()}\n\nAbout {name}.\n"
            )
        (self.root / "documentation" / "manuals").mkdir(parents=True)
        (self.root / "documentation" / "shared.md").write_text(
            "## Shared\n\nShared text.\n"
        )
        self.manual = self.root / "documentation" / "manuals" / "installation-manual.md"
        for name, value in (("ROOT", self.root), ("SOURCE_DIR", self.manual.parent)):
            patcher = patch.object(manuals, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def write(self, text):
        self.manual.write_text(text)


class CoverageTest(InFakeRepository):
    def test_every_driver_with_a_chapter_or_a_shared_section_passes(self):
        self.write(
            "# Manual\n\n<!-- #chapter drivers/light/www/documentation/index.md -->\n\n## Fans\n\n<!-- #covers fan -->\n"
        )
        self.assertEqual(manuals.check_coverage(self.manual), [])

    def test_a_driver_without_a_section_is_named(self):
        self.write(
            "# Manual\n\n<!-- #chapter drivers/light/www/documentation/index.md -->\n"
        )
        problems = manuals.check_coverage(self.manual)
        self.assertEqual(len(problems), 1)
        self.assertIn("no section for the fan driver", problems[0])


class LinkTest(InFakeRepository):
    def test_working_links_pass(self):
        self.write(
            "# Manual\n\n[Shared](../shared.md) and [the light](#chapter-drivers-light-www-documentation-index-md)\n\n"
            "<!-- #chapter drivers/light/www/documentation/index.md -->\n"
        )
        self.assertEqual(manuals.check_links(self.manual), [])

    def test_a_broken_link_and_a_missing_image_are_each_named(self):
        self.write(
            "# Manual\n\n[Gone](../missing.md)\n\n![Logo](../images/logo.png)\n\n[Nowhere](#no-such-section)\n"
        )
        problems = "\n".join(manuals.check_links(self.manual))
        self.assertIn("missing file documentation/missing.md", problems)
        self.assertIn("missing image documentation/images/logo.png", problems)
        self.assertIn("missing section #no-such-section", problems)

    def test_a_missing_chapter_is_named(self):
        self.write(
            "# Manual\n\n<!-- #chapter drivers/lock/www/documentation/index.md -->\n"
        )
        self.assertIn(
            "drivers/lock/www/documentation/index.md",
            manuals.check_links(self.manual)[0],
        )


class AssemblyTest(InFakeRepository):
    def test_a_chapter_starts_at_the_second_level_and_keeps_its_order(self):
        self.write(
            "# Manual\n\n<!-- #chapter drivers/light/www/documentation/index.md -->\n"
        )
        text = manuals.assemble(self.manual)
        self.assertIn("## Light", text)
        self.assertNotIn("\n# Light", text)

    def test_text_another_chapter_embeds_is_linked_not_repeated(self):
        light = self.root / "drivers" / "light" / "www" / "documentation" / "index.md"
        light.write_text(
            "# Light\n\n<!-- #embed ../../../../documentation/shared.md -->\n"
        )
        self.write(
            "# Manual\n\n<!-- #chapter documentation/shared.md -->\n\n"
            "<!-- #chapter drivers/light/www/documentation/index.md -->\n"
        )
        text = manuals.assemble(self.manual)
        self.assertEqual(text.count("Shared text."), 1)
        self.assertIn("See [Shared](#chapter-documentation-shared-md).", text)

    def test_only_the_open_source_text_is_used(self):
        light = self.root / "drivers" / "light" / "www" / "documentation" / "index.md"
        light.write_text(
            "# Light\n\n<!-- #ifdef DRIVERCENTRAL -->\nStore text.\n<!-- #endif -->\nPublic text.\n"
        )
        self.write(
            "# Manual\n\n<!-- #chapter drivers/light/www/documentation/index.md -->\n"
        )
        text = manuals.assemble(self.manual)
        self.assertIn("Public text.", text)
        self.assertNotIn("Store text.", text)

    def test_a_repository_link_to_a_chapter_goes_to_the_chapter(self):
        self.write(
            "# Manual\n\n<!-- #chapter documentation/shared.md -->\n\n"
            f"[Guide]({manuals.REPOSITORY}/blob/main/documentation/shared.md)\n"
        )
        self.assertIn(
            "[Guide](#chapter-documentation-shared-md)", manuals.assemble(self.manual)
        )

    def test_a_link_to_a_section_of_another_chapter_keeps_the_section(self):
        self.write(
            "# Manual\n\n<!-- #chapter documentation/shared.md -->\n\n"
            "[Here](../shared.md#shared) and "
            f"[there]({manuals.REPOSITORY}/blob/main/documentation/shared.md#shared)\n"
        )
        text = manuals.assemble(self.manual)
        self.assertIn("[Here](#shared)", text)
        self.assertIn("[there](#shared)", text)
        self.assertEqual(manuals.check_links(self.manual), [])

    def test_a_section_named_twice_or_missing_links_the_chapter_and_fails_the_check(
        self,
    ):
        light = self.root / "drivers" / "light" / "www" / "documentation" / "index.md"
        light.write_text("# Light\n\n## Shared\n\nAgain.\n")
        self.write(
            "# Manual\n\n<!-- #chapter documentation/shared.md -->\n\n"
            "<!-- #chapter drivers/light/www/documentation/index.md -->\n\n"
            "[Twice](../shared.md#shared) [Gone](../shared.md#gone)\n"
        )
        self.assertIn(
            "[Twice](#chapter-documentation-shared-md) "
            "[Gone](#chapter-documentation-shared-md)",
            manuals.assemble(self.manual),
        )
        problems = "\n".join(manuals.check_links(self.manual))
        self.assertIn("section #shared linked in", problems)
        self.assertIn("not the only one by that name", problems)
        self.assertIn("section #gone linked in", problems)

    def test_a_section_only_another_chapter_has_links_the_chapter_and_fails_the_check(
        self,
    ):
        self.write(
            "# Manual\n\n<!-- #chapter documentation/shared.md -->\n\n"
            "<!-- #chapter drivers/light/www/documentation/index.md -->\n\n"
            "[Wrong](../../drivers/light/www/documentation/index.md#shared)\n"
        )
        self.assertIn(
            "[Wrong](#chapter-drivers-light-www-documentation-index-md)",
            manuals.assemble(self.manual),
        )
        problems = "\n".join(manuals.check_links(self.manual))
        self.assertIn(
            "section #shared linked in #chapter-drivers-light-www-documentation-index-md"
            " is missing",
            problems,
        )

    def test_a_link_outside_the_manual_points_at_the_repository(self):
        self.write("# Manual\n\n[Guide](../shared.md#shared)\n")
        self.assertIn(
            f"({manuals.REPOSITORY}/blob/main/documentation/shared.md#shared)",
            manuals.assemble(self.manual),
        )


class CheckPdfsTest(unittest.TestCase):
    def test_both_manuals_must_be_present_and_not_empty(self):
        with tempfile.TemporaryDirectory() as tmp:
            docs = Path(tmp)
            (docs / "Control4-HA-Quick-Start.pdf").write_bytes(b"%PDF")
            (docs / "Control4-HA-Installation-Manual.pdf").write_bytes(b"")
            err = io.StringIO()
            with contextlib.redirect_stderr(err):
                self.assertEqual(manuals.check_pdfs(docs), 1)
            self.assertIn(
                "Control4-HA-Installation-Manual.pdf is missing or empty",
                err.getvalue(),
            )
            self.assertNotIn("Quick-Start", err.getvalue())


class CommandTest(unittest.TestCase):
    def test_pdf_names_lists_each_manual_once(self):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            self.assertEqual(manuals.main(["pdf-names"]), 0)
        self.assertEqual(out.getvalue().split(), list(manuals.MANUALS.values()))

    def test_build_all_builds_each_manual_into_the_folder(self):
        with patch.object(manuals, "build") as build:
            self.assertEqual(manuals.main(["build-all", "out", "2026120101"]), 0)
        self.assertEqual(
            [(c.args[0].name, c.args[1].name, c.args[2]) for c in build.call_args_list],
            [(s, pdf, "2026120101") for s, pdf in manuals.MANUALS.items()],
        )


class ReleaseNotesTest(unittest.TestCase):
    def test_the_notes_link_both_manuals_of_that_release(self):
        notes = manuals.release_notes("owner/repo", "v2026120101")
        base = "https://github.com/owner/repo/releases/download/v2026120101/"
        self.assertIn(f"({base}Control4-HA-Quick-Start.pdf)", notes)
        self.assertIn(f"({base}Control4-HA-Installation-Manual.pdf)", notes)


if __name__ == "__main__":
    unittest.main()
