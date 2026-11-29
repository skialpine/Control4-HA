# Proposal

## Why

Installers can read a driver's manual only in Composer's Documentation tab,
which is hard to read and only available after the driver is in a project.
Installers need every driver's manual on GitHub so they can read it before
and during an installation.

## What Changes

- Publish a readable installer manual for every driver in the suite on
  GitHub, generated from the same `drivers/*/www/documentation/index.md`
  sources each driver ships.
- Add a manuals index linked from the README, and link each release's notes
  to the manuals at that release's tag.
- Add a check, run by `make check` and CI, that fails when a packaged driver
  has no published manual or a published manual differs from its driver's
  source.
- Leave PDF manuals out of releases. The suite build does not make PDFs;
  `dist/oss/docs` holds only three stale PDFs (Connection, Light, Switch)
  from an earlier template build, and releases stopped carrying PDFs on
  2026-11-21.

## Capabilities

### New Capabilities

- `installer-manuals`: where installers read each driver's manual outside
  Composer, how the published copies stay identical to the shipped ones, and
  how releases point to them.

### Modified Capabilities

None.

## Impact

- New generated `manuals/` folder and a generator in `tools/` (a new
  `tools/manuals.py` or a `tools/docs.py` subcommand), invoked from
  `Makefile.local`, because the template `Makefile` is hash-pinned in
  `provenance/sources.json`.
- `README.md` (via its source in `documentation/`), the release workflow's
  release notes, and CI.
- No change to driver packages or their in-Composer documentation.
