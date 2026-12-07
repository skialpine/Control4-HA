# Spec Delta

## MODIFIED Requirements

### Requirement: Every legacy driver has an upgrade or migration path

Every pinned original BP driver and every driver in the separate legacy driver
suite SHALL have either a verified in-place update or a Switch-style migration
to a suite driver. Detection or a manual checklist alone SHALL NOT satisfy this
requirement. Each path SHALL record its supported predecessor revisions. A
migration SHALL begin only after an installer request.

#### Scenario: An original BP package can keep its installed interfaces

- **WHEN** the installer updates a verified predecessor in place
- **THEN** the instance retains its room, saved Home Assistant target, native
  connections and Programming
- **AND** the installer can resume operation after the new driver confirms
  feedback

#### Scenario: A legacy driver needs a replacement

- **WHEN** the installer requests migration of a qualified legacy driver
- **THEN** the preview identifies its destination, retained settings,
  connections and Programming requiring attention
- **AND** the original remains available until a confirmed cutover with recovery
  comparable to the Switch workflow
- **AND** the public migration instructions refer to the predecessor as a legacy
  driver

#### Scenario: A legacy task has no qualified equivalent yet

- **WHEN** an installer or homeowner relies on a feature whose replacement has
  not passed the same task
- **THEN** assessment identifies the unqualified feature and pauses that
  device's migration with the original still working
- **AND** the gap blocks qualification of that family's migration path until an
  equivalent passes the task

#### Scenario: A legacy media player only launches apps

- **WHEN** the installer migrates a legacy Apple TV or Android TV media player
  whose Virtual Switcher is the room's additional video endpoint with nothing on
  its outputs, beside another driver as the room's player
- **THEN** the preview lists each mini-app with its app name and launch type
- **AND** the migration adds a Media Player for the same entity with its Remote
  Entity ID and button map, and HA Media Apps in the Virtual Switcher's room
  role
- **AND** cutover connects each mini-app's replacement to the same-numbered HA
  Media Apps input and leaves the room's other player unchanged
- **AND** before the original is released, the migration confirms that each
  moved App input finds its app and the Media Player, without opening an app on
  the room's TV; the installer's test after the migration opens one

#### Scenario: A legacy media player is the room's player

- **WHEN** the installer migrates a legacy Apple TV or Android TV media player
  that is the room's player, with mini-apps connected to its numbered inputs
- **THEN** the preview lists each mini-app with its app name and launch type
- **AND** the migration adds a Media Player in the player's room role, carrying
  and reading back the Remote Entity ID and button map, and HA Media Apps with
  the player's display connections
- **AND** cutover moves the player's display and room connections to HA Media
  Apps and its room audio to the Media Player, and connects each mini-app's
  replacement to the same-numbered HA Media Apps input
- **AND** before the original is released, the migration confirms that each
  moved App input finds its app and the Media Player, without opening an app on
  the room's TV; the installer's test after the migration opens one

#### Scenario: A legacy player's mini-apps are replaced

- **WHEN** the installer migrates a legacy Apple TV or Android TV media player
  with Netflix and YouTube TV mini-apps on its numbered inputs, and the project
  has Control4's Netflix and YouTube TV Universal Minidrivers
- **THEN** the preview lists those Universal Minidrivers as the mini-apps'
  replacements, matched by app name
- **AND** each replacement takes the mini-app's name and room and is connected
  to the mini-app's input number on HA Media Apps
- **AND** after testing, the two mini-apps are listed for removal with the
  player

#### Scenario: The project has no Universal Minidriver for a mini-app's app

- **WHEN** no Universal Minidriver in the project matches a legacy mini-app's
  app
- **THEN** the review names the app and the room and asks the installer to add
  Control4's Universal Minidriver for it to the room in Composer
- **AND** the migration connects the copy the installer adds
- **AND** the review offers no app driver of the suite's own instead
- **AND** until a replacement is connected, neither the mini-app nor the legacy
  player is listed for removal

#### Scenario: An Apple TV player's Apple TV+ mini-app

- **WHEN** a legacy Apple TV player's Apple TV+ mini-app opens the Home
  Assistant source TV
- **THEN** the review names Control4's Apple TV Universal Minidriver as its
  replacement, and the migration uses `um_Apple_TV.c4z` once it is in the
  project
- **AND** on a legacy Android TV player, a mini-app that opens a source named TV
  is not matched to the Apple TV app

#### Scenario: Legacy Programming uses runtime-created events

- **WHEN** a legacy Event or Select driver has Programming on events it created
  for event types or options
- **THEN** migration matches each event by its event type or option name to the
  replacement's event, never by event ID
- **AND** an event without an exact match remains in manual review and keeps the
  original in control

#### Scenario: A legacy driver depends on its own gateway

- **WHEN** a driver from the separate legacy suite reaches Home Assistant
  through its own gateway
- **THEN** migration proceeds only after that gateway's installation is verified
  to be the Home Assistant the Coordinator uses
- **AND** a different or unverified installation keeps the original in place and
  explains why

#### Scenario: A legacy use depends on an unmapped Programming action

- **WHEN** assessment cannot verify an equivalent action on the new driver
- **THEN** the installer sees the manual review required and the original driver
  is kept available until the path is verified
