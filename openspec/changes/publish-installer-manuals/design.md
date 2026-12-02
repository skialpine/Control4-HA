# Design

## Context

Each driver's Composer documentation is `drivers/<driver>/www/documentation/index.md`.
Most are short (13 to 73 lines); the Connection driver's is the longest.
Shared text lives in `documentation/` (for example `device-setup.md`) and is
pulled into driver docs with `<!-- #embed <path> -->`, which
`tools/preprocess.py` resolves per distribution.

`tools/docs.py` already renders Markdown to HTML (`md2html`) and HTML to PDF
with WeasyPrint (`html2pdf`). The template's `docs-pdf` target makes one PDF
per driver and skips any PDF that already exists, so it would ship stale
files. The suite build (`tools/build_suite.py`) does not run it, and releases
have carried no PDFs since 2026-11-21. `package.py check-pdfs` only requires
at least one PDF of any name.

The template `Makefile` is hash-pinned in `provenance/sources.json`, so
project targets belong in `Makefile.local`. `.github/workflows/release.yml` is
a modified template file whose hash is recorded there too. It verifies every
asset by digest before publishing.

See proposal.md for motivation.

## Goals / Non-Goals

**Goals:**

- Two suite-level manuals, a Quick Start and an Installation Manual, attached
  as PDFs to every release.
- A content bar each manual must meet, and checks that catch a missing,
  stale or incomplete manual.
- One source for each piece of text shared with the drivers' Composer docs.

**Non-Goals:**

- A manual per driver.
- Changing the drivers or their in-Composer documentation.
- A hosted documentation site.

## Decisions

- **Two documents for the whole suite.** With 26 drivers, per-driver manuals
  are too many to find and read. The Quick Start gets an installer to a first
  working device; the Installation Manual is the reference, with one chapter
  per driver family.
- **Sources in `documentation/manuals/`** (`quick-start.md` and
  `installation-manual.md`). On GitHub a source shows only the manual's own
  text, so the README points to the PDFs each release carries.
- **Reuse, don't copy.** A manual inserts a whole shared guide or driver guide
  as a chapter with `<!-- #chapter path -->`, resolved by `tools/manuals.py`
  rather than the preprocessor's `#embed`, which neither nests nor rewrites
  links. The tool applies the open-source build's conditions, links text that
  another chapter of the same manual embeds instead of repeating it, and points
  relative links at their chapter or at the repository. A section of a larger
  document that a manual needs moves into its own shared file, as the update
  guide did. The manual adds what the Composer docs lack, such as migration and
  troubleshooting.
- **PDF is the release format.** Installers print and pass them around. Build
  with the existing `md2html` and `html2pdf` path, from a `make manuals`
  target in `Makefile.local`, always regenerating. Don't use the template's
  `docs-pdf` loop, which makes one PDF per driver and keeps stale files.
- **The suite build makes both PDFs**, into `dist/oss/docs/`, so every build
  and release has them.
- **The release attaches both PDFs** as assets checked by digest, like the
  other assets. Update the recorded hash in `provenance/sources.json` with the
  workflow edit.
- **Checks:**
  - A coverage check maps every package in the suite inventory to a heading
    in the Installation Manual, so a new driver without a section fails.
  - A replacement for `check-pdfs` that requires both named PDFs, non-empty.
  - A link and image check for both sources.
- **Review is part of the release.** The content bar is in the spec, and the
  lab checks include following the Quick Start on a lab controller.
- **Release notes come from the changelog.** `CHANGELOG.md` is the one source
  for what changed. Each pull request with an installer-visible change adds an
  entry under `## Unreleased`, and a pull request that changes the drivers
  without one fails unless labelled `skip-release-notes`.
  `make changelog-release` moves the entries under the new revision's heading,
  and `tools/release_notes.py` builds the release body from that section and the
  Manuals section. The tag build and the release fail without a section, so no
  release ships with empty notes. GitHub's generated list of pull requests
  still follows the body.

## Risks / Trade-offs

- [Embedded driver text may read badly out of its Composer context] → write
  chapter introductions around it, and fix the shared source when it reads
  badly in both places.
- [WeasyPrint needs native libraries in CI] → the template `Makefile` already
  sets them up for `docs-pdf`; reuse that environment.
- [A long manual is hard to keep current] → the coverage and link checks
  catch structure; the release review catches content.
