# suite-distribution Specification

## Purpose

Grow the suite in stages, and install every family from the Coordinator alone, so Quick Setup adds the drivers an installation needs without separate package installs.

## Requirements

### Requirement: Staged expansion of the suite
A release beyond the initial milestone SHALL list its qualified families, exact package identities and compatible versions. Each qualified family SHALL be separately installable with the Coordinator. The updater SHALL stage and verify the applicable installed packages before reload and update the Coordinator after those packages.

#### Scenario: Only some families are installed
- **WHEN** an installer updates a project containing Light and Fan from a release that also includes sensors
- **THEN** the update verifies the relevant installed drivers, updates the Coordinator last and leaves the project's set of installed families intact

#### Scenario: A staged wave is incomplete
- **WHEN** a required installed package fails release integrity or compatibility checks
- **THEN** installation does not start and the project retains its currently installed drivers

### Requirement: Coordinator-only Quick Setup installation
The Coordinator package SHALL carry the same archives distributed for each supported Quick Setup family. An explicitly confirmed Create action SHALL install a missing or older driver file before adding that device, which updates every device already using that file in place. It SHALL keep a current driver file as it is.

#### Scenario: Only the Coordinator has been imported
- **WHEN** an installer confirms creating a Home Assistant device whose driver file is missing
- **THEN** the Coordinator installs that driver from its package and continues the confirmed add, binding and setup

#### Scenario: An original BP driver uses the file
- **WHEN** an installer confirms creating a device whose driver file an original BP driver already uses at an older version
- **THEN** the Coordinator installs the suite file, Director updates the original in place, and the confirmed add continues

#### Scenario: The driver file cannot be installed
- **WHEN** the confirmed Create action cannot install the required file
- **THEN** Quick Setup offers the installer a manual import path and preserves the selection for another review
