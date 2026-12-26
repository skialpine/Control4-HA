# Building the suite

The suite builds with the Finite Labs template's own pipeline. Run Python 3.15,
LuaJIT 2.1, Node, StyLua 2.6.0 and luacheck. Initialize with `make init`, then:

```sh
make check
make test
make build
make verify
```

`make check` also runs luacheck on the suite's own Lua with the globals in
`.luacheckrc`, and the provenance check. Python build dependencies are
constrained by `requirements-build.lock`; runtime Lua dependencies come from the
Copier pin in `provenance/template-lock.json`. The suite is OSS-only. A build
requires no Home Assistant credentials, lab configuration, commercial licensing
keys or support secrets.

`Makefile.local` adds the suite's steps to the template's targets:

- `EXTRA_DOCS` names the Quick Start, `documentation/quick-start.md`, which the
  template's `docs` target builds beside each driver's PDF.
- `package` first copies `NOTICE` and the xml2lua license into every package.
- `verify` also boots every package (`tools/check_packages.py`), checks the
  identities, notices and the copies the Coordinator carries.

The build writes `HA.Coordinator.c4z` to `dist/oss/c4z`, the PDFs to
`dist/oss/docs`, and `dist/oss/Control4-Extend-HA.zip` with both. The
Coordinator package carries the other packages under `c4z/`, and
`dist/oss/carried` keeps a copy of them for the checks.

## Versions and releases

Releases are numbered `vYYYYMMDDRR`, the date and a two-digit revision (Copier's
`numbered_releases`). A plain `make build` stamps today's date followed by `99`,
after every release on that date. A tag build in CI stamps the tag's number. The
updater offers a release only when its number is higher than the installed
driver's version.

For a release, open a pull request titled `release: v<revision>` that moves the
`## Unreleased` entries in `CHANGELOG.md` under `## v<revision> - <date>`, then
runs `make docs-readme` so the README's embedded changelog matches.
`make next-tag` prints the next release tag, past every tag on GitHub;
`make next-tag PRE=1` prints the next pre-release. Once the pull request merges,
tag that commit, such as `v2026120801-rc1`. The template's release workflow
publishes `HA.Coordinator.c4z`, the PDFs and the ZIP, with GitHub's list of the
pull requests merged since the previous tag, which leaves out the release pull
request and template updates (`skip-release-notes`).

`provenance/sources.json` records each copied template file by hash. A file the
template seeds once for the project to own, such as `CHANGELOG.md`, stays
recorded while its content is the template's; drop its record in the commit that
rewrites it with the project's own content.

## Check for a driver release

Installers update the suite from the Coordinator. See
[Updating the Drivers](../drivers/coordinator/www/documentation/index.md).
