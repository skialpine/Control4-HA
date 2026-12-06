# Design

## Context

See proposal.md for why. The current state that shapes the approach:

- Media Player's Device Setup (`src/ha/media-apps-setup.lua`) adds HA Media Apps
  and each chosen app. It calls `C4:AddDevice(file, room, name, callback)`
  through `lib.companions`, then binds the app's `RF_MINI_APP` output (3101) to
  a free App input. The Coordinator carries every app package and installs it
  first (`media-app-packages.lua`, `hub.lua`, `consumer.lua`).
- `C4:AddDevice` can only add a driver whose file is on the controller. A driver
  file is on the controller when the project already uses it. A driver cannot
  fetch a file from Control4's online database; only Composer can.
- A Universal Minidriver (UM) is a `media_player` proxy with an `RF_MINI_APP`
  output. It publishes `APP_NAME` and per-platform `SERVICE_IDS` variables, such
  as `UM_NV_SHIELD` for the Android TV package, but no Apple TV ID. One UM can
  connect to several switchers.
- HA Media Apps already reads a UM's `APP_NAME` and `UM_NV_SHIELD`
  (`src/ha/media-apps.lua`). Media Player resolves an app's ID by request or by
  catalog name and alias (`src/ha/media-launch.lua`).
- Control4's database has a UM for each catalog app. File names don't always
  follow the app name: `um_netflix.c4z`, `um_hbo_max.c4z`, `um_Disney_Plus.c4z`,
  `um_plex.c4z`, `um_amazon.c4z` (Prime Video), `um_youtube.c4z`,
  `um_Apple_TV.c4z`, `um_CBS_All_Access.c4z` (Paramount+), `um_hulu.c4z`,
  `um_Peacock.c4z`, `um_espn.c4z`, `um_Apple_Music.c4z`. Their models are the
  names Composer shows, such as "Disney Plus" and "Amazon Prime Video".
- The DriverWorks system events include `OnItemAdded` for an item added to the
  project and `OnVariableAdded` for a variable a driver adds. The deprecated
  `OnProjectChanged` is not used.

## Goals / Non-Goals

**Goals:**

- One path per app per room, with every app chosen in Device Setup either
  connected or named with the installer's next step.
- Apple TV launches keep working for UMs through the catalog.
- The release carries no app driver of its own, instead of thirteen.

**Non-Goals:**

- Writing to a UM's variables or properties. The suite reads UMs only.
- Downloading UMs. Only Composer adds a driver the project has never used.
- A migration for the suite's own twelve app drivers. The suite never shipped,
  and HA Media Apps still accepts any driver that publishes `APP_NAME`.

## Decisions

### Device Setup offers the mini-apps the project has

Device Setup lists the project's media player proxies with
`C4:GetDevicesByC4iName("media_player.c4i")` and reads each one's driver file
with `C4:GetDevices` (never during `OnDriverInit`). It keeps each device whose
proxy has an `RF_MINI_APP` output, and groups them by driver file, one entry per
file, named by the app's `APP_NAME`. It leaves out:

- the legacy suite's mini-app files, which the guided migration replaces;
  offering copies would add devices that need migrating;
- a UM this player can't open: on an Apple TV, one with no catalog Apple TV ID
  that Home Assistant doesn't list; on an Android TV, one with neither an
  Android TV package nor a catalog ID nor a Home Assistant source.

A TV maker's own app drivers, such as LG's, use their maker's connection class
instead of `RF_MINI_APP`, so the filter never finds them.

Under the list, a note says how to get more apps: "To add an app that isn't
listed, add its Universal Minidriver to <room> in Composer, then reopen this tab
to add it here." It doesn't promise that HA Media Apps connects the app: before
the first add, HA Media Apps isn't in the room, and a room with another app
switcher leaves the choice to the installer. Reopening the tab always works,
since the add reuses an unconnected copy in the room. Apps Home Assistant lists
for the player come first.

Alternative: list the driver files on the controller. A driver has no supported
way to list them. A file installed but used by no device is the only thing lost.
On the projects checked so far, every UM file on the controller was in use.

### The catalog maps UM files to app IDs

`resources/media-apps/apps.json` gains each catalog app's UM file.
`tools/media_apps.py` writes it into `media-app-catalog.lua`. Media Player finds
a UM's catalog entry by its file, compared case-insensitively, and then by its
`APP_NAME` and aliases. A UM's own name can differ from Home Assistant's, for
example "Max" for HBO Max, so the file is the reliable key.

### What Device Setup does for each chosen app

For each app, in order:

1. If a device in the player's room runs the app's file and its output is
   connected to nothing, connect it.
1. Otherwise add a copy of that file to the room with `C4:AddDevice`, named with
   the app's name, and connect it. A UM in the same room that is connected to
   another switcher is left alone, and the copy is added.

A copy whose add fails, because Director reports 0 or doesn't answer in time, is
named in the result as not added, with the steps "Select Add apps to try again.
If it still fails, add the Universal Minidriver for <app> to <room> in
Composer". The Coordinator installs only HA Media Apps, the first time a room
gets one; every app's file is already on the controller.

Alternative: share one UM across rooms by connecting it to every room's HA Media
Apps. That works when the rooms don't share switchers. It makes ambiguous paths
in a room where a TV already uses the UM, and the UM's room placement no longer
says where it is used. Copies match how Quick Setup already adds drivers per
room.

### Automatic connection on `OnItemAdded` and `APP_NAME`

HA Media Apps registers for `OnItemAdded` and `OnVariableAdded`. On a Control4
test controller, adding a UM reports, in order:

1. `OnItemAdded` for the UM's driver (`itemtype` 6). Its proxy doesn't exist
   yet.
1. `OnItemAdded` for its proxy (`itemtype` 7, `idparent` the driver), with only
   its connection to the driver. Both events carry `idroom`.
1. The proxy's connection to the driver (`OnBindingAdded`).
1. The UM adds its `RF_MINI_APP` output as it starts, with no event for it, then
   its variables: `APP_NAME` on the driver comes after the output exists.

So when a `media_player.c4i` proxy is added to HA Media Apps' room, HA Media
Apps keeps its ID. If the proxy already has its App output, HA Media Apps
connects it at once; otherwise the driver's `APP_NAME` variable connects it. A
mini-app needs `APP_NAME` to open anyway. HA Media Apps connects it to its first
free App input only when no other device in the room has an App input, of either
class: `RF_MINI_APP`, or the legacy suite's `RF_HOMEASSISTANT_APP`, which a
legacy Virtual Switcher's App inputs take. Until the installer removes a legacy
player after its migration, its Virtual Switcher holds HA Media Apps back, and
the **Added App** status says to remove the old driver in Composer. Otherwise,
or when no input is free, it leaves the device unconnected, sets its **Added
App** status to say which device and why, and logs it. It never disconnects
anything. It connects only proxies added while it runs, so a mini-app already in
the project, and the installer's choices about it, stay as they are.

Device Setup may add a copy into the same room. Whichever driver connects the
copy first wins; the other finds it already on HA Media Apps and counts it
connected. HA Media Apps also registers for `OnBindingAdded`, which Director
sends for a driver's `C4:Bind` and for a connection made in Composer (tested on
a Control4 controller). When the App output of the app it last left unconnected
gets a connection, by Device Setup or in Composer, **Added App** says where it
is connected: an App input on this switcher, or the other device by name. It
keeps that app across restarts, so the status still updates after one.

Alternative: connect every unconnected mini-app in the room at each driver
start. That would take back a mini-app the installer had deliberately
disconnected. Reacting only to the add event keeps the installer's later
choices.

### Removing the suite's app drivers

`tools/media_apps.py` generates only the catalog and the Device Setup tiles. The
twelve `drivers/app-*` folders, `drivers/app-custom`, their icon sets and their
manuals are deleted, and so is the Custom App's module `src/ha/media-app.lua`.
`media-app-packages.lua` lists only HA Media Apps. Release install,
installed-suite detection, package identity checks and the migration's exclusion
list follow from that list, with no other code.

The Custom App first stayed for a service with no UM. It is removed too
(2026-12-05): Control4 publishes a UM for every legacy mini-app checked, and an
installer adds any UM in Composer, so a suite app driver only gave the project a
second kind of app to keep. Its `HA_APPLE_TV_ID` and `HA_ANDROID_TV_ID`
variables and its status request go with it; a UM's IDs come from the catalog
and its `UM_NV_SHIELD` variable.

### Platform names

On an Apple TV, Home Assistant lists the Apple TV app as "TV" (and Apple Music
as "Music"). On a TV or another player, "TV" is a TV input, so a plain alias
would make Launch App and Device Setup treat that input as the Apple TV app.
`apps.json` gives such a name under `platform_names`, and
`catalog.find(name, platform)` matches it only on that platform. Device Setup
and Launch App don't need it: on an Apple TV the catalog's app ID opens the app.
The migration does: a legacy Apple TV launcher's Apple TV+ mini-app names the
source "TV", and its profile's platform lets the migration match it to
`um_Apple_TV.c4z`.

### Migration fixes found in qualification

Running the migrations for this change on the test projects found four faults,
fixed here (tasks 7.1–7.4). A migration installs every driver it adds before it
adds it, and adds every new driver before it moves the first original, so a
failed install or add leaves its original as it was. Replacing a player that
only opens apps sets Room Player to the room's other player whose video reaches
a display, or asks in the review when several do. The replacing Media Player
takes the name rooms showed for the player.

Device Setup keeps each app's tile from the same marks, so the app list looks
the same.

### The migration replaces legacy mini-apps

A legacy mini-app works only while the legacy suite's other drivers are in the
project, so keeping it would leave an app that stops working once the installer
removes the legacy player. The guided migration of a legacy Apple TV or Android
TV player therefore treats each mini-app on its Virtual Switcher as one more
driver to replace:

- A legacy mini-app has no app IDs: it names the Home Assistant source it opens,
  such as "YouTube TV", or for the legacy custom mini-app whatever the installer
  set. Control4 publishes more than 300 UMs, and every legacy mini-app checked
  has one (YouTube TV is `um_youtube_TV.c4z`, Stremio `um_Stremio.c4z`), so the
  replacement is found by that app name, not only from the catalog. A UM in the
  project matches when its `APP_NAME`, or the catalog app it maps to, is the
  same app, compared without case and through the catalog's names and aliases (a
  "Paramount+" mini-app matches `um_CBS_All_Access.c4z`).
- The replacement takes the mini-app's name and room, and its App output goes to
  the same-numbered App input on HA Media Apps. It is a free copy already in the
  room, or a copy of the project's UM added to the room, added with the other
  new drivers before the first original moves (7.2).
- With no matching UM in the project, a driver can't add one. The review names
  each such app with the room: "Add Control4's Netflix Universal Minidriver to
  Den in Composer, then choose Check Composer changes." The migration then uses
  that copy. When the catalog knows the app, the item uses the catalog's name,
  which is how Control4 names the UM ("Paramount+" for a "Paramount Plus"
  source, "Apple TV" for an Apple TV launcher's "TV"). The suite has no app
  driver to offer instead. While the legacy Virtual Switcher is in the room, HA
  Media Apps is not the room's only App switcher, so it doesn't take the added
  UM onto another input first.
- Programming and other references to a mini-app go through the same reference
  review as any original.
- The legacy mini-apps join **Show old drivers to remove** with the player. The
  player isn't listed while any of its mini-apps lacks a connected replacement,
  because removing it ends the mini-apps' license.

Alternative: keep the legacy mini-apps on HA Media Apps (the first plan). It
leaves apps that stop working after the legacy suite is removed. Alternative: a
suite Custom App for an app with no UM in the project. That saves a Composer
step but leaves a suite driver where the project should have Control4's UM, and
the suite no longer carries one.

## Risks / Trade-offs

- [Reading every media player proxy is slow on a big project] → Read them once
  per Device Setup view, not per app. Lab-check the time on the larger test
  project.
- \[A UM adds its App output after `OnItemAdded`\] → Measured on a Control4 test
  controller: the output exists by the time the UM adds `APP_NAME`, so that
  event connects it. No timer.
- [A UM connected to HA Media Apps and to a TV in another room] → No ambiguity:
  Director routes per room. Lab-check one UM on two switchers in different rooms
  before relying on it.
- [Control4 renames a UM file] → The catalog entry falls back to the UM's
  `APP_NAME` and aliases. The release checklist looks up each catalog UM file in
  Control4's database.
- \[A UM's `APP_NAME` differs from Home Assistant's source name, for example
  "Disney Plus" vs "Disney+"\] → Catalog aliases already cover the known cases.
  Add any new pair to `apps.json` as data.

## Migration Plan

- No installed project runs the twelve drivers. On a Control4 test controller,
  the three test copies are removed and replaced with UMs during testing.
- Archive `expand-ha-driver-families` before this change, because its
  `native-media` requirements are the ones this delta modifies.
- Rollback: revert the change. The twelve drivers come back from git, and
  nothing on a controller depends on their absence.

## Open Questions

- Does Director accept a second `C4:AddDevice` of a UM file with the same name
  in the same room without asking? (The lab check decides only the copy's name;
  the approach stays the same.)
