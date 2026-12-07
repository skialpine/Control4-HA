# Spec Delta

## ADDED Requirements

### Requirement: Every legacy driver has an upgrade or migration path
Every pinned original BP driver and every driver in the separate legacy driver suite SHALL have either a verified in-place update or a Switch-style migration to a suite driver. Detection or a manual checklist alone SHALL NOT satisfy this requirement. Each path SHALL record its supported predecessor revisions. A migration SHALL begin only after an installer request.

#### Scenario: An original BP package can keep its installed interfaces
- **WHEN** the installer updates a verified predecessor in place
- **THEN** the instance retains its room, saved Home Assistant target, native connections and Programming
- **AND** the installer can resume operation after the new driver confirms feedback

#### Scenario: A legacy driver needs a replacement
- **WHEN** the installer requests migration of a qualified legacy driver
- **THEN** the preview identifies its destination, retained settings, connections and Programming requiring attention
- **AND** the original remains available until a confirmed cutover with recovery comparable to the Switch workflow
- **AND** the public migration instructions refer to the predecessor as a legacy driver

#### Scenario: A legacy task has no qualified equivalent yet
- **WHEN** an installer or homeowner relies on a feature whose replacement has not passed the same task
- **THEN** assessment identifies the unqualified feature and pauses that device's migration with the original still working
- **AND** the gap blocks qualification of that family's migration path until an equivalent passes the task

#### Scenario: A legacy media player only launches apps
- **WHEN** the installer migrates a legacy Apple TV or Android TV media player whose Virtual Switcher is the room's additional video endpoint with nothing on its outputs, beside another driver as the room's player
- **THEN** the preview lists each mini-app with its app name and launch type
- **AND** the migration adds a Media Player for the same entity with its Remote Entity ID and button map, and HA Media Apps in the Virtual Switcher's room role
- **AND** cutover moves each verified mini-app connection to the same-numbered HA Media Apps input and leaves the room's other player unchanged
- **AND** before the original is released, the migration confirms that each moved App input finds its app and the Media Player, without opening an app on the room's TV; the installer's test after the migration opens one

#### Scenario: A legacy media player is the room's player
- **WHEN** the installer migrates a legacy Apple TV or Android TV media player that is the room's player, with mini-apps connected to its numbered inputs
- **THEN** the preview lists each mini-app with its app name and launch type
- **AND** the migration adds a Media Player in the player's room role, carrying and reading back the Remote Entity ID and button map, and HA Media Apps with the player's display connections
- **AND** cutover moves the player's display and room connections to HA Media Apps and its room audio to the Media Player, and moves each verified mini-app connection to the same-numbered HA Media Apps input
- **AND** before the original is released, the migration confirms that each moved App input finds its app and the Media Player, without opening an app on the room's TV; the installer's test after the migration opens one

#### Scenario: Legacy Programming uses runtime-created events
- **WHEN** a legacy Event or Select driver has Programming on events it created for event types or options
- **THEN** migration matches each event by its event type or option name to the replacement's event, never by event ID
- **AND** an event without an exact match remains in manual review and keeps the original in control

#### Scenario: A legacy driver depends on its own gateway
- **WHEN** a driver from the separate legacy suite reaches Home Assistant through its own gateway
- **THEN** migration proceeds only after that gateway's installation is verified to be the Home Assistant the Coordinator uses
- **AND** a different or unverified installation keeps the original in place and explains why

#### Scenario: A legacy use depends on an unmapped Programming action
- **WHEN** assessment cannot verify an equivalent action on the new driver
- **THEN** the installer sees the manual review required and the original driver is kept available until the path is verified

### Requirement: Loading the suite updates predecessors in place
Loading the suite SHALL update every predecessor that shares a suite file name in place, and no predecessor SHALL keep running beside a suite driver of the same file. A predecessor that only a migration can replace SHALL be migrated to keep working with the suite.

#### Scenario: Loading the suite updates original BP drivers in place
- **WHEN** the suite is installed or updated, or Quick Setup adds a device, while original BP drivers that share a suite file name are in the project
- **THEN** Director updates each of them in place with the suite package, keeping its room, connections, Programming, schedule and settings

#### Scenario: An original that needs a replacement must be migrated
- **WHEN** the project has a predecessor that only a migration can replace, such as a BP Switch or a legacy-suite driver
- **THEN** the installer is told that it must be migrated to keep working with the suite
- **AND** the migration starts from the installer's request

### Requirement: Original BP drivers update in place unless a function requires replacement
Each original BP driver SHALL update in place, keeping its file name, model, proxy type, connection IDs, property names and Programming IDs. A replacement SHALL be used only when a functional change cannot be made to the existing device, such as a different proxy type, and SHALL record that reason. Package independence SHALL NOT justify a replacement.

#### Scenario: A BP driver whose proxy is unchanged
- **WHEN** an installer imports the suite package for BP Fan, Blinds, Garage Door, Lock, Alarm Panel or Media Player
- **THEN** the existing device updates in place and keeps its ID, room, bindings, scenes and Programming without a migration

#### Scenario: A BP Fan speed variant
- **WHEN** an installer imports the suite package for a BP Fan 3-, 4-, 5-, 6- or 9-speed variant or the default Fan
- **THEN** the package with the same file name updates the device in place and keeps the variant's speed count, so saved speed Programming sets the same percentage

#### Scenario: A BP driver needs a new proxy for native control
- **WHEN** the suite driver needs a proxy the original never had, as for BP Switch
- **THEN** the original is replaced through the staged migration, and the record names the proxy change as the reason

### Requirement: One feature set per driver
Each suite driver SHALL offer a single feature set, the superset of its BP, legacy and suite predecessors, to every installation. No feature, setting, connection or Programming item SHALL depend on which predecessor a device was updated or migrated from. An updated or migrated device MAY start with its predecessor's saved setting values, which the installer can change like any other setting.

#### Scenario: A new installation and an updated original
- **WHEN** one Fan is added new and another is updated in place from a BP Fan
- **THEN** both offer the same settings, connections and Programming, and differ only in the values the updated fan carried over

#### Scenario: New, updated and migrated drivers look the same
- **WHEN** an installer opens Properties, Connections or Programming on a newly added driver and on the same family updated or migrated from a predecessor
- **THEN** both show the same properties, names, order, connections and Programming items

#### Scenario: A predecessor-only option
- **WHEN** a predecessor offered a setting the suite driver supports, such as client certificate files on the Coordinator
- **THEN** every installation of the suite driver offers it, not only one updated from that predecessor

### Requirement: Full parity with each predecessor
Each suite driver SHALL offer every connection, Programming event, command, condition and installer setting of each BP or legacy driver it replaces, or a verified equivalent. It SHALL add native Control4 capabilities beyond the predecessor where the platform and Home Assistant support them. A missing equivalent is a gap to implement, not a known limit.

#### Scenario: A predecessor connection has no suite equivalent
- **WHEN** the parity inventory finds a predecessor connection, event or command the suite driver does not offer
- **THEN** the family's migration path is not qualified until the suite driver offers a verified equivalent

### Requirement: Mixed projects remain operable
Introducing a family SHALL preserve verified operation of existing suite drivers and compatible original drivers. An incomplete or failed replacement SHALL preserve or restore the verified original route and report the recovery outcome.

#### Scenario: A project has an original Garage Door and a new Fan
- **WHEN** the new Fan is added to the existing Coordinator
- **THEN** the fan and garage door retain separate scoped commands and confirmed feedback
