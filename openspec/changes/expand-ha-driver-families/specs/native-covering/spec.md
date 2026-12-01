# Spec Delta

## Purpose

Give Control4 projects native blind and garage door controls with accurate movement and endpoint feedback.

## ADDED Requirements

### Requirement: Independent blind movement and tilt
Blinds SHALL expose supported movement, stop, position and tilt through the applicable native controls and Programming. It SHALL preserve qualified keypad connections and keep position and tilt feedback independent.

#### Scenario: A shade has position and tilt
- **WHEN** the user changes tilt on a shade that supports position and tilt
- **THEN** Control4 sends only the tilt command and updates the tilt reading from confirmed feedback

### Requirement: Verified garage door state and control
Garage Door SHALL map supported open and close actions and confirmed endpoint state to the relays and contacts that a Control4 relay garage door controller connects to, as the Finite Labs ESPHome cover does. It SHALL preserve qualified relay and contact connections. Ambiguous movement or missing feedback MUST NOT be presented as confirmed open or closed.

#### Scenario: A door has no position reading
- **WHEN** the endpoint reports opening followed by unavailable without reporting an open endpoint
- **THEN** Control4 distinguishes movement and loss of feedback from a confirmed open state
- **AND** it does not infer a position or repeat the command

### Requirement: Legacy Cover control options
Blinds SHALL expose a native Cover control, a saved position mode and a step-by-step keypad binding, and SHALL allow the installer to select lift or tilt for the native control. Garage Door SHALL have no proxy of its own, so a BP Garage Door updates in place. It SHALL keep the BP relay, both contacts and the Close, Open and Toggle keypad links with their BP directions, SHALL keep the legacy Blind's Step-by-Step link, and SHALL add separate Open, Close and Stop relays for a relay garage door controller. A legacy Blind on a garage door SHALL migrate to Garage Door. An override MUST NOT imply an end limit.

#### Scenario: The installer selects open and close mode
- **WHEN** the installer saves the open and close position mode for a position-capable cover and reopens its settings
- **THEN** the saved mode persists and the native control offers discrete movement without intermediate position requests

#### Scenario: A keypad stops a cover and reverses its direction
- **WHEN** a step click is received while a cover is moving and can stop
- **THEN** the driver requests Stop and waits for confirmed feedback
- **AND** a later click at a confirmed intermediate position moves opposite the last confirmed direction, when that direction is known
