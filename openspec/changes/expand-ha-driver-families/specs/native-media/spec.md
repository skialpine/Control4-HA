# Spec Delta

## Purpose

Let Control4 users discover, route and control supported Home Assistant media players with reliable playback feedback.

## ADDED Requirements

### Requirement: Native media transport and routing
Media Player SHALL offer the supported transport, volume and playback settings on its qualified Control4 media surfaces. It SHALL preserve qualified room and AV routing and show confirmed playback state and metadata. Source selection and browsing SHALL be offered where supported by both the Home Assistant player and Control4.

#### Scenario: Two players have different playback capabilities
- **WHEN** a room selects a player that supports playback and volume but lacks source selection
- **THEN** Control4 offers supported controls for that player and sends its actions only to the selected endpoint

### Requirement: Artwork respects authentication boundaries
Media Player SHALL preserve playback and metadata if artwork is unavailable. Artwork displayed in Control4 MUST use a verified retrieval path that keeps Home Assistant credentials and signed provider URLs out of user-visible metadata and shared logs.

#### Scenario: An artwork URL includes private credentials
- **WHEN** Home Assistant reports track metadata with an artwork URL that lacks a qualified retrieval path
- **THEN** Control4 displays the supported metadata and omits the unverified artwork URL

### Requirement: Media Apps for the apps a player has
Each supported service SHALL have its own Media App driver carrying the service's name and logo, plus a Custom App whose name and app IDs the installer sets. Media Player's Device Setup SHALL offer the Media Apps matching the apps Home Assistant lists for the player, or every Media App when it lists none, and SHALL add only the ones the installer chooses. The first add for a player SHALL also add one HA Media Apps switcher, move the player's audio and video outputs onto it and give its outputs the connections the player had, so Media Player keeps its original identity and connections. Selecting a Media App SHALL open its app on the player through Home Assistant, waking the player first when it is off or in standby: as a source when the player lists the app, otherwise by its Apple TV or Android TV app ID. HA Media Apps SHALL also accept Control4 universal mini-apps and the legacy suite's app drivers. A Passthrough Mode SHALL choose between keeping the app as the room's Watch source, with its controls passed to the player, and selecting the player once the app opens.

#### Scenario: A homeowner picks an app while the player sleeps
- **WHEN** a room selects a Media App whose player is in standby
- **THEN** Control4 wakes the player and opens the app through Home Assistant

#### Scenario: Home Assistant has disconnected from an Apple TV
- **WHEN** a room selects a Media App while the player's Home Assistant remote is off, which disconnects Home Assistant from an Apple TV
- **THEN** Media Player turns the remote on to reconnect, then wakes the player and opens the app

#### Scenario: The installer adds apps for a player
- **WHEN** Home Assistant lists Netflix and HBO Max among the player's sources
- **THEN** Device Setup offers those two apps and a Custom App, and adds only the ones chosen to the player's room

#### Scenario: An app the player cannot open
- **WHEN** the player neither lists the app nor accepts an app ID for its platform
- **THEN** Media Player refuses the launch and sends nothing to Home Assistant

### Requirement: Remote navigation through Home Assistant
Where the player has a matching Home Assistant remote entity, Media Player SHALL offer directional navigation, select, back, menu and home controls on its Control4 surfaces and send them only to that remote.

#### Scenario: A player has no matching remote
- **WHEN** the selected player has no verified matching remote entity
- **THEN** Media Player hides the navigation controls and keeps transport and volume available
