# native-covering Specification

## Purpose

Give Control4 projects native blind and garage door controls with accurate movement and endpoint feedback.

## Requirements

### Requirement: Independent blind movement and tilt
Blinds SHALL expose supported movement, stop, position and tilt through the applicable native controls and Programming. It SHALL preserve qualified keypad connections and keep position and tilt feedback independent.

#### Scenario: A shade has position and tilt
- **WHEN** the user changes tilt on a shade that supports position and tilt
- **THEN** Control4 sends only the tilt command and updates the tilt reading from confirmed feedback

### Requirement: Blind travel feedback
Blinds SHALL tell the native control the position a commanded travel is going to and each position Home Assistant reports on the way, for a command from the native control, Programming, a keypad or a relay. It SHALL show a refused or unavailable cover stopped where it was last reported.

#### Scenario: A shade is sent partway
- **WHEN** the user sends a closed shade that takes positions to 50%
- **THEN** the native control shows it moving to 50%, at each position reported, and stopped where it comes to rest

### Requirement: Verified garage door state and control
Garage Door SHALL map supported open and close actions and confirmed endpoint state to the relays and contacts that a Control4 relay garage door controller connects to, as the Finite Labs ESPHome cover does. It SHALL preserve qualified relay and contact connections. Ambiguous movement or missing feedback MUST NOT be presented as confirmed open or closed.

#### Scenario: A door has no position reading
- **WHEN** the endpoint reports opening followed by unavailable without reporting an open endpoint
- **THEN** Control4 distinguishes movement and loss of feedback from a confirmed open state
- **AND** it does not infer a position or repeat the command

### Requirement: Blinds control options
Blinds SHALL expose a native Cover control, a saved position mode and a step-by-step keypad binding, and SHALL allow the installer to select lift or tilt for the native control. An override MUST NOT imply an end limit.

#### Scenario: The installer selects open and close mode
- **WHEN** the installer saves the open and close position mode for a position-capable cover and reopens its settings
- **THEN** the saved mode persists and the native control offers discrete movement without intermediate position requests

#### Scenario: A keypad stops a cover and reverses its direction
- **WHEN** a step click is received while a cover is moving and can stop
- **THEN** the driver requests Stop and waits for confirmed feedback
- **AND** a later click at a confirmed intermediate position moves opposite the last confirmed direction, when that direction is known

### Requirement: Garage Door keeps its predecessors' connections
Garage Door SHALL have no proxy of its own, so a BP Garage Door updates in place. It SHALL keep the BP relay, both contacts and the Close, Open and Toggle keypad links with their BP directions, SHALL keep the legacy Blind's Step-by-Step link, and SHALL add separate Open, Close and Stop relays for a relay garage door controller. A legacy Blind on a garage door SHALL migrate to Garage Door.

#### Scenario: A BP Garage Door updates in place
- **WHEN** a BP Garage Door with its relay, contacts and keypad links is updated to the suite Garage Door
- **THEN** it keeps its relay, both contacts and its Close, Open and Toggle links with their BP directions

#### Scenario: A legacy Blind drives a garage door
- **WHEN** the installer migrates a legacy Blind used on a garage door
- **THEN** its destination is Garage Door, with its relay, contacts and Step-by-Step link moved
