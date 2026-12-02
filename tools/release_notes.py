#!/usr/bin/env python3
"""Release notes from CHANGELOG.md, the one record of what each release changes.

  release_notes.py section <revision>
      Print the changelog section of a revision, such as 2026120201. Exit 1,
      naming the revision, when it has no section or the section has no entries.

  release_notes.py notes <owner/repository> <tag>
      Print a release's notes: its revision's changelog entries, then the
      Manuals section. They start with MARKER, so a draft that has them is known.

  release_notes.py release [<revision> <date>]
      Move the Unreleased entries under a new "## v<revision> - <date>" heading,
      leaving an empty Unreleased above it. The default is the revision in
      VERSION and today's local date.

  release_notes.py check
      Exit 1 unless the changelog has an Unreleased heading first and every
      other section is headed "## vYYYYMMDDRR - YYYY-MM-DD", newest first.

  release_notes.py check-pr <base-ref>
      Exit 1 when the commits since <base-ref> change drivers/ or src/ but add
      no Unreleased entry, unless SKIP_RELEASE_NOTES is "true" (the pull request
      has the skip-release-notes label).

Standard library only: the release job runs it from a sparse checkout.
"""

from __future__ import annotations

import os
import re
import subprocess
import sys
from dataclasses import dataclass
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))

import manuals  # noqa: E402
import release_version  # noqa: E402

CHANGELOG = ROOT / "CHANGELOG.md"
UNRELEASED = "Unreleased"
MARKER = "<!-- release-notes -->"
# The paths whose changes reach installers, so need a changelog entry.
DRIVER_PATHS = ("drivers/", "src/")

COMMENT = re.compile(r"<!--.*?-->", re.S)
SECTION_HEADING = re.compile(r"^## (.*?)[ \t]*$", re.M)
RELEASED = re.compile(r"v([0-9]{10}) - ([0-9]{4}-[0-9]{2}-[0-9]{2})")
ENTRY = re.compile(r"^[ \t]*[-*+][ \t]+\S.*$", re.M)


class ReleaseNotesError(Exception):
    pass


@dataclass
class Section:
    title: str
    start: int  # the heading's first character
    body_start: int  # just after the heading line
    end: int  # the next section's heading, or the end of the text

    def body(self, text: str) -> str:
        return text[self.body_start : self.end]


def sections(text: str) -> list[Section]:
    """Every "## " section, ignoring headings inside HTML comments, such as the
    template's example entry."""
    comments = [m.span() for m in COMMENT.finditer(text)]
    headings = [
        m
        for m in SECTION_HEADING.finditer(text)
        if not any(start <= m.start() < end for start, end in comments)
    ]
    return [
        Section(
            m[1],
            m.start(),
            min(m.end() + 1, len(text)),
            headings[i + 1].start() if i + 1 < len(headings) else len(text),
        )
        for i, m in enumerate(headings)
    ]


def entries(body: str) -> list[str]:
    """The list items of a section's text, outside HTML comments."""
    return [m[0].strip() for m in ENTRY.finditer(COMMENT.sub("", body))]


def find(text: str, title: str) -> Section | None:
    """The section headed by title, or by title and its date for a revision."""
    for section in sections(text):
        if section.title == title or section.title.startswith(title + " "):
            return section
    return None


def unreleased(text: str) -> Section:
    section = find(text, UNRELEASED)
    if section is None:
        raise ReleaseNotesError("CHANGELOG.md has no ## Unreleased heading.")
    return section


def unreleased_entries(text: str) -> list[str]:
    return entries(unreleased(text).body(text))


def released(text: str, revision: str) -> Section:
    """A revision's section. Raises when there is none or it has no entry."""
    section = find(text, "v" + release_version.validate(revision))
    if section is None:
        raise ReleaseNotesError(
            f"CHANGELOG.md has no section for v{revision}. Run make changelog-release"
            " and commit it before tagging."
        )
    if not entries(section.body(text)):
        raise ReleaseNotesError(f"CHANGELOG.md section v{revision} has no entries.")
    return section


def section_text(text: str, revision: str) -> str:
    section = released(text, revision)
    return text[section.start : section.end].strip("\n") + "\n"


def notes(text: str, repository: str, tag: str) -> str:
    section = released(text, release_version.tag_revision(tag))
    content = section.body(text).strip("\n") + "\n"
    return f"{MARKER}\n{content}\n{manuals.release_notes(repository, tag)}"


def release(text: str, revision: str, day: str) -> str:
    """The changelog with the Unreleased entries moved under the revision's heading."""
    release_version.validate(revision)
    try:
        date.fromisoformat(day)
    except ValueError:
        raise ReleaseNotesError(f"{day} is not a YYYY-MM-DD date.") from None
    if find(text, "v" + revision) is not None:
        raise ReleaseNotesError(f"CHANGELOG.md already has a section for v{revision}.")
    if not unreleased_entries(text):
        raise ReleaseNotesError(
            "CHANGELOG.md has no Unreleased entries to release. Add what changed"
            " for installers under ## Unreleased first."
        )
    section = unreleased(text)
    content = section.body(text).strip("\n")
    rest = text[section.end :]
    return (
        text[: section.body_start].rstrip("\n")
        + f"\n\n## v{revision} - {day}\n\n{content}\n"
        + (f"\n{rest}" if rest else "")
    )


def check(text: str) -> list[str]:
    """Problems with the changelog's structure."""
    problems = []
    found = sections(text)
    if found and found[0].title == UNRELEASED:
        found = found[1:]
    else:
        problems.append("The first section must be ## Unreleased.")
    previous = None
    for section in found:
        match = RELEASED.fullmatch(section.title)
        if not match:
            problems.append(
                f'"## {section.title}" must be "## vYYYYMMDDRR - YYYY-MM-DD".'
            )
            continue
        try:
            release_version.validate(match[1])
            date.fromisoformat(match[2])
        except ValueError as exc:
            problems.append(f'"## {section.title}": {exc}.')
            continue
        if previous is not None and int(match[1]) >= int(previous):
            problems.append(f"v{match[1]} must come after v{previous}: newest first.")
        previous = match[1]
    return problems


def git(*args: str, cwd: Path = ROOT) -> str:
    try:
        return subprocess.run(
            ["git", *args], cwd=cwd, check=True, capture_output=True, text=True
        ).stdout
    except (OSError, subprocess.CalledProcessError) as exc:
        detail = getattr(exc, "stderr", "") or str(exc)
        raise ReleaseNotesError(f"git {' '.join(args)} failed: {detail.strip()}")


def check_pr(base: str, skip: bool, cwd: Path = ROOT) -> str:
    """Why the commits since base pass the release notes gate. Raises when they
    change the drivers without an Unreleased entry."""
    if skip:
        return "The skip-release-notes label is set, so no changelog entry is needed."
    merge_base = git("merge-base", base, "HEAD", cwd=cwd).strip()
    changed = git("diff", "--name-only", merge_base, "HEAD", "--", cwd=cwd).split("\n")
    touched = [path for path in changed if path.startswith(DRIVER_PATHS)]
    if not touched:
        return "No change to drivers/ or src/, so no changelog entry is needed."
    before, after = (
        git("show", f"{commit}:CHANGELOG.md", cwd=cwd)
        for commit in (merge_base, "HEAD")
    )
    added = set(unreleased_entries(after)) - set(unreleased_entries(before))
    if not added:
        raise ReleaseNotesError(
            f"This change touches {touched[0]}"
            + (f" and {len(touched) - 1} more" if len(touched) > 1 else "")
            + " but adds no entry under ## Unreleased in CHANGELOG.md. Add one line"
            " an installer would notice, or, if nothing changes for installers,"
            " add the skip-release-notes label and say why in the description."
        )
    return f"Adds {len(added)} Unreleased changelog entries."


def main(argv: list[str]) -> int:
    try:
        if argv[:1] == ["section"] and len(argv) == 2:
            print(section_text(CHANGELOG.read_text(encoding="utf-8"), argv[1]), end="")
        elif argv[:1] == ["notes"] and len(argv) == 3:
            text = CHANGELOG.read_text(encoding="utf-8")
            print(notes(text, argv[1], argv[2]), end="")
        elif argv == ["release"] or (argv[:1] == ["release"] and len(argv) == 3):
            if len(argv) == 3:
                revision, day = argv[1], argv[2]
            else:
                revision, day = release_version.current(), date.today().isoformat()
            text = release(CHANGELOG.read_text(encoding="utf-8"), revision, day)
            CHANGELOG.write_text(text, encoding="utf-8")
            print(f"Moved the Unreleased entries under v{revision} - {day}.")
        elif argv == ["check"]:
            problems = check(CHANGELOG.read_text(encoding="utf-8"))
            for problem in problems:
                print(f"CHANGELOG.md: {problem}", file=sys.stderr)
            return 1 if problems else 0
        elif argv[:1] == ["check-pr"] and len(argv) == 2:
            print(check_pr(argv[1], os.environ.get("SKIP_RELEASE_NOTES") == "true"))
        else:
            print(__doc__, file=sys.stderr)
            return 1
    except (OSError, ValueError, ReleaseNotesError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
