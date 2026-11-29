# Tasks

## 1. Generate the manuals

- [ ] 1.1 Add a generator that reads each driver's open-source preprocessed `index.md` and writes `manuals/<driver>.md`, copying referenced images and rewriting relative links. Verify: running it produces one manual per source driver and every link target exists.
- [ ] 1.2 Generate `manuals/README.md`, listing each driver by display name with the packages it covers (Fan variants and Media Apps grouped). Verify: every package in the suite inventory appears once.
- [ ] 1.3 Add `make manuals` and `make check-manuals` to `Makefile.local` and run `check-manuals` from `make check`. Verify: `python3 tools/check_provenance.py` passes and `make check` runs the new check.

## 2. Keep them current

- [ ] 2.1 Make `check-manuals` fail when a manual is missing, stale or unlisted. Verify: a unit test edits a driver's source, deletes a manual and adds an unlisted package, and each case fails with the driver named.
- [ ] 2.2 Confirm CI runs the check. Verify: a CI run on the branch shows `check-manuals` passing.

## 3. Point installers to them

- [ ] 3.1 Link the manuals index from the README's source in `documentation/` and regenerate the README with `make docs-readme`. Verify: the README on the branch links to `manuals/README.md`.
- [ ] 3.2 Add a link to `manuals/README.md` at the release's tag in the release workflow's notes. Verify: a dry run of the notes step prints the tag-pinned link.
- [ ] 3.3 Review the generated manuals for lab, controller or private details. Verify: a scan for controller names, IPs and lab tooling terms finds none.
