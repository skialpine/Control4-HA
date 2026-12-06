# Spec Delta

## MODIFIED Requirements

### Requirement: Media Apps for the apps a player has
The suite SHALL carry no app driver of its own and SHALL use Control4's Universal Minidrivers for every service. Media Player's Device Setup SHALL offer each mini-app already in the project that the player can open, with a note that more apps are added in Composer, and SHALL connect only the ones the installer chooses.

#### Scenario: The installer sees the apps the project has
- **WHEN** the project has Netflix, Hulu, Paramount+ and Max Universal Minidrivers connected to a TV in another room
- **THEN** Device Setup offers those four apps, with a note to add other apps' Universal Minidrivers in Composer

#### Scenario: A chosen app's mini-app is already in the room
- **WHEN** the installer chooses Netflix and the room has a Netflix Universal Minidriver whose output is connected to nothing
- **THEN** Device Setup connects that mini-app to a free App input and adds no driver

#### Scenario: A chosen app is used elsewhere in the project
- **WHEN** the installer chooses Max, the room has no free Max mini-app, and another room has one
- **THEN** Device Setup adds a copy of that mini-app to this room, connects it to a free App input, and the result names it

#### Scenario: A mini-app the player cannot open
- **WHEN** the project has a Universal Minidriver that is not in the suite's app catalog and Home Assistant doesn't list it for an Apple TV player
- **THEN** Device Setup doesn't offer it for that player

#### Scenario: Drivers that are not offered
- **WHEN** the project has a legacy suite mini-app or a TV maker's own app driver
- **THEN** Device Setup doesn't offer either one

#### Scenario: A copy cannot be added
- **WHEN** Director doesn't add the copy of a chosen mini-app
- **THEN** the result names the app, says it could not be added, and asks the installer to add its Universal Minidriver to the room in Composer

#### Scenario: The project has no mini-app the player can open
- **WHEN** the project has no Universal Minidriver that the player can open
- **THEN** Device Setup offers no app and says the project has no Universal Minidriver for an app this player opens, with the note to add one in Composer
- **AND** it offers no app driver of the suite's own

### Requirement: Opening a Media App
Selecting a Media App SHALL open its app on the player through Home Assistant, waking the player first when it is off or in standby: as a source when the player lists the app, otherwise by its app ID for the player's platform. A mini-app's Android TV ID SHALL be its own Android TV package when it has one; its Apple TV ID SHALL come from the suite's app catalog by the app's name or another name for it. A name an app has only on one platform, such as TV for the Apple TV app on an Apple TV, SHALL match that app only on that platform. A Passthrough Mode SHALL choose between keeping the app as the room's Watch source, with its controls passed to the player, and selecting the player once the app opens.

#### Scenario: A homeowner picks an app while the player sleeps
- **WHEN** a room selects a Media App whose player is in standby
- **THEN** Control4 wakes the player and opens the app through Home Assistant

#### Scenario: Home Assistant has disconnected from an Apple TV
- **WHEN** a room selects a Media App while the player's Home Assistant remote is off, which disconnects Home Assistant from an Apple TV
- **THEN** Media Player turns the remote on to reconnect, then wakes the player and opens the app

#### Scenario: A mini-app on an Apple TV that Home Assistant doesn't list
- **WHEN** a room selects the Disney Plus Universal Minidriver on an Apple TV whose Home Assistant sources do not include it
- **THEN** Media Player opens it by the Disney+ Apple TV ID from the catalog

#### Scenario: A mini-app on an Android TV
- **WHEN** a room selects a Universal Minidriver that carries an Android TV package on an Android TV player
- **THEN** Media Player opens it by that package, even when Home Assistant doesn't list the app

#### Scenario: A TV input named TV
- **WHEN** a player that is not an Apple TV lists a source named TV
- **THEN** Media Player treats it as that player's own source, not as the Apple TV app

#### Scenario: An app the player cannot open
- **WHEN** the player neither lists the app nor has an app ID for its platform from the app or the catalog
- **THEN** Media Player refuses the launch and sends nothing to Home Assistant

## ADDED Requirements

### Requirement: HA Media Apps connects mini-apps automatically
When an installer adds a mini-app to HA Media Apps' room in Composer and HA Media Apps is the only device in the room with App inputs, HA Media Apps SHALL connect it to a free App input. When it leaves a newly added mini-app unconnected, it SHALL say which one and why.

#### Scenario: A mini-app is added to the room
- **WHEN** the installer adds the Hulu Universal Minidriver to a room whose only App inputs are on HA Media Apps
- **THEN** HA Media Apps connects it to a free App input and the room can open Hulu

#### Scenario: The room has another switcher with App inputs
- **WHEN** the installer adds a mini-app to a room where a TV also has App inputs
- **THEN** HA Media Apps leaves it unconnected and its status names the mini-app and says the room has another switcher for apps

#### Scenario: No App input is free
- **WHEN** a mini-app is added and every App input on HA Media Apps is taken
- **THEN** HA Media Apps leaves it unconnected and its status names the mini-app and says no App input is free

#### Scenario: The installer connects a mini-app HA Media Apps left unconnected
- **WHEN** HA Media Apps left a mini-app unconnected and the installer then connects it, in Composer or through Device Setup, even after a driver restart
- **THEN** HA Media Apps' status says where the mini-app is connected: an App input on HA Media Apps or the other device by name

### Requirement: Each room has its own mini-app path
HA Media Apps SHALL NOT share a mini-app that is connected to another switcher in the same room; Device Setup SHALL connect a copy instead, so each app has one path in the room.

#### Scenario: The room's TV already has the app
- **WHEN** the installer chooses Netflix and the room's only Netflix mini-app is connected to the room's TV
- **THEN** Device Setup leaves that connection alone, adds a Netflix copy to the room and connects the copy to HA Media Apps
