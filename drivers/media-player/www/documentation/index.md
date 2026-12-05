# Home Assistant Media Player

Choose a player in Device Setup. In Composer, connect the player's **Room
Audio** to the room's **Audio End-Point** so the room can listen to it. Connect
its **Video output** to the TV or receiver's video input and its **Audio
output** to the receiver's audio input. To have the room's volume and mute
control the player itself, also connect **Room Audio** to the room's **Audio
Volume**. Do this only when the player is the room's volume device: room volume
then controls the player for every source, not the receiver or TV.

Open the room's media controls for playback and Now Playing information. The
transport controls reflect the selected player's capabilities. Volume, mute,
shuffle and repeat depend on support from the player. The progress bar moves
during playback, even for a player that reports its position only when it jumps.
A player that can seek also gets skip back 15 seconds and skip forward 30
seconds buttons while it plays something with a known length, so not live radio.
They stop at the start or end of what is playing. When a room action fails, such
as on a player that has gone offline, the touch screen shows why.

Now Playing shows the cover or picture Home Assistant has for what is playing.
The Coordinator reads it from Home Assistant and the controller serves it, so it
appears on every touch screen and app, at home or away. The picture is deleted
once playback stops. When Home Assistant has no picture, such as for a radio
station without a logo, Now Playing shows the station's logo if the browse list
had one, and otherwise the Media Player's icon.

## Browse, search and the queue

A player that Home Assistant can browse gets **Browse** and, when it has
favorites, **Favorites** tabs in the room's media controls. A player with a list
of sources gets a **Sources** tab, where choosing a source switches to it. Open
folders to find music, stations or other media and tap an item to play it. A
player that can queue also offers **Play next** and **Add to queue**. Folders of
any size load a page at a time as the list scrolls. Pictures from Home Assistant
come through the controller; pictures from public services load directly, so
touch screens need internet access to show them.

A player that can search its media, such as a Music Assistant player, shows a
search button. Results can be narrowed to artists, albums, tracks, playlists or
podcasts, and tapping one plays it.

For a Music Assistant player, Now Playing lists the queue: the playing item and
up to 50 that play after it, with pictures and lengths. Tap an upcoming item to
play it. The whole queue needs Home Assistant 2026.12 or later; earlier versions
show the playing and next items. Choosing an item from the queue needs Home
Assistant 2027.1 or later; earlier versions show a message saying so. Other
players show only what is playing now.

## Apps

Apps are Control4's Universal Minidrivers, plus the suite's **Custom App** for a
service that has none. Under **Apps** in **Device Setup**, choose the apps to
show in the room and select **Add apps**.

The list shows the apps already in the project that open on this player, such as
a Netflix Universal Minidriver on a TV in another room. Apps Home Assistant
lists for the player come first. The list leaves out the older Home Assistant
suite's apps, which the guided migration replaces, and a TV maker's own app
drivers, which can't connect to HA Media Apps. On an Apple TV, it also leaves
out an app that Home Assistant doesn't list and that the suite doesn't know,
because a Universal Minidriver has no Apple TV ID. On an Android TV, it leaves
out an app that Home Assistant doesn't list and that has no Android TV package.
The **Custom App** is always offered. To add an app that isn't listed, add its
Universal Minidriver to the room in Composer, then reopen **Device Setup** to
add it. When HA Media Apps is already the room's only device with **App**
inputs, it connects the new app itself, and the list shows it as added. **Select
all** chooses every listed app except the **Custom App**.

The first time, HA Media Apps is added to the room. The player's audio and video
outputs move to HA Media Apps, and its outputs take the connections the player
had. A player with no video connection is watched on HA Media Apps instead,
which becomes the room's video endpoint, or its additional video endpoint when
the room already has one. Then, for each app chosen:

- an app of the same driver already in the room and connected to nothing is
  connected to HA Media Apps;
- otherwise a copy is added to the room and connected. This is also how an app
  used in another room gets to this one. An app connected to the room's TV stays
  on the TV, and HA Media Apps gets its own copy.

The result says which apps were added and which were connected. An app that
could not be copied is named: select **Add apps** to try again, and if it is
still not added, add its Universal Minidriver to the room in Composer. After
adding the **Custom App**, the result reminds you to set its **App Name** in
Composer.

When Control4's own Apple TV or Android TV driver is the room's player, the
Media Player can serve only to open apps: leave its video output unconnected,
hide it from the room in Composer, and set **Room Player** on HA Media Apps to
Control4's driver and **Passthrough Mode** to **Off**. See the HA Media Apps
guide for both setups.

Selecting an app in the room opens it on the player, waking the player first. An
app Home Assistant lists for the player opens as that source. Otherwise it opens
by its Apple TV or Android TV app ID. Use **Launch App** in Programming to open
an app without selecting it.

Set **Remote Entity ID** to the player's remote in Home Assistant to navigate
from the room: the arrows, Select, Menu and Back. With a remote, Android TV apps
open through the remote, and an Apple TV whose remote has been turned off in
Home Assistant is reconnected before it wakes. **Player Type** chooses Apple TV
or Android TV keys and app IDs; **Automatic** recognizes Android TV from its
remote.

The button map chooses what the room's Home, Menu, Info, Guide, Prev, Star,
Pound, color and custom buttons send through the remote: Wakeup, Suspend, Home,
Top_Menu, Menu, Select, Play, Pause, a long Home or Select, Back, Info, Guide,
volume up, down and mute, a media key (play/pause, play, pause, stop, next,
previous, record, rewind, fast forward) or, on a color button, its color key.
Apple TV's remote has no Info, Guide, mute, record or color key, so on an Apple
TV those choices send nothing. Mute is Android TV's microphone mute key;
Volume_Mute mutes the sound. Play and Media_Play, and Pause and Media_Pause,
send the same key; Back sends Top_Menu's key on Android TV and Menu's on Apple
TV. The button map appears once **Remote Entity ID** is set.

**Room Off** is what the player does when the room turns off: **Turn Off** turns
it off, and a key choice sends that key through the remote in **Remote Entity
ID**. **Do Nothing**, a key choice with no remote, or **Turn Off** on a player
that cannot turn off just stops the player, or turns it off if it cannot stop.

## Programming

- **Select Source** switches the player to a source chosen from its list. The
  list holds the sources Home Assistant reports for the player now, so it is
  empty for a player with no sources, and some players report none while off.
- **Seek** moves to a position, in seconds, within what is playing.
- **Sound Mode** sets one of the sound modes the player lists, such as Movie on
  a receiver.
- **Clear Playlist** clears the player's playlist.
- **Join** groups another HA Media Player with this one, so they play together;
  the list shows only players that can group. **Unjoin** takes this player out
  of its group.

The **Media source**, **Sound mode** and **Media group** variables show the
current source, sound mode and grouped players. An action the player cannot take
sends nothing and says why in **Last Command Result**.

## Automatic room on and off

Choose rooms in **Auto Power Rooms**. When the player turns on by itself, such
as from its own remote, those rooms that are off start watching it. With **Delay
For Auto Off** set, once the player has been off for that long, those rooms
still watching the player or one of its apps turn off.

Use **Quick Setup** on the Home Assistant Connection to add the driver in a
room. Check the room's media controls after assigning the audio connections.
[Installation and troubleshooting](https://github.com/skialpine/Control4-HA/blob/main/documentation/installation.md)

## Known limits

- Home Assistant offers a queue only for Music Assistant players, so other
  players show only what is playing now.
- The progress bar cannot be dragged; move within what is playing with the skip
  buttons or **Seek**.
- Players are grouped from Programming, not from the room.

## Updating a BP Media Player

This driver keeps the BP Media Player file name, model, connections and setting
names. Importing it updates an existing BP Media Player 102 in place. The room,
connections and Programming are kept, and the saved entity remains selected. The
audio and video connections and the now-playing variables are kept. After the
update, open **Device Setup** to confirm the selected device and its current
state.

An updated player shows its newer connection types (analog video, multi-channel
audio, and room volume on **Room Audio**) and the **Video output** name after
the controller next restarts; until then Composer keeps the old ones. To see
them now, restart the controller.
