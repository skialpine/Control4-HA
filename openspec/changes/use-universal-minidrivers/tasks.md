# Tasks

## 1. Confirm how Director treats UMs before building on it

- [x] 1.1 On a Control4 test controller, add one UM to a room with HA Media
  Apps. Record that `C4:GetDevices` lists it with its driver file, and that its
  proxy shows the `RF_MINI_APP` output. Record the time of that read on the
  larger test project. Record whether `OnItemAdded` reaches a registered driver
  after the UM's proxy and output exist. Record whether a second `C4:AddDevice`
  of the same file into the same room succeeds without a prompt. Write the
  results, with no controller names, in this file. Verify each answer with a
  readback (`GetBindingsByDevice`, the driver's log).

  Results so far (2026-12-05, Director 3.4.3):

  - `OnItemAdded` reaches a registered driver: first for the UM's driver
    (`itemtype` 6, no proxy yet), then for its proxy (`itemtype` 7, `idparent`
    the driver), each with `idroom`. At both, the proxy has no `RF_MINI_APP`
    output. The UM adds the output as it starts, with no event, and then its
    variables; `OnVariableAdded` for `APP_NAME` on the driver arrives after the
    output exists (read back with `GetBindingsByDevice` and the driver's log).
  - `C4:GetProxyDevicesById` on a proxy ID answers the proxy itself.
  - The App output reads as provider `true` with class `RF_MINI_APP` in
    `C4:GetBindingsByDevice`.
  - With HA Media Apps updated, a Hulu UM added to a room whose only App inputs
    are on HA Media Apps was connected to App 1 (readback: binding 3101 bound to
    App 1); in a room with two HA Media Apps, each left it unconnected and named
    the other in **Added App**.
  - Device Setup's own copy of a UM file already in the project (`C4:AddDevice`
    from the Media Player driver) succeeds without a prompt: three copies into
    one room, then three into a second room, each read back on its App input
    with `GetBindingsByDevice`.
  - Time of the read (2026-12-06): Media Player's opt-in timing report times it,
    with the rest of Device Setup's view, as `media_apps.view`. On the lab test
    project (74 driver devices, six Media Players, twelve UMs), 20 views took a
    median of 42 ms (min 41, p95 46, max 48), with logging Off at level 3 and
    the clock `C4:GetTickCount`. Most of that is the player confirming its own
    connection; the device and mini-app read takes a few milliseconds and is
    made once per view. Details are in `documentation/performance-contract.md`.
    The read doesn't depend on controller hardware, so it is measured on the lab
    test project rather than an installed one (decided 2026-12-06).

- [x] 1.2 On a Control4 test controller, connect one UM to HA Media Apps in one
  room and to a second switcher in another room. Select it in each room and
  record that each room opens its own player and the other room's player is
  untouched. Verify on both players in the test Home Assistant.

  Result (2026-12-05): Director accepts a second consumer on a UM's App output.
  One Hulu UM fed HA Media Apps in two rooms (readback: two bound consumers on
  its output). Selected in the first room, that room's player opened
  `com.hulu.plus` and the other player's state did not change; selected in the
  second room, the same, the other way round.

## 2. Catalog carries each app's UM

- [x] 2.1 Add each catalog app's UM file to `resources/media-apps/apps.json`,
  using the file names from Control4's driver database recorded in design.md.
  Make `tools/media_apps.py` write them into `src/ha/media-app-catalog.lua`.
  Find a UM's catalog entry by file, compared case-insensitively, then by
  `APP_NAME` and aliases (for example "Max", "Amazon Prime Video", "Disney
  Plus"). Verify with a catalog test that every app has a UM file, that each
  UM's file and name resolve to its app, and that `make check` passes.
- [x] 2.2 Make Media Player open a UM by its catalog Apple TV ID when Home
  Assistant doesn't list the app, and keep opening it by its own Android TV
  package on Android TV. Verify with `test/test_ha_media_apps.lua` cases for a
  UM on Apple TV listed and unlisted, on Android TV with and without a package,
  and an app with no ID for the platform, which is refused and sends nothing.

## 3. Device Setup offers the project's mini-apps

- [x] 3.1 In `src/ha/media-apps-setup.lua`, build the offer from
  `C4:GetDevicesByC4iName` and `C4:GetDevices`, read once per view: one entry
  per driver file whose proxy has an `RF_MINI_APP` output, named by its
  `APP_NAME`, plus the Custom App. Leave out the legacy suite's mini-app files
  and any UM the player can't open (design.md). List apps Home Assistant lists
  for the player first. Verify with tests for a project whose only UMs are
  connected to a TV in another room (all offered), a legacy mini-app (not
  offered), a TV maker's app driver (not offered), an uncatalogued UM on Apple
  TV with and without a Home Assistant source, and an empty project (Custom App
  and the note only).

- [x] 3.2 For each chosen app, connect a device in the room that runs its file
  and whose output is free; otherwise add a copy of the file to the room and
  connect it. Leave a UM connected to another switcher in the room alone and add
  a copy. Name a failed or timed-out copy in the result as not added, with the
  step to add its Universal Minidriver in Composer. Keep the Custom App on the
  carried-package path. Verify with tests for each branch (free in room, used in
  another room, used only by the room's TV, copy fails, Custom App) and that
  every result names what was connected or the installer's next step.

- [x] 3.3 Update the Device Setup app list and results in
  `src/ha/media-apps-ui.js` and `drivers/media-player/www/html/index.html`. Show
  the project's apps, the note "To add an app that isn't listed, add its
  Universal Minidriver to <room> in Composer, then reopen this tab to add it
  here.", and results that say which apps were connected or copied. Verify with
  `node --test test/test_*.js`, then get a UI review of the page before marking
  done.

  Result (2026-12-05): an independent UI review of the packaged page, rendered
  with the driver's own payloads at a 420 px and a 900 px pane, covered adding
  apps, the empty project, apps already added, the Custom App, a partial
  failure, keyboard and screen-reader use. Fixed from it: the note no longer
  promises an automatic connection before HA Media Apps is in the room; a
  failure offers a retry before adding a driver in Composer, and names only the
  apps that need one; the Custom App's tile and result say to set its App Name;
  the list reads again while an add started elsewhere runs; Select all leaves
  out the Custom App; added apps read as ticked; an old result clears when the
  choice changes. A recheck found all of these fixed. The review saw the page's
  light look only. Awaiting native verification by the installer: the page in
  Composer's dark theme, reopening the tab after adding a driver, and the new
  apps in the Navigator Watch menu.

- [x] 3.4 Document the Device Setup flow in
  `drivers/media-player/www/documentation/index.md`: which apps are offered,
  connected or copied, the note, and the copy for additional rooms. Verify with
  `make check` (docs formatting) and by reading the page against the tests in
  3.1 and 3.2.

## 4. HA Media Apps connects added UMs

- [x] 4.1 Register HA Media Apps for `OnItemAdded`. Connect a new device in its
  room whose `RF_MINI_APP` output is unconnected to the first free App input,
  only when no other device in the room has an `RF_MINI_APP` input. Otherwise,
  or when no input is free, set a status naming the device and the reason, and
  log it. Never disconnect anything, and never touch a device that was in the
  project before the event. Use the order recorded in 1.1 for when the proxy is
  ready. Verify with tests for connect, another switcher in the room, no free
  input, a device in another room, a non-mini-app device and an
  already-connected UM.
- [x] 4.2 Document automatic connection and its status messages in
  `drivers/media-apps/www/documentation/index.md`. Verify with `make check` and
  that each status in 4.1 appears in the documentation.

## 5. Stop shipping the twelve app drivers

- [x] 5.1 Make `tools/media_apps.py` generate only the Custom App driver, the
  catalog and the Device Setup tiles. Delete the twelve `drivers/app-*` folders
  other than `drivers/app-custom`, along with their icon sets and lock entries.
  Update `resources/media-apps/README.md`. Verify `make build-nodocs` builds the
  Custom App and no other app package, and `tools/check_packages.py` passes.
- [x] 5.2 Reduce `src/ha/media-app-packages.lua` to HA Media Apps and the Custom
  App. Check that `release-install.lua`, `installed-suite.lua`, `hub.lua`,
  `consumer.lua`, `switch-upgrade.lua` and `migration-companion.lua` need
  nothing beyond the shorter list for the twelve drivers' removal (the migration
  fixes in 7 are separate). Update `tools/package_identities.py` and its test.
  Verify with `make test`, including the release-install, installed-suite and
  migration tests, and `node --test test/test_*.js`.
- [x] 5.3 Update `README.md`, `documentation/manuals/installation-manual.md` and
  `CHANGELOG.md` (Unreleased) to describe Control4's Universal Minidrivers and
  the Custom App instead of the suite's app drivers. Write "a Control4
  controller", not controller names, and no tool names. Verify with `make check`
  and `tools/manuals.py` building the manuals.

## 6. Lab qualification

- [x] 6.1 Back up the test project. Remove the three suite app drivers and add
  Netflix, Max and Hulu UMs to a room with a TV. Run Device Setup on the Bedroom
  Media Player and choose them, then do the same in a second room. Record which
  apps were offered, connected or copied, and that each opens on the player
  through the test Home Assistant, on Apple TV and Android TV where the test
  setup has them. Verify each with a readback of the App inputs and the player
  state.

  Result (2026-12-05, after a project backup; no suite app driver other than HA
  Media Apps left in the project):

  - Offered in each room: Hulu, Max, Netflix and Custom App. The legacy suite's
    Netflix and Plex mini-apps in the project were not offered.
  - No UM was in either room, so Device Setup copied Hulu, Max and Netflix into
    each room and connected the copies to App 1–3 ("Added Hulu, Max and Netflix
    to Den. They appear in its Watch menu."). UMs in other rooms, connected or
    not, were left as they were (readback of their App outputs).
  - Apple TV path (a player with no source list): each copy opened its app by
    the catalog's Apple TV ID, read back as the player's `media_content_id`
    (`com.hulu.plus`, `com.wbd.stream`, `com.netflix.Netflix`) in both rooms.
  - Android TV path (the test setup's player set to Android TV with its remote):
    Netflix sent `remote.turn_on` with `activity: com.netflix.ninja`, read from
    Home Assistant's service-call events. The setting was put back afterwards.
  - On a player that offers neither a source list nor `play_media`, the launch
    was refused: the player's state did not change.

- [x] 6.2 Add a UM in Composer to a room whose only App inputs are on HA Media
  Apps, and to a room with another app switcher. Record the automatic connection
  in the first room, and the status and the untouched connections in the second.
  Verify with `GetBindingsByDevice` and HA Media Apps' status.

  Result (2026-12-05): a Hulu UM added to a room whose only App inputs are on HA
  Media Apps was connected to App 1 ("Hulu is connected to App 1."). In a room
  with two HA Media Apps, each left a new UM unconnected and named the other; no
  existing connection changed. Connecting it afterwards, through Device Setup or
  in Composer, updated both statuses (for example "Hulu 2 is connected to App
  4." and "Hulu 2 is connected to Bedroom Apps.").

- [x] 6.3 Run a clean store, clean install and clean upgrade of the built suite
  on a Control4 test controller. Verify that no suite app driver other than
  Custom App is installed, that HA Media Apps and Media Player report Device
  connected, and that the legacy launcher migration still moves its mini-apps
  (`test/test_ha_legacy_launcher_migration.lua` and one lab run).

  Results (2026-12-05):

  - Clean upgrade: every suite package in use on the test controller (the
    release's version) moved to a higher-versioned candidate through Driver
    Update, families first and the Home Assistant Connection last, with no
    Director restart. Every suite device then reported Device connected, each HA
    Media Apps named its Media Player, **Added App** statuses survived the
    restart, and a UM app opened on its player afterwards. The candidate carries
    only HA Media Apps and the Custom App among app drivers.
  - The driver store still held seven older `HA.App.*` files that no device
    used, left by earlier installs on the test controller. An upgrade doesn't
    remove them; they were removed from the test controller's driver store, and
    no other project ever had them.
  - Legacy launcher migration (a legacy Apple TV used only as an app launcher,
    with Netflix and Plex mini-apps): the review carried the settings and found
    no other room player; the migration moved Netflix to App 1 and Plex to App 2
    of the new HA Media Apps, verified feedback, and said the room has no other
    player connected to a display. The new HA Media Apps left two unconnected
    UMs already in the room alone and set no **Added App** status. Selecting the
    moved Netflix reached the new Media Player; the test player offers neither
    that source nor `play_media`, so it sent nothing to Home Assistant, as
    designed.
  - Clean install on an empty project: with every suite, legacy HA and UM device
    removed, a new Home Assistant Connection connected, and Quick Setup added
    one Media Player to an empty room (Device connected). Device Setup's Apps
    offered only the Custom App. Adding it added HA Media Apps and the Custom
    App and connected the Custom App to App 1; the result read "Added Custom App
    to Den. It appears in its Watch menu. Set App Name in the Custom App's
    Properties in Composer." A Netflix UM then added to the room in Composer was
    connected to App 2 by HA Media Apps, with **Added App** "Netflix is
    connected to App 2." (readback: `GetBindingsByDevice`). Selecting it in the
    room sent `play_media` with `com.netflix.Netflix` (type `app`) to the Apple
    TV player, which then played Netflix. The project then ran no suite app
    driver other than the Custom App.
  - Clean store: the suite's 17 packages were removed from the test controller's
    driver store, with every suite device removed first. Only the Home Assistant
    Connection was installed by hand. Quick Setup and Device Setup then
    installed exactly HA Media Player, HA Media Apps and the Custom App, all at
    the candidate's version, and no other app driver. The same Custom App result
    and Netflix UM auto-connect followed, and selecting Netflix sent
    `play_media` with `com.netflix.Netflix`, which then played. The project and
    the other suite files were restored afterwards and every suite device
    reported Device connected.

## 7. Migration fixes found in qualification

Running the migrations on the test projects for this change found four faults in
the guided migration. They are fixed here because the media migration needs
them.

- [x] 7.1 Install every driver a migration adds before adding it, so it can add
  a project's first Media Player or first driver of any family. If a driver
  can't be installed, name the file to import and change nothing. Verify with
  `test/test_ha_additional_migration.lua` (the package is installed before the
  replacement is added; a package that can't be installed adds nothing and keeps
  the original; a player without HA Media Apps adds nothing) and
  `test/test_ha_switch_upgrade.lua` (the failed record says what to import).
- [x] 7.2 In a migration of several drivers, add all the new drivers, and any HA
  Media Apps they need, before moving the first original. A record whose add
  fails is not moved; the others still are. Verify with
  `test/test_ha_switch_upgrade.lua`.
- [x] 7.3 When an older suite Apple TV or Android TV player that only opens apps
  is migrated, set Room Player to the room's other player whose video reaches a
  display, or ask in the review when several do, and name it in the result or
  say there is none. Verify with `test/test_ha_legacy_launcher_migration.lua`,
  `test/test_switch_upgrade_ui.js` and the launcher lab run in 6.3, whose result
  said the room has no other player connected to a display.
- [x] 7.4 Give the replacing Media Player the name rooms showed for the player,
  not the older driver's app name. Verify with
  `test/test_ha_additional_migration.lua` (the Media Player takes the player's
  name and nothing else is renamed).

## 8. Replace legacy mini-apps in the migration

A legacy mini-app stops working once the migration removes the legacy suite's
other drivers, so the guided migration replaces it instead of moving it.

- [x] 8.1 Plan a replacement for each mini-app on a legacy player's Virtual
  Switcher: a UM in the project for the same app, matched by the mini-app's app
  name against each UM's `APP_NAME` and the catalog's names and aliases. Show it
  in the preview beside the mini-app's name.
- [x] 8.2 With no matching UM in the project, name the app and room in the
  review ("Add Control4's <app> Universal Minidriver to <room> in Composer, then
  choose Check Composer changes") and use the copy the installer adds, or a
  Custom App named after the app if the installer chooses one there. Confirm
  that HA Media Apps doesn't take that copy onto another input while the legacy
  Virtual Switcher is in the room.
- [x] 8.3 Add each replacement with the other new drivers, before the first
  original moves, with the mini-app's name and room, and connect its App output
  to the mini-app's input number on HA Media Apps. Carry references to the
  mini-app through the reference review.
- [x] 8.4 List the legacy mini-apps for removal with the player, and don't list
  the player while any of its mini-apps lacks a connected replacement.
- [x] 8.5 Tests: a catalog app's UM in the project; a UM outside the catalog
  (YouTube TV); no UM in the project, then one added in the room; the installer
  choosing a Custom App; the legacy custom mini-app; a failed add keeps the
  mini-app; the removal list waits for every replacement. Update the launcher
  migration tests that expect the mini-app to move as it is.
- [x] 8.6 Docs: the migration steps in `documentation/device-setup.md`, the
  installation manual, the HA Media Apps manual, the parity rows for the legacy
  mini-apps, and `CHANGELOG.md`.
- [x] 8.7 Lab run on the test controller: migrate a legacy launcher player with
  a UM-backed mini-app whose UM file is present, one whose file isn't, and one
  with no UM; open each replacement from the room; remove the originals. Done
  2026-12-05 on a Control4 controller with a legacy launcher player and two
  mini-apps (Netflix, Plex), in three runs from the same project backup:
  - The Netflix UM file was on the controller, so the migration added a copy in
    the room, named after the mini-app, on App 1.
  - With no Plex UM in the project, the review named the app and room. Added in
    Composer before the run, it went straight through. Added after the first
    stop, the run resumed with it on App 2.
  - With Use HA Custom App chosen for Plex, the migration added a Custom App
    named Plex on App 2.
  - In each run, selecting each app in the room opened it on HA Media Apps (Last
    App changed to it), and the legacy mini-apps took old drivers' names. Once
    the player and both mini-apps were deleted in Composer, Check removal listed
    them as removed, under the names Composer showed. In the first run it had
    listed them as ready to remove before that.
  - A batch whose mini-apps had no connected replacement stayed blocked, player
    included, naming the App input to connect.

## 9. Remove the Custom App

The suite carries no app driver of its own (2026-12-05): every app is Control4's
Universal Minidriver, and an app the project lacks is added in Composer.

- [x] 9.1 Delete `drivers/app-custom`, its icons and lock entry, and
  `src/ha/media-app.lua`. `tools/media_apps.py` generates only the catalog and
  the tiles; `media-app-packages.lua` lists only HA Media Apps; the embedded
  drivers and provenance follow.
- [x] 9.2 Device Setup offers only the project's mini-apps and says when it has
  none; Select all ticks every app. Drop the Custom App's variables and status
  request from the topology.
- [x] 9.3 The migration has one path for an app with no UM in the project: add
  it in Composer. Drop the Custom App choice from the review, the page and the
  saved record. Name the UM by the catalog's name when the catalog knows it.
- [x] 9.4 Give the catalog names an app has only on one platform, and match an
  Apple TV launcher's "TV" mini-app to Control4's Apple TV UM, never a TV input
  named TV on another player.
- [x] 9.5 Tests, docs, parity rows, CHANGELOG and this change's proposal, design
  and spec deltas.
- [x] 9.6 Lab: update the test controller's suite and migrate a legacy Apple TV
  launcher with an Apple TV+ mini-app; the review names Control4's Apple TV
  Universal Minidriver and offers no Custom App.

  Result (2026-12-06, on a Control4 controller): a legacy Apple TV player's
  Apple TV+ mini-app, which opens the source Home Assistant lists as "TV", was
  replaced with Control4's Apple TV Universal Minidriver (`um_Apple_TV.c4z`)
  connected to an App input on HA Media Apps (readback: `GetBindingsByDevice`).
  No legacy player or mini-app remained, and the review offered no Custom App,
  which the suite no longer carries (9.1).

## Workflow follow-up

- Archive `expand-ha-driver-families` before archiving this change, so the
  `native-media` requirements this delta modifies exist in the main spec.
- Run audit-code on the diff before each commit; commit, push and open a PR only
  when asked.
