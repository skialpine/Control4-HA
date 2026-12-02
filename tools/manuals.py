#!/usr/bin/env python3
"""Build and check the suite's two installer manuals.

  manuals.py build-all <docs-dir> [REVISION]
      Assemble each manual from its source, render it to HTML beside its PDF in
      <docs-dir> and write the PDF. Always regenerates.

  manuals.py pdf-names
      Print each manual's PDF file name, one per line.

  manuals.py check
      Exit 1 when the Installation Manual has no section for a packaged driver,
      or either manual links to a missing file, section or image.

  manuals.py check-pdfs <docs-dir>
      Exit 1 unless both manual PDFs are in <docs-dir> and not empty.

  manuals.py release-notes <owner/repository> <tag>
      Print the manuals section that starts the release's notes.

A manual source is Markdown with these directives, each on its own line:

  <!-- #chapter <path> -->   Insert a document, by its path from the repository
                             root, as a chapter. A document another chapter of
                             the same manual embeds is linked instead of repeated.
  <!-- #covers <driver>... --> Driver folders this manual covers in a shared
                             section rather than a chapter of their own.
  <!-- #contents -->         The contents page, made from the chapter headings.
  <!-- #version -->          The release revision the manual was built for.

Chapters are read from their sources with the open-source build's conditions
applied, so a manual always says what the drivers' own documentation says.
"""

from __future__ import annotations

import html
import re
import sys
import tempfile
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))

MANUALS = {
    "quick-start.md": "Control4-HA-Quick-Start.pdf",
    "installation-manual.md": "Control4-HA-Installation-Manual.pdf",
}
SOURCE_DIR = ROOT / "documentation" / "manuals"
INSTALLATION_MANUAL = SOURCE_DIR / "installation-manual.md"
REPOSITORY = "https://github.com/skialpine/Control4-HA"

CHAPTER = re.compile(r"^\s*<!--\s*#chapter\s+(\S+)\s*-->\s*$")
COVERS = re.compile(r"^\s*<!--\s*#covers\s+(.+?)\s*-->\s*$")
CONTENTS = re.compile(r"^\s*<!--\s*#contents\s*-->\s*$")
VERSION = re.compile(r"^\s*<!--\s*#version\s*-->\s*$")
EMBED = re.compile(r"^\s*<!--\s*#embed\s+(\S+)\s*-->\s*$", re.M)
HEADING = re.compile(r"^(#{1,6})(\s.*)$")
FENCE = re.compile(r"^\s*(```|~~~)")
# A Markdown link or image target, without a title.
LINK = re.compile(r"(!?)\[((?:[^\[\]]|\[[^\]]*\])*)\]\(([^)\s]+)\)")
SCHEME = re.compile(r"^[a-z][a-z0-9+.-]*:", re.I)


def chapter_anchor(path: str) -> str:
    return "chapter-" + re.sub(r"[^a-z0-9]+", "-", path.lower()).strip("-")


def chapter_link(path: str, fragment: str) -> str:
    """The link to a chapter, or to a section in it. A section is first written
    as #<chapter>#<section>, which link_sections resolves once the whole manual
    is assembled."""
    return f"#{chapter_anchor(path)}" + (f"#{fragment}" if fragment else "")


# A link to a section in another chapter, as chapter_link writes it.
SECTION_LINK = re.compile(r"\]\(#(chapter-[a-z0-9-]+)#([^)\s]+)\)")


def read_source(path: Path) -> str:
    """The file's text with the open-source build's conditions applied."""
    from preprocess import process_file

    # The preprocessor would expand an embed from its temporary copy, where the
    # path no longer resolves, so embeds are held back and expanded here.
    text = EMBED.sub(
        lambda m: m.group(0).replace("#embed", "#manual-embed"),
        path.read_text(encoding="utf-8"),
    )
    with tempfile.TemporaryDirectory() as tmp:
        copy = Path(tmp) / path.name
        copy.write_text(text, encoding="utf-8")
        process_file(copy, {"OSS"})
        return copy.read_text(encoding="utf-8").replace("#manual-embed", "#embed")


def chapters(source: Path) -> list[str]:
    return [
        m.group(1)
        for line in source.read_text(encoding="utf-8").splitlines()
        if (m := CHAPTER.match(line))
    ]


def covered(source: Path) -> set[str]:
    names: set[str] = set()
    for line in source.read_text(encoding="utf-8").splitlines():
        if m := COVERS.match(line):
            names.update(m.group(1).split())
    return names


def shift_headings(text: str, top: int) -> str:
    """Moves the document's headings so its highest one is at level `top`."""
    lines = text.splitlines()
    levels, fenced = [], False
    for line in lines:
        if FENCE.match(line):
            fenced = not fenced
        elif not fenced and (m := HEADING.match(line)):
            levels.append(len(m.group(1)))
    if not levels:
        return text
    shift = top - min(levels)
    out, fenced = [], False
    for line in lines:
        if FENCE.match(line):
            fenced = not fenced
        elif not fenced and (m := HEADING.match(line)):
            line = "#" * min(6, max(1, len(m.group(1)) + shift)) + m.group(2)
        out.append(line)
    return "\n".join(out) + "\n"


def rewrite_links(text: str, origin: str, inside: set[str]) -> str:
    """Points a relative link at its chapter in this manual, or at the repository."""
    base = Path(origin).parent

    def target(match: re.Match[str]) -> str:
        image, label, href = match.groups()
        own = f"{REPOSITORY}/blob/main/"
        if href.startswith(own):
            # A link to the repository copy of a chapter goes to the chapter.
            path, _, fragment = href[len(own) :].partition("#")
            if path in inside:
                return f"[{label}]({chapter_link(path, fragment)})"
        if SCHEME.match(href) or href.startswith("#"):
            return match.group(0)
        path, _, fragment = href.partition("#")
        resolved = (ROOT / base / path).resolve()
        try:
            relative = resolved.relative_to(ROOT).as_posix()
        except ValueError:
            relative = path
        if image:
            return f"{image}[{label}]({resolved.as_uri()})"
        if relative in inside:
            return f"[{label}]({chapter_link(relative, fragment)})"
        kind = "tree" if resolved.is_dir() else "blob"
        return f"[{label}]({REPOSITORY}/{kind}/main/{relative}{'#' + fragment if fragment else ''})"

    out, fenced = [], False
    for line in text.splitlines():
        if FENCE.match(line):
            fenced = not fenced
        out.append(line if fenced else LINK.sub(target, line))
    return "\n".join(out) + "\n"


def expand(path: str, inside: set[str], depth: int = 0) -> str:
    """A chapter's text, with its own embeds inlined or linked."""
    if depth > 3:
        raise ValueError(f"{path}: embeds nest too deeply")
    source = ROOT / path
    if not source.is_file():
        raise FileNotFoundError(f"{path}: chapter not found")
    out = []
    for line in read_source(source).splitlines():
        m = EMBED.match(line)
        if not m:
            out.append(line)
            continue
        embedded = (source.parent / m.group(1)).resolve().relative_to(ROOT).as_posix()
        if embedded in inside:
            out.append(f"See [{title_of(embedded)}](#{chapter_anchor(embedded)}).")
        else:
            text = rewrite_links(expand(embedded, inside, depth + 1), embedded, inside)
            out.append(text.rstrip("\n"))
    return "\n".join(out) + "\n"


def title_of(path: str) -> str:
    for line in read_source(ROOT / path).splitlines():
        if m := HEADING.match(line):
            return m.group(2).strip()
    return Path(path).stem


def heading_slugs(text: str) -> list[str]:
    """The anchor name of each heading in the Markdown, in order."""
    import docs
    from mdit_py_plugins.anchors.index import slugify

    tokens = docs._make_md().parse(text)
    return [
        slugify(
            "".join(
                child.content
                for child in tokens[at + 1].children or []
                if child.type in ("text", "code_inline")
            )
        )
        for at, token in enumerate(tokens)
        if token.type == "heading_open"
    ]


def link_sections(text: str, sections: dict[str, set[str]]) -> tuple[str, list[str]]:
    """Points each link to a section in another chapter at that section when the
    chapter has that heading and it is the only one with that name in the
    manual, and otherwise at the chapter. sections holds each chapter anchor's
    heading names. Returns the text and each section that could not be linked."""
    headings = Counter(heading_slugs(text))
    problems = []

    def target(match: re.Match[str]) -> str:
        chapter, fragment = match.groups()
        if fragment not in sections.get(chapter, set()):
            problems.append(f"section #{fragment} linked in #{chapter} is missing")
        elif headings[fragment] == 1:
            return f"](#{fragment})"
        else:
            problems.append(
                f"section #{fragment} linked in #{chapter} is not the only one by that name"
            )
        return f"](#{chapter})"

    return SECTION_LINK.sub(target, text), problems


def assemble(source: Path, version: str | None = None) -> str:
    """The manual's Markdown, with every chapter inserted and every link resolved."""
    return assemble_checked(source, version)[0]


def assemble_checked(source: Path, version: str | None = None) -> tuple[str, list[str]]:
    """The manual's Markdown, and each linked section it could not link to."""
    inside = set(chapters(source))
    out, sections = [], {}
    for line in source.read_text(encoding="utf-8").splitlines():
        if m := CHAPTER.match(line):
            path = m.group(1)
            text = shift_headings(rewrite_links(expand(path, inside), path, inside), 2)
            sections[chapter_anchor(path)] = set(heading_slugs(text))
            out.append(f'<a id="{chapter_anchor(path)}"></a>\n')
            out.append(text)
        elif COVERS.match(line):
            continue
        elif VERSION.match(line):
            out.append(f"Release {version}" if version else "")
        else:
            out.append(line)
    return link_sections(
        rewrite_links(
            "\n".join(out) + "\n", source.relative_to(ROOT).as_posix(), inside
        ),
        sections,
    )


H2 = re.compile(r'<h([23]) id="([^"]+)">(.*?)</h\1>', re.S)


def add_contents(page: str) -> str:
    """Replaces the contents marker with links to every chapter and section."""
    items = []
    for level, anchor, label in H2.findall(page):
        text = html.escape(html.unescape(re.sub(r"<[^>]+>", "", label)).strip())
        items.append(f'<li class="toc-{level}"><a href="#{anchor}">{text}</a></li>')
    # A long contents list gets its own pages, and each chapter starts a page;
    # a short guide flows on.
    long = len(items) > 12
    contents = (
        '<nav class="manual-contents"><h2>Contents</h2><ul>'
        + "".join(items)
        + "</ul></nav>"
        "<style>.manual-contents ul{list-style:none;padding-left:0}"
        ".manual-contents .toc-3{padding-left:1.5em}"
        + (
            '@media print{.manual-contents{break-after:page}a[id^="chapter-"]{display:block;break-before:page}}'
            if long
            else ""
        )
        + "</style>"
    )
    return re.sub(r"<!--\s*#contents\s*-->", contents, page, count=1)


def build(source: Path, output: Path, version: str | None) -> None:
    import docs

    output.parent.mkdir(parents=True, exist_ok=True)
    work = output.parent / output.stem
    work.mkdir(parents=True, exist_ok=True)
    assembled = work / f"{output.stem}.md"
    assembled.write_text(assemble(source, version), encoding="utf-8")
    docs.md2html(assembled, work)
    page = work / "index.html"
    page.write_text(add_contents(page.read_text(encoding="utf-8")), encoding="utf-8")
    output.unlink(missing_ok=True)
    docs.html2pdf(page, output)


def packaged_drivers() -> list[str]:
    return sorted(p.parent.name for p in (ROOT / "drivers").glob("*/driver.c4zproj"))


def check_coverage(manual: Path = INSTALLATION_MANUAL) -> list[str]:
    inside = {Path(p).parts[1] for p in chapters(manual) if p.startswith("drivers/")}
    listed = covered(manual)
    return [
        f"{manual.relative_to(ROOT)}: no section for the {name} driver"
        for name in packaged_drivers()
        if name not in inside and name not in listed
    ]


def check_links(manual: Path) -> list[str]:
    """Missing files, sections and images a manual links to."""
    name = manual.relative_to(ROOT)
    try:
        text, sections = assemble_checked(manual)
    except (FileNotFoundError, ValueError) as error:
        return [f"{name}: {error}"]
    import docs

    problems = [f"{name}: {section}" for section in sections]
    anchors = set(re.findall(r'\bid="([^"]+)"', docs._make_md().render(text)))
    for image, _, href in LINK.findall(text):
        if href.startswith("file:"):
            path = Path(href[len("file://") :])
            if not path.exists():
                kind = "image" if image else "file"
                problems.append(
                    f"{name}: missing {kind} {path.relative_to(ROOT) if ROOT in path.parents else path}"
                )
        elif href.startswith("#") and href[1:] not in anchors:
            problems.append(f"{name}: missing section {href}")
        elif href.startswith(f"{REPOSITORY}/") and "/main/" in href:
            relative = href.split("/main/", 1)[1].split("#", 1)[0]
            if not (ROOT / relative).exists():
                problems.append(f"{name}: missing file {relative}")
    return problems


def check() -> int:
    problems = check_coverage()
    for source in MANUALS:
        problems += check_links(SOURCE_DIR / source)
    for problem in problems:
        print(f"Error: {problem}", file=sys.stderr)
    return 1 if problems else 0


def check_pdfs(directory: Path) -> int:
    problems = []
    for pdf in MANUALS.values():
        path = directory / pdf
        if not path.is_file() or path.stat().st_size == 0:
            problems.append(f"{path} is missing or empty")
    for problem in problems:
        print(f"Error: {problem}", file=sys.stderr)
    return 1 if problems else 0


def release_notes(repository: str, tag: str) -> str:
    """The manuals section a release's notes start with, linking that release's PDFs."""
    base = f"https://github.com/{repository}/releases/download/{tag}"
    quick, manual = MANUALS["quick-start.md"], MANUALS["installation-manual.md"]
    return (
        "## Manuals\n\n"
        f"- [Quick Start]({base}/{quick}): from a fresh install to a first working device.\n"
        f"- [Installation Manual]({base}/{manual}): every driver, moving from older drivers, updates and"
        " troubleshooting.\n"
    )


def main(argv: list[str]) -> int:
    if argv[:1] == ["build-all"] and len(argv) in (2, 3):
        docs_dir = Path(argv[1]).resolve()
        for source, pdf in MANUALS.items():
            build(
                SOURCE_DIR / source, docs_dir / pdf, argv[2] if len(argv) == 3 else None
            )
        return 0
    if argv == ["pdf-names"]:
        print("\n".join(MANUALS.values()))
        return 0
    if argv[:1] == ["release-notes"] and len(argv) == 3:
        print(release_notes(argv[1], argv[2]), end="")
        return 0
    if argv == ["check"]:
        return check()
    if argv[:1] == ["check-pdfs"] and len(argv) == 2:
        return check_pdfs(Path(argv[1]))
    print(__doc__, file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
