# automatic-updates Specification

## Purpose

Keep installed suite drivers current through the driver template's GitHub updater, used as delivered, so homeowners do not need Composer for updates.

## Requirements

### Requirement: Installer bootstrap
The installer SHALL download and extract one suite driver ZIP, then select all of its driver packages together in Composer's Add or Update Driver dialog. The same import process SHALL apply when the ZIP includes more driver families. The installer SHALL verify the installed revision.

#### Scenario: Install the first suite release
- **WHEN** the installer has downloaded the release bundle
- **THEN** the installed suite packages use that release's matching revision
- **AND** later releases on the selected channel install without further Composer action while Automatic Updates is on

### Requirement: Template updater as delivered
The HA Coordinator SHALL update the suite through the template's `lib.github-updater` and `lib.update-settings` as delivered, wired the way Finite Labs' ESPHome driver wires them. The suite MUST NOT add its own release selection, verification, staging, journal or ownership logic around the template updater.

#### Scenario: The template changes its updater
- **WHEN** a template update changes `lib.github-updater`
- **THEN** the suite takes the new behavior with no suite code to adapt

### Requirement: Coordinator update controls
The HA Coordinator SHALL offer **Automatic Updates** (On by default), **Update Channel** (Production by default, or Prerelease) and an **Update Drivers** action. While Automatic Updates is on, the lowest-numbered Coordinator SHALL call the template's `updateAll` every 30 minutes for the repository's driver files. **Update Drivers** SHALL call it with a forced update. Child drivers MUST NOT expose update settings or actions.

#### Scenario: New Production release
- **WHEN** a newer production release is published and Automatic Updates is on
- **THEN** the template updater installs it within the next check, without Composer or per-release approval

#### Scenario: Many lights share a Coordinator
- **WHEN** the scheduled check becomes due
- **THEN** only the Coordinator calls the updater, which updates every installed suite file from one release

### Requirement: Release assets for the template updater
Each release SHALL be published by the template's release workflow as delivered, with every suite `.c4z` attached under its driver file name. The updater updates only driver files the project has installed, and MUST NOT add devices of uninstalled families to the project.

#### Scenario: Release is missing an installed driver
- **WHEN** the selected release lacks an asset for an installed suite file
- **THEN** the template updater reports the missing asset and installs nothing

### Requirement: Drivers the Coordinator carries
When the Coordinator loads, it SHALL pass every driver it carries to the template's `InstallDrivers`, as the template documents for a host. The template puts a carried driver the controller lacks into its driver store, and brings project devices running an older suite driver up to the copy the Coordinator carries. A carried driver no device runs has no installed version for the template to compare, so the Coordinator passes its carried copy as the package body, and the store's copy is replaced when it differs. It adds no device to the project.

#### Scenario: Import Home Assistant Connection by hand
- **WHEN** the installer imports a newer Home Assistant Connection in Composer
- **THEN** it updates every installed suite driver to its own revision when it loads

#### Scenario: A driver no device runs is behind
- **WHEN** the driver store holds an earlier release of a suite driver that no device runs, and the Coordinator loads
- **THEN** the store holds the Coordinator's carried copy of that driver, and no device is added

### Requirement: Release and lifecycle recovery
After a driver reload, consumers MUST recover their selections and settings and reacquire fresh state without duplicate control. An update that stops partway is finished by **Update Drivers**, which forces the update and installs whatever is still out of date.

#### Scenario: Coordinator reloads last
- **WHEN** the template updater installs the Coordinator's own file after the child files
- **THEN** the replacement reconnects using its saved configuration and the children keep their selections

### Requirement: Diagnostic independence
Update checks MUST NOT include HA credentials. A failed check MUST NOT interrupt device control.

#### Scenario: GitHub is temporarily unreachable
- **WHEN** a scheduled check fails
- **THEN** existing device control continues, and the updater's error is logged
