# Design

## Context

Each driver's manual source is `drivers/<driver>/www/documentation/index.md`.
The template build preprocesses it per distribution into
`build/<build>/drivers/<driver>/www/documentation/index.md`, then
`make docs-html` renders `index.html` beside it for Composer. The committed
`README.md` is already generated from the open-source build's documentation
by `make docs-readme`, which is a precedent for committing generated docs.

The template `Makefile` and the `tools/` files it owns are hash-pinned in
`provenance/sources.json`, so project targets belong in `Makefile.local`.
See proposal.md for motivation.

## Goals / Non-Goals

**Goals:**

- One generated, committed Markdown manual per driver that GitHub renders.
- A check that fails when a manual is missing or stale.

**Non-Goals:**

- Changing what drivers ship or how Composer shows it.
- PDF manuals.
- A hosted documentation site.

## Decisions

- **Committed Markdown in `manuals/`, not GitHub Pages or release assets.**
  GitHub renders Markdown in the repository, every tag keeps its own copy, and
  there is nothing to host or deploy. Pages adds a deploy workflow and a site
  to maintain. Release assets would add a file per driver to every release
  and can't be read in the browser.
- **Generate from the open-source build's preprocessed documentation.** That
  is exactly what the driver packages carry, with build-specific sections
  already resolved, and it never includes DriverCentral support contacts.
  Images the manuals reference are copied beside them.
- **One file per source driver, named for the driver** (for example
  `manuals/fan.md`), plus `manuals/README.md` as the index listing each
  driver by its display name and the packages it covers. The Media Apps
  share one generated manual pattern, so they get one entry for all apps
  unless their sources differ.
- **The check compares regenerated output with the committed files**, the
  same approach `tools/media_apps.py --check` uses, and also checks that
  every package in the suite inventory maps to a manual.
- **No PDFs.** Releases stopped carrying PDFs on 2026-11-21, and the suite
  build never made them. The stale PDFs in `dist/oss/docs` are a local
  leftover; the template's `docs-pdf` target stays, unused, because removing
  it means changing template-owned files.

## Risks / Trade-offs

- [Committed generated files can drift] → the check fails CI when they do.
- [Relative links and images in driver docs may not resolve from
  `manuals/`] → the generator rewrites them and the check confirms every
  link target exists.
- [The README is generated] → add the manuals link to its source in
  `documentation/` so `make docs-readme` keeps it.
