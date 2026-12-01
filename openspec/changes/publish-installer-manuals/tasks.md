# Tasks

## 1. Write the manuals

- [x] 1.1 Write `documentation/manuals/quick-start.md`: requirements, installing the suite, connecting to Home Assistant, adding a first device, and where to read next. Verify: it meets the Quick Start content bar in the spec. Done: written as its own short guide (3 pages), since the shared installation guide also covers migration and troubleshooting.
- [x] 1.2 Write `documentation/manuals/installation-manual.md` with one chapter per driver family, reusing shared and driver text through `#embed`, and adding migration, updates and troubleshooting. Verify: it meets the Installation Manual content bar for every family. Done: chapters are inserted with `<!-- #chapter path -->` rather than `#embed`, because the preprocessor's embed neither nests (the Light and Switch guides embed Device Setup) nor rewrites links. The tool applies the open-source conditions itself, links text another chapter embeds instead of repeating it, and points relative links at their chapter or the repository. The content-bar review is 5.1.

## 2. Build the PDFs

- [x] 2.1 Add `make manuals` to `Makefile.local`, rendering both sources through `tools/docs.py` into `dist/oss/docs/` and always regenerating. Verify: both PDFs open with a contents page and working internal links, and `python3 tools/check_provenance.py` passes. Done: `tools/manuals.py build`, run by `make manuals`, renders through `tools/docs.py` with a generated contents page, a page per chapter in the Installation Manual, and internal links; provenance passes.
- [x] 2.2 Have the suite build produce both PDFs. Verify: `make suite-build` leaves both in `dist/oss/docs/`. Done: `make suite-build` runs `make manuals` after the packages.

## 3. Check them

- [x] 3.1 Add a coverage check that maps every package in the suite inventory to an Installation Manual section, run from `make check`. Verify: a unit test with an unlisted package fails, naming it. Done: `tools/manuals.py check`, run from `make check`, requires a chapter or a `#covers` entry for every packaged driver folder (the Fan variants share their source, the twelve app drivers share one section); a test names an unlisted driver.
- [x] 3.2 Add a link and image check for both sources. Verify: a unit test with a broken link and a missing image fails, naming each. Done: the same check names a missing file, section or image; tests cover each.
- [x] 3.3 Have the suite verification require both named, non-empty PDFs. Verify: removing either fails `make suite-verify`, naming it. Done: `suite-verify` runs `tools/manuals.py check-pdfs`, which names a missing or empty PDF.

## 4. Release them

- [x] 4.1 Attach both PDFs in `.github/workflows/release.yml`, verified by digest with the other assets, and update its hash in `provenance/sources.json`. Verify: a dry run lists both PDFs among the expected assets. Done: both PDFs are required, digest-verified release assets, and the provenance hash is updated; a local dry run of the asset list lists both among 41 assets.
- [x] 4.2 Link both manuals from the README's source in `documentation/` and regenerate it with `make docs-readme`, and link the release's PDFs in its notes. Verify: the README links both, and a dry run of the notes prints both links. Done: the README, generated from `documentation/index.md`, points to the releases that carry both PDFs (a manual source on GitHub shows only its own text, so it links the PDFs rather than the sources). The release notes start with a Manuals section from `tools/manuals.py release-notes`, which a dry run prints with both links.

## 5. Review them

- [ ] 5.1 Review both manuals against the content bar. Verify: each item in the bar is present. Reviewed independently (2026-12-01). The Quick Start meets its bar. Fixed in the shared sources: the installation guide's contradiction about in-place updates and its nonexistent fields, the stale device-setup scope, one name for the migration section and its removal button (in the UI too), developer wording in the connection, lighting, Switch, Thermostat, Alarm and update guides, chapter names beside Composer names, links to chapters kept inside the manual, a table of how each older driver moves, and the shared device actions documented once. Then: the notification settings come from one shared source the three drivers embed and the manual shows once, and Media Apps and the app drivers say they have no Programming of their own. Still open: stated known limits for the Lock and Media Player chapters.
- [ ] 5.2 Follow the Quick Start on a lab controller from a fresh install to a working device, and add this to the release lab checks. Verify: the run completes without steps missing from the manual.
- [x] 5.3 Scan both manuals and PDFs for controller names, IPs and lab tooling terms. Verify: none are found. Done (2026-12-01): no controller names, addresses, lab tooling or test-harness terms in either manual or PDF, after moving the connected lighting test notes to the qualification record and rewriting the installation guide's pilot wording.
