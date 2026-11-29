# Tasks

## 1. Write the manuals

- [ ] 1.1 Write `documentation/manuals/quick-start.md`: requirements, installing the suite, connecting to Home Assistant, adding a first device, and where to read next. Verify: it meets the Quick Start content bar in the spec.
- [ ] 1.2 Write `documentation/manuals/installation-manual.md` with one chapter per driver family, reusing shared and driver text through `#embed`, and adding migration, updates and troubleshooting. Verify: it meets the Installation Manual content bar for every family.

## 2. Build the PDFs

- [ ] 2.1 Add `make manuals` to `Makefile.local`, rendering both sources through `tools/docs.py` into `dist/oss/docs/` and always regenerating. Verify: both PDFs open with a contents page and working internal links, and `python3 tools/check_provenance.py` passes.
- [ ] 2.2 Have the suite build produce both PDFs. Verify: `make suite-build` leaves both in `dist/oss/docs/`.

## 3. Check them

- [ ] 3.1 Add a coverage check that maps every package in the suite inventory to an Installation Manual section, run from `make check`. Verify: a unit test with an unlisted package fails, naming it.
- [ ] 3.2 Add a link and image check for both sources. Verify: a unit test with a broken link and a missing image fails, naming each.
- [ ] 3.3 Have the suite verification require both named, non-empty PDFs. Verify: removing either fails `make suite-verify`, naming it.

## 4. Release them

- [ ] 4.1 Attach both PDFs in `.github/workflows/release.yml`, verified by digest with the other assets, and update its hash in `provenance/sources.json`. Verify: a dry run lists both PDFs among the expected assets.
- [ ] 4.2 Link both manuals from the README's source in `documentation/` and regenerate it with `make docs-readme`, and link the release's PDFs in its notes. Verify: the README links both, and a dry run of the notes prints both links.

## 5. Review them

- [ ] 5.1 Review both manuals against the content bar. Verify: each item in the bar is present.
- [ ] 5.2 Follow the Quick Start on a lab controller from a fresh install to a working device, and add this to the release lab checks. Verify: the run completes without steps missing from the manual.
- [ ] 5.3 Scan both manuals and PDFs for controller names, IPs and lab tooling terms. Verify: none are found.
