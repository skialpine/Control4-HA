# Building the development suite

These commands create development foundations, not qualified feedback packages.
Run Python 3.15, LuaJIT 2.1, Node, StyLua 2.6.0 and luacheck. `make check` runs
luacheck on the suite's own Lua with the globals in `.luacheckrc`; the files
copied from the template are left to the template. Python build dependencies are
constrained by `requirements-build.lock`; runtime Lua dependencies come from the
Copier pin in `provenance/template-lock.json`.

Initialize with the template's `make init`. Pin its driverpackager checkout:

```sh
git -C dist/driverpackager checkout 465ecc1cf73a85a4fdaf62fb688e9aed83e6d530
```

The suite is OSS-only through `Makefile.local`. A build requires no HA
credentials, lab configuration, commercial licensing keys or support secrets.
The root `VERSION` file sets the suite revision. Use the source commit's
timestamp for reproducible builds.

```sh
SOURCE_DATE_EPOCH=1794972898 make suite-build
make suite-verify
```

For a first-demo candidate, run the additional archive comparison against the
six pinned predecessors. [First-demo package comparison](first-demo-packages.md)

`suite-build` invokes the template's dependency check, preprocessor, actual-use
module discovery, version stamping, HTML documentation and driverpackager. The
suite wrapper supplies a deterministic modified timestamp, canonical ZIP
metadata and `dist/oss/inventory.json` with package/member SHA-256 hashes. The
release manifest `dist/oss/ha-suite-release.json` records exact package
filenames, hashes, sizes, driver models, minimum OS and proxy bindings. Archives
start with an uncompressed `driver.xml` so the Coordinator can verify that the
declared identity matches the downloaded package. `inventory.sha256` covers the
inventory itself. The Coordinator package carries exact copies of the other
suite archives under `c4z/`. The build canonicalizes both copies and checks
their byte equality. It rejects a changed packager revision, unexpected secret
substitution, extra families and forbidden modules. Versions use the Group
Lighting convention `YYYYMMDDRR`. Increment the last two digits for each
same-day release. For example, `2026111801` upgrades a driver at `20261118`, and
`2026111802` upgrades `2026111801`. Builds from unchanged inputs keep the same
version. For a release, open a pull request titled `release: v<revision>` that
sets `VERSION` and moves the `## Unreleased` entries in `CHANGELOG.md` under
`## v<revision> - <date>`, then runs `make docs-readme` so the README's embedded
changelog matches. Once it merges, tag that commit with the matching numeric
core, such as `v2026111801-rc1`. The release notes start with links to the
manuals, followed by GitHub's list of the pull requests merged since the
previous tag, which leaves out the release pull request and template updates
(`skip-release-notes`). Production promotion needs a higher revision because
Composer stores the numeric version. CI checks the full tag history for reuse
and regression.

For reproducibility, repeat the exact command and compare every `.c4z` and both
inventory files. These files must be byte-identical. Reuse the same pinned
sources, dependency lock, version and timestamp; an unrecorded source edit is a
new input. Runtime packages contain their script, XML and explicit web assets.
Only the Coordinator carries other driver archives. No lab or test tree is a
packaging input.

Run focused project tests with `make test-project`, the template suites with
`make test`, and formatting checks with `make check`. The Light packaged-driver
conformance rig is added with its actual HA adapter; foundation packages alone
cannot pass device-control conformance. See the Light qualification report for
the library-level results already exercised.

CI uses the same suite build and inspection commands and the commit timestamp.
`suite-verify` runs the Coordinator's release qualification against the built
archives and verifies the manifest against the exact version and file digests.
The installed-subset rehearsal uses the built Fan and Coordinator archives. An
interrupted update resumes after checking the Fan's live version, then reloads
the Coordinator and verifies completion after startup. It preserves the Light
archive for a project with no Light instance. It verifies that
`control4-ha-drivers.zip` contains the same C4Z packages GitHub publishes
individually and that `control4-ha-setup.zip` contains the skill, version and
canonical manuals from the same build. CI checks provenance before uploading
artifacts. The source inventory records the applicable notices and permissions.
`provenance/sources.json` records each copied template file by hash. A file the
template seeds once for the project to own, such as `CHANGELOG.md` or a file in
`resources/drivercentral/`, stays recorded while its content is the template's;
drop its record in the commit that rewrites it with the project's own content.
Development builds still require the release-readiness checks before a qualified
feedback handoff.

## Check for a driver release

Installers update the suite from the Coordinator. See
[Update the drivers](updates.md).
