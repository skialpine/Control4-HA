# automatic-updates Specification

## Purpose

Keep installed suite drivers current through the driver template's GitHub
updater, used as delivered, so homeowners do not need Composer for updates.

## Requirements

### Requirement: Installer bootstrap

The installer SHALL load one driver, HA Extend Connector, in Composer's Add or
Update Driver dialog. It carries every other suite driver. The installer SHALL
verify the installed revision.

#### Scenario: Install the first suite release

- **WHEN** the installer has loaded HA Extend Connector and added devices with
  Quick Setup
- **THEN** the installed suite packages use that release's matching revision
- **AND** later releases on the selected channel install without further
  Composer action while Automatic Updates is on

### Requirement: Template updater as delivered

The HA Coordinator SHALL update the suite through the Extend template's
`extend.updates` and the base template's `lib.github-updater` and
`lib.update-settings` as delivered, asking it for the Coordinator's own file
only. The other drivers follow from the copies the Coordinator carries. The
suite MUST NOT add its own release selection, verification, staging, journal or
ownership logic around the template updater.

#### Scenario: The template changes its updater

- **WHEN** a template update changes `lib.github-updater`
- **THEN** the suite takes the new behavior with no suite code to adapt

### Requirement: Coordinator update controls

The HA Coordinator SHALL offer **Automatic Updates** (On by default), **Update
Channel** (Production by default, or Prerelease) and an **Update Drivers**
action. While Automatic Updates is on, the lowest-numbered Coordinator SHALL
call the template's `updateAll` every 30 minutes for its own driver file.
**Update Drivers** SHALL call it with a forced update. Child drivers MUST NOT
expose update settings or actions.

#### Scenario: New Production release

- **WHEN** a newer production release is published and Automatic Updates is on
- **THEN** the template updater installs it within the next check, without
  Composer or per-release approval

#### Scenario: Many lights share a Coordinator

- **WHEN** the scheduled check becomes due
- **THEN** only the Coordinator calls the updater, which updates the
  Coordinator, and the new Coordinator updates every installed suite driver when
  it loads

### Requirement: Release assets for the template updater

Each release SHALL be published by the template's release workflow as delivered,
with `HA.Coordinator.c4z` attached under that name. An update MUST NOT need any
other driver file from the release, and MUST NOT add devices of uninstalled
families to the project.

#### Scenario: The release lists only HA Extend Connector

- **WHEN** a newer release lists no other driver file
- **THEN** the update installs HA Extend Connector, and it updates the project's
  other suite drivers when it loads

#### Scenario: The release lacks HA Extend Connector

- **WHEN** the selected release lacks `HA.Coordinator.c4z`
- **THEN** the template updater reports the missing file and installs nothing

### Requirement: Drivers the Coordinator carries

When the Coordinator loads, it SHALL bring project devices running an older
suite driver up to the copy it carries, with the template's `lib.embedded`. A
carried driver no device runs is left out until Quick Setup prepares it for the
first device. It adds no device to the project.

#### Scenario: Import HA Extend Connector by hand

- **WHEN** the installer imports a newer HA Extend Connector in Composer
- **THEN** it updates every installed suite driver to its own revision when it
  loads

#### Scenario: A driver no device runs is behind

- **WHEN** the driver store holds an earlier release of a suite driver that no
  device runs, and Quick Setup adds the first device that uses it
- **THEN** the store holds the Coordinator's carried copy before the device is
  added

### Requirement: Release and lifecycle recovery

After a driver reload, consumers MUST recover their selections and settings and
reacquire fresh state without duplicate control. An update that stops partway is
finished by **Update Drivers**, which forces the update and installs whatever is
still out of date.

#### Scenario: Coordinator reloads

- **WHEN** the template updater installs the Coordinator's own file
- **THEN** the replacement reconnects using its saved configuration and the
  children keep their selections

### Requirement: Diagnostic independence

Update checks MUST NOT include HA credentials. A failed check MUST NOT interrupt
device control.

#### Scenario: GitHub is temporarily unreachable

- **WHEN** a scheduled check fails
- **THEN** existing device control continues, and the updater's error is logged
