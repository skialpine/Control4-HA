# Building the development suite

These commands create development foundations, not qualified feedback packages.
Run Python 3.15, LuaJIT 2.1, Node and StyLua 2.6.0. Python build dependencies
are constrained by `requirements-build.lock`; runtime Lua dependencies come from
the Copier pin in `provenance/template-lock.json`.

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
version. Production promotion needs a higher revision because Composer stores
the numeric version. CI checks the full tag history for reuse and regression. A
release also needs its changelog section; see [Release notes](#release-notes).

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
Development builds still require the release-readiness checks before a qualified
feedback handoff.

## Release notes

`CHANGELOG.md` is the source of every release's notes. Each pull request with a
change an installer would notice adds one line under `## Unreleased`, in an
Added, Fixed, Changed or Removed group (leave out a group with no lines): what
the installer gets, or a fix for something they might have hit, so they can
decide whether to update. Leave out tests, tooling, CI and documentation-only
work unless it changes what installers see; five to ten lines usually cover a
release. CI fails a pull request that changes `drivers/` or `src/` without a new
Unreleased line, unless it has the `skip-release-notes` label and says why in
its description. Adding or removing the label by hand reruns the check; the
label the workflow puts on a template update does not, so remove it and add it
again if that pull request's check failed.

To release, set the new revision in `VERSION` and run `make changelog-release`.
It moves the Unreleased lines under `## v<revision> - <date>`, dated with the
local day it runs. Commit `VERSION` and `CHANGELOG.md` together, then tag the
commit with the matching numeric core, such as `v2026111801-rc1`. The tag build
and the release fail when the changelog has no section for that revision. The
release notes are that section, then links to the manuals, then GitHub's list of
merged pull requests.

## Check for a driver release

Installers update the suite from the Coordinator. See
[Update the drivers](updates.md).
