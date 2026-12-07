# ha-connectivity Specification

## Purpose

Connect every driver family to Home Assistant through the Coordinator's one connection, using standard Home Assistant operation, with optional Bridge features versioned, a scoped catalog, confirmed native Programming, and trust certificates that survive updates and carry over from predecessor drivers.

## Requirements

### Requirement: Standard Home Assistant operation for additional families
Additional families SHALL use standard Home Assistant discovery, state and action APIs wherever those APIs supply the needed behavior. Basic family selection and control SHALL operate with the Bridge absent. The Coordinator SHALL limit requests to the configured endpoint, verified auxiliary targets and supported family operations.

#### Scenario: Fan operates without the Bridge
- **WHEN** the installer selects a compatible fan while the Bridge is absent
- **THEN** Control4 can select it, recover its state and call the applicable fan actions through standard Home Assistant APIs

### Requirement: Versioned optional Bridge enhancements
A feature that needs provider-specific evidence or behavior SHALL use a bounded, versioned Bridge capability only when established for the selected endpoint. An absent, incompatible or rejecting Bridge SHALL leave supported standard operation available and report the affected feature's status.

#### Scenario: A provider-specific keypad feature loses support
- **WHEN** the Bridge no longer offers the required capability for the selected device
- **THEN** Control4 leaves ordinary native commands and feedback available and prevents use of the unverified feature

### Requirement: Scoped catalog growth
Discovery for additional families SHALL request the applicable domains and project only the fields needed for current setup and selection. It SHALL reuse verified freshness evidence where available and preserve independent functions from the same device.

#### Scenario: A device owns an independent fan and temperature sensor
- **WHEN** the installer opens the Fan and Generic Sensor pickers
- **THEN** each includes its applicable endpoint and neither receives unrelated device classes

### Requirement: Reused connection and confirmed native Programming
Every additional family SHALL use the shared automatic Coordinator connection rules and retain manual bindings and intentional disconnections. Native controls and Programming SHALL expose supported commands, state conditions, variables and events. Fresh snapshots SHALL restore state without replaying commands, button presses or transition events.

#### Scenario: A configured driver restarts during a temporary outage
- **WHEN** its Coordinator reconnects and receives the selected device's current state
- **THEN** the driver recovers its binding and selection and updates available native state and Programming conditions
- **AND** the snapshot does not fire a new physical occurrence

### Requirement: Home Assistant trust certificates survive updates
The installer SHALL be able to paste the PEM text of a private or self-signed CA certificate, and of a client certificate and its unencrypted private key, into Coordinator properties without copying files onto the controller. The Coordinator SHALL validate it, keep it in driver persistent storage and provide it as a certificate file before each connect. Peer and hostname verification SHALL stay on. Released packages SHALL contain no certificate or key material.

#### Scenario: A pasted private CA survives an update and a restart
- **WHEN** the installer pastes a valid CA certificate and the Coordinator later updates in place and the controller restarts
- **THEN** the Coordinator reconnects with peer verification using the stored certificate, without a reinstall or file copy

#### Scenario: A server certificate the controller cannot verify
- **WHEN** a migrated installation's server certificate cannot be verified with the controller's trust store or a stored certificate
- **THEN** the Coordinator stays disconnected, reports that a trusted certificate is needed and does not turn verification off

#### Scenario: Pasted text is not a certificate
- **WHEN** the protected property contains text that is not a PEM certificate
- **THEN** the Coordinator keeps any previously stored certificate, reports the rejection and does not log the pasted text

### Requirement: Predecessor certificate settings carry over
An in-place update SHALL keep each predecessor's certificate settings working where the files remain. A certificate or key file the updated Coordinator can still read SHALL be kept the same way as a pasted one. A certificate file the update removed from the driver's folder SHALL be reported with how to paste the certificate. Files on the controller root path SHALL keep their saved paths.

#### Scenario: A CA certificate file is still readable after the update
- **WHEN** an updated Coordinator's saved CA certificate file can be read on its first start
- **THEN** its certificate is kept the same way as a pasted one, shown in CA Certificate, and the file path is cleared

#### Scenario: The update removed a certificate file from the driver's folder
- **WHEN** an original BP Coordinator kept its certificate files in its driver folder, which an update replaces
- **THEN** the updated Coordinator stays disconnected and asks the installer to paste the CA certificate into CA Certificate, after which later updates keep it

#### Scenario: An original BP Coordinator keeps root-path certificates
- **WHEN** an original BP Coordinator with Directory Start Path set to Root updates in place
- **THEN** it keeps its saved certificate paths and reconnects without moving the files
