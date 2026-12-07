# native-media Specification

## Purpose

Give Control4 rooms everything a Home Assistant media player can do: live progress, sources, seeking, grouping, sound modes, browsing, search and its queue.

## Requirements

### Requirement: Live playback progress
While a player is playing, Media Player SHALL advance the room's progress bar from the last position Home Assistant reported and the time it reported it, at most once a second. It SHALL stop advancing when playback pauses or stops, and correct itself from each new report.

#### Scenario: A player that reports position only on changes
- **WHEN** Home Assistant last reported position 60 s while the player is playing, and 10 s pass with no new report
- **THEN** the room's progress bar shows about 70 s

### Requirement: Choosing a source
For a player that reports sources:
- **Select Source** in Programming SHALL offer the player's sources as a list.
- The room SHALL show a Sources list, and choosing a source SHALL switch the player to it.

For a player that reports no sources, neither SHALL be offered.

#### Scenario: A homeowner picks a source in the room
- **WHEN** a homeowner opens Sources for a player that lists TV and Spotify and chooses Spotify
- **THEN** Home Assistant switches the player to Spotify

### Requirement: Moving within the playing item
For a player that can seek, Media Player SHALL:
- offer skip back and skip forward buttons in the room's controls;
- offer a **Seek** action in Programming that goes to a position;
- keep every position within the item's length.

Composer lists a driver's actions for every device, so on a player that cannot seek, **Seek** sends nothing.

#### Scenario: Skip forward near the end
- **WHEN** a homeowner presses skip forward 20 s before the item ends
- **THEN** the player seeks to the item's end, not past it

### Requirement: Grouping players
For a player that can group:
- Media Player SHALL offer **Join** and **Unjoin** actions in Programming. Join names another suite Media Player whose player can group.
- The player's current group SHALL be shown in a variable.

On a player that cannot group, Join and Unjoin send nothing and say why in Last Command Result.

#### Scenario: Joining two speakers
- **WHEN** Programming joins the Kitchen player to the Living Room player
- **THEN** Home Assistant groups them and both players' group variables list both

### Requirement: Sound mode and playlist actions
- For a player that reports sound modes, Media Player SHALL offer a **Sound Mode** action listing them, and show the current sound mode.
- For a player that can clear its playlist, it SHALL offer a **Clear Playlist** action.
- On a player without these actions, they send nothing and say why in Last Command Result.

#### Scenario: A receiver with sound modes
- **WHEN** Programming sets the sound mode to Movie on a player that lists Movie
- **THEN** Home Assistant sets that sound mode, and Media Player shows Movie as current

### Requirement: Browsing and searching the player's media
For a player that can browse, the room SHALL let a homeowner browse its library and favorites, see artwork, and play an item. Artwork SHALL follow the Artwork respects authentication boundaries requirement. For a player that can search, the room SHALL also offer search. Large folders SHALL load in pages.

#### Scenario: Playing a favorite
- **WHEN** a homeowner opens the player's favorites in the room and chooses one
- **THEN** the player plays it through Home Assistant

#### Scenario: A player that cannot browse
- **WHEN** the selected player does not report browsing
- **THEN** the room shows no browse screens for it

### Requirement: The player's queue
For a player that exposes its queue through Home Assistant, the room SHALL show the upcoming items with the playing item marked. Choosing an item SHALL play it. For other players, the room SHALL show only the playing item.

#### Scenario: Jumping ahead in the queue
- **WHEN** a homeowner chooses the third upcoming item in the queue
- **THEN** the player plays that item

### Requirement: Telling the room why an action failed
When a room action cannot be carried out, Media Player SHALL show the reason on the touch screen as well as in Last Command Result. Examples are an unknown source or a player that is unavailable.

#### Scenario: A source that no longer exists
- **WHEN** a room chooses a source the player no longer lists
- **THEN** the touch screen shows that the source is not available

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
The suite SHALL carry no app driver of its own and SHALL use Control4's Universal Minidrivers for every service. Media Player's Device Setup SHALL offer each mini-app already in the project that the player can open, with a note that more apps are added in Composer, and SHALL connect only the ones the installer chooses.

#### Scenario: The installer adds apps for a player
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

### Requirement: HA Media Apps keeps the player's connections
The first add of Media Apps for a player SHALL also add one HA Media Apps switcher, move the player's audio and video outputs onto it and give its outputs the connections the player had, so Media Player keeps its original identity and connections. HA Media Apps SHALL also accept Control4 universal mini-apps and the legacy suite's app drivers.

#### Scenario: The first apps are added for a player
- **WHEN** the installer adds the first Media Apps for a player connected to a display
- **THEN** one HA Media Apps is added with the display connections the player had, and the player's outputs connect to it
- **AND** Media Player keeps its identity and its other connections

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

### Requirement: Media Apps in both room setups
Media Apps SHALL work with the suite Media Player as the room's Apple TV or Android TV player, and beside Control4's own Apple TV or Android TV driver as the room's player. In the second setup the Media Player SHALL be only the launch target for the same Home Assistant entity, HA Media Apps SHALL be the room's additional video endpoint, and the room SHALL keep the other driver as its player: HA Media Apps SHALL switch the room to, or send the room's controls to, the player named in its Room Player setting rather than the Media Player.

#### Scenario: Apps with the suite Media Player as the room's player
- **WHEN** the room's Apple TV or Android TV is the suite Media Player and a room selects a Media App
- **THEN** the app opens on the player through Home Assistant and the room's controls reach the player

#### Scenario: Apps beside Control4's own Apple TV or Android TV driver
- **WHEN** the room's Apple TV or Android TV runs on Control4's own driver and the installer adds Media Apps through a Media Player for the same device
- **THEN** choosing an app opens it on the device through Home Assistant
- **AND** the room's player stays Control4's driver

#### Scenario: Room Player set on HA Media Apps
- **WHEN** Room Player names Control4's Apple TV driver and an app opens
- **THEN** with Passthrough Mode off the room switches to Control4's driver, and with it on the room's controls go to Control4's driver, not to the Media Player

### Requirement: Remote navigation through Home Assistant
Where the player has a matching Home Assistant remote entity, Media Player SHALL offer directional navigation, select, back, menu and home controls on its Control4 surfaces and send them only to that remote.

#### Scenario: A player has no matching remote
- **WHEN** the selected player has no verified matching remote entity
- **THEN** Media Player hides the navigation controls and keeps transport and volume available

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
