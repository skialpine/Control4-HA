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
