# Source provenance

This project builds on the Home Assistant drivers by BP / bphillips09 and uses
the Finite Labs Control4 Driver Template under AGPL-3.0. The
[Finite Labs v0.10.25 release](https://github.com/finitelabs/control4-driver-template/tree/v0.10.25)
supplies the embedded driver API and startup checks.

The vendored libraries retain their original notices. Control4's
`drivers-common-public` supplies shared DriverWorks helpers. The source and
packages include the xml2lua MIT license. JSON.lua retains Jeffrey Friedl's
attribution. See the [source inventory](../provenance/sources.json) for the
pinned sources and [NOTICE](../NOTICE) for credits.

## Extend template

The extension answers select the
[Control4-Extend-Template v0.0.4](https://github.com/skialpine/Control4-Extend-Template/tree/v0.0.4).
Its SHA-256 is
`79347ea2cc981849f4d928dbe19be119e339973056cbfe6cd0f88db0cff09950`.

To reproduce the hash, sort the relative paths of `copier.yml` and every file
under `template/` by path component, as Python sorts `PurePosixPath` objects.
For each file, feed its UTF-8 path, a zero byte and its binary SHA-256 digest
into the outer SHA-256 hash.

The base and extension own separate outputs.
