# Spec Delta

## Purpose

Every release gives installers two good manuals, a Quick Start and an
Installation Manual, that cover the whole suite outside Composer and stay in
step with the drivers they describe.

## ADDED Requirements

### Requirement: Every release carries both manuals as PDFs

Each release SHALL attach a Quick Start PDF and an Installation Manual PDF,
built from that release's tagged sources, beside the driver packages.

#### Scenario: Publishing a release

- **WHEN** the release workflow publishes a release
- **THEN** the release has both PDFs as assets, verified by digest like the
  other assets

#### Scenario: A manual is missing from the build

- **WHEN** the suite build does not produce either PDF
- **THEN** the suite verification and the release workflow fail, naming the
  missing manual

### Requirement: The Installation Manual covers every packaged driver

The Installation Manual SHALL have a section for every driver package the
suite builds. Packages that share one source, such as the Fan variants and
the Media Apps, MAY share one section.

#### Scenario: A new driver is added

- **WHEN** a driver package is added to the suite and the Installation Manual
  has no section for it
- **THEN** `make check` and CI fail, naming the driver

### Requirement: The manuals meet a content bar

The Quick Start SHALL cover requirements, installing the suite, connecting it
to Home Assistant, adding a first device, and where to read next. The
Installation Manual SHALL cover, for each driver family, what it does, setup,
properties, actions, Programming, migration from BP and Chowmain drivers where
one exists, and known limits; and, for the suite, updates and
troubleshooting. Both SHALL have a contents page, working links and images,
and a readable printed layout.

#### Scenario: Reviewing the manuals before a release

- **WHEN** a release is prepared
- **THEN** both manuals have been reviewed against the content bar, and the
  Quick Start has been followed on a lab controller from a fresh install to a
  working device

#### Scenario: A broken link or image

- **WHEN** a manual links to a missing section or file, or references a
  missing image
- **THEN** `make check` fails, naming the manual and the target

### Requirement: The manuals stay in step with the drivers

Text the drivers already ship in their Composer documentation SHALL be reused
in the manuals from the same source, not copied, so a change to that text
reaches both.

#### Scenario: Shared driver documentation changes

- **WHEN** a shared documentation source changes
- **THEN** the next build of the manuals includes the change without a
  separate edit

### Requirement: The manuals stay public-safe

The manuals SHALL contain no lab, controller or private installation details,
and SHALL be built only from the open-source build of shared documentation.

#### Scenario: Building the manuals

- **WHEN** the manuals are built
- **THEN** they use the open-source build's documentation, never the
  DriverCentral build or lab notes

### Requirement: Installers can find the manuals

The README SHALL link to both manuals, and each release's notes SHALL link to
that release's PDFs.

#### Scenario: Reading the manuals for an installed release

- **WHEN** an installer opens a release on GitHub
- **THEN** its notes link to that release's Quick Start and Installation
  Manual

### Requirement: Every release's notes come from its changelog section

Each release's notes SHALL start with the entries of its revision's section in
`CHANGELOG.md`, followed by the links to its manuals. A release whose revision
has no section, or a section with no entries, SHALL fail before it is
published.

#### Scenario: Publishing a release with a changelog section

- **WHEN** the release workflow publishes a release whose revision has a
  changelog section with entries
- **THEN** the release notes list those entries and link both manuals

#### Scenario: Tagging a release without a changelog section

- **WHEN** a release tag is pushed and `CHANGELOG.md` has no section for its
  revision, or that section has no entries
- **THEN** the tag build and the release fail, naming the revision
