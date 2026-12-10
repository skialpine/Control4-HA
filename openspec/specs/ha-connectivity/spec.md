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

### Requirement: Shared connection and exact subscriptions
All consumers of one Coordinator SHALL share its authenticated HA connection. State subscriptions and initialization reads MUST be limited to explicitly selected endpoints and required linked targets. Healthy control MUST use pushed feedback rather than repeated polling.

#### Scenario: Multiple drivers select the same endpoint
- **WHEN** several family drivers subscribe to one HA entity
- **THEN** the Coordinator shares the underlying subscription and retains it until its last consumer releases ownership

### Requirement: No broad discovery fallback
Queries SHALL request only relevant domains, attributes or exact entities. A failed filtered request MUST produce an actionable error and MUST NOT trigger an all-state or full-registry fetch. Optional companion absence MUST retain filtered native discovery.

#### Scenario: Filtered discovery fails
- **WHEN** HA rejects a scoped query or returns an invalid response
- **THEN** discovery reports that failure without attempting a broader read

### Requirement: Correlated command results
Service requests SHALL retain caller/selection correlation and expose rejection, timeout and transport failure distinctly. A queued or accepted command MUST NOT be presented as confirmed physical state. Delayed results from an old selection MUST NOT alter its replacement.

#### Scenario: HA rejects a thermostat command
- **WHEN** HA returns a validation error for a requested setpoint
- **THEN** the initiating thermostat reports failure and keeps its last confirmed feedback

### Requirement: Independent readiness and recovery
Consumers SHALL distinguish Coordinator binding, HA transport, selected entity availability, subscription readiness and optional companion preparation. Reconnection MUST acquire fresh selected-state evidence before live gestures become actionable; historical snapshots MUST NOT replay programming events.

#### Scenario: HA is connected but an event subscription is pending
- **WHEN** a gesture-capable driver has not received subscription confirmation and a fresh snapshot
- **THEN** it reports the pending boundary rather than claiming HA is disconnected or forwarding stored gestures

### Requirement: Lifetime isolation and cleanup
Selection changes, disconnects, destruction and reloads SHALL retire affected reads, subscriptions, callbacks and scheduled work. Old feedback MUST NOT operate a replacement target. Cleanup MUST release held logical outputs and remain effective when one resource's cleanup fails.

#### Scenario: Selection changes before its property callback
- **WHEN** a selected endpoint or mode has changed and an unrelated HA message arrives
- **THEN** old holds and stale target state are retired before any early routing rejection can defer cleanup

#### Scenario: Driver is updated with work outstanding
- **WHEN** a callback from the previous driver lifetime executes after destruction
- **THEN** it sends no commands or notifications and does not recreate resources

### Requirement: Credentials and payload privacy
Tokens SHALL be stored in password-protected configuration, excluded from routine logs and diagnostics, and withheld from redirected destinations. Diagnostic traces MUST be opt-in, bounded and independent of control decisions.

#### Scenario: Diagnostic collection after an authentication failure
- **WHEN** an installer exports diagnostics
- **THEN** the report identifies the failed authentication boundary without including the token or raw private device payloads

### Requirement: Coordinated upgrade retains connection and programming behavior
The suite SHALL preserve the Coordinator's connection settings, TLS configuration, provider binding, events, variables and saved service programming during upgrade from either supported baseline. The updated and migrated children MUST reconnect to the Coordinator on the same suite revision and provide scoped state, service, catalog and preparation behavior.

#### Scenario: The suite cutover finishes
- **WHEN** the complete suite has reloaded at the selected revision and any required migration has been verified
- **THEN** the preserved connection authenticates, existing bindings recover scoped subscriptions, and saved programming and migrated control produce confirmed feedback
