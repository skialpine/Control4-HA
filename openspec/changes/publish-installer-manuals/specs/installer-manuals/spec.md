# Spec Delta

## Purpose

Installers can read every driver's manual on GitHub, outside Composer, and
the published manual always matches the one the driver ships.

## ADDED Requirements

### Requirement: Every packaged driver has a manual on GitHub

The repository SHALL publish one installer manual for each driver package the
suite builds, readable in a browser on GitHub without downloading or
installing anything. Drivers that share one source driver, such as the Fan
variants, MAY share one manual.

#### Scenario: Reading a manual before installing

- **WHEN** an installer opens the repository on GitHub
- **THEN** they can reach a readable manual for any driver in the suite in
  two clicks from the README

#### Scenario: A new driver is added

- **WHEN** a driver is added to the suite and has no published manual
- **THEN** `make check` and CI fail, naming the driver

### Requirement: Published manuals match the shipped documentation

Each published manual SHALL have the same content as the documentation
packaged in its driver, generated from the same source.

#### Scenario: The driver's documentation changes

- **WHEN** a driver's documentation source changes and the published manual
  is not regenerated
- **THEN** `make check` and CI fail, naming the manual that is out of date

### Requirement: Manuals stay public-safe

Published manuals SHALL contain only what the shipped driver documentation
contains, with no lab, controller or private installation details.

#### Scenario: Generating the manuals

- **WHEN** the manuals are generated
- **THEN** they come only from the open-source build of each driver's
  documentation, never the DriverCentral build or lab notes

### Requirement: Releases point to their manuals

Each release's notes SHALL link to the manuals as they were at that
release's tag.

#### Scenario: Reading the manual for an installed release

- **WHEN** an installer opens a release on GitHub
- **THEN** its notes link to the manuals index at that release's tag
