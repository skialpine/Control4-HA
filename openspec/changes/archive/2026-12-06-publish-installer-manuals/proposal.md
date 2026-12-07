# Proposal

## Why

Installers can read a driver's manual only in Composer's Documentation tab,
which is hard to read and only available after the driver is in a project.
The suite has 26 drivers, so one manual per driver is too many for an
installer to find and read. Installers need a small set of good manuals that
cover the whole suite and come with every release.

## What Changes

- Attach two PDF manuals, covering the whole suite, to every release:
  - **Quick Start**: from a fresh install to the first working device.
  - **Installation Manual**: every driver family, setup, migration from BP
    and Chowmain drivers, updates and troubleshooting.
- Write both in Markdown in the repository, so GitHub also renders them.
  Reuse the text the drivers already ship, rather than copying it.
- Link both from the README and from each release's notes.
- Give every release notes an installer can use to decide whether to update,
  following the template's pattern: installer-facing pull request titles, a
  dated changelog section, and the manual links first.
- Set a content bar for each manual, and review both against it before a
  release.
- Add checks, run by `make check`, the suite build and the release workflow,
  that fail when either PDF is missing or stale, or when the Installation
  Manual has no section for a packaged driver.

## Capabilities

### New Capabilities

- `installer-manuals`: the two suite-level manuals installers read outside
  Composer, what each must cover, how they stay in step with the drivers, and
  how every release carries them.

### Modified Capabilities

None.

## Impact

- New manual sources in `documentation/manuals/`, a PDF build step invoked
  from `Makefile.local` (the template `Makefile` is hash-pinned in
  `provenance/sources.json`), and checks in `tools/`.
- `tools/build_suite.py` and the suite verification, which must produce and
  check both PDFs.
- `.github/workflows/release.yml`, which must attach and verify both PDFs. It
  is a modified template file with a recorded hash, so `provenance/sources.json`
  changes with it.
- `README.md` (via its source in `documentation/`) and the release notes.
- No change to the drivers or their in-Composer documentation.
