# <span style="color:#109EFF">Changelog</span>

<!--
Template for a new release entry (copy below the heading, fill in, uncomment):

## v[Version] - YYYY-MM-DD

### Added
- Added

### Fixed
- Fixed

### Changed
- Changed

### Removed
- Removed
-->

## Unreleased

### Added

- Added the HA Lock events **Online**, **Offline**, **Low battery**, **Command
  confirmed** and **Command failed**, alongside the Lock's own **Locked** and
  **Unlocked** events.

### Changed

- Renamed the project on GitHub from Control4-HA to Control4-Extend-HA. Old
  links and automatic updates keep working, and the drivers keep their names.
  The ZIP on a release is now `Control4-Extend-HA.zip`.
- **This breaks compatibility:** Changed HA Lock's Programming. Before updating,
  write down any actions that use these, then move them:
  - **Lock jammed** to the Lock's own **Fault** event.
  - **Code used** to the new event of the same name.
  - The condition **Lock is jammed** to **is jammed**.
  - The variable **Battery Level** to **BATTERY_PERCENT**.
- Changed the names of three HA Lock properties to **Lock State**, **Battery**
  and **User Codes**.
- Changed HA Lock to confirm a lock or unlock from Control4 once the lock gets
  there. **Command Outcome** shows the result.
- Changed HA Lock's Toggle to act on the state Control4 shows, so a second tap
  while the lock moves repeats the first.
- Changed HA Lock's History to name the user of a code that Home Assistant
  reports just after the lock changes.
- Changed HA Lock to refuse editing or deleting a user that changed or went away
  in Home Assistant after you opened **Users**. Open **Users** again first.

### Fixed

- Fixed HA Lock showing the last lock's state, battery, users or History after
  you choose a different Home Assistant lock.
- Fixed HA Lock putting back an old PIN when you saved a user whose PIN had
  changed in Home Assistant while **Users** was open.

## v2026122502 - 2026-12-25

### Changed

- Changed the release from pre-release to stable. The drivers have not changed
  since v2026122501.
- **This breaks compatibility** if you update from v2026121501. Before updating,
  write down the actions on these, then change them afterwards:
  - **Released** on an HA Light: a single tap no longer runs it. Move those
    actions to **Single Tap**. Device Setup does not list them.
  - Events such as **Top - 1 tap** on an HA Light no longer run. Move their
    actions to the matching button event. See v2026122401.
  - **Light became unavailable** is removed. See v2026122402.
  - Control4's own level for a blind that only opens and closes reads 2 when
    open, not 100. Use the driver's **Position** variable. See v2026122401.

## v2026122501 - 2026-12-25

### Changed

- Changed the documentation to be shorter, with setup steps first. The **HA
  Extend Quick Start** PDF now fits on two pages.
- Changed updates to need one file, HA Extend Connector's. It then updates the
  other drivers from the copies it carries. A later release will list only HA
  Extend Connector. A project on a release before this one must then load that
  one by hand once.

### Removed

- Removed the Installation Manual PDF. It repeated the drivers' own guides,
  which each release attaches as PDFs.

### Fixed

- Fixed a blank **Button Capabilities** on an HA Light whose device reports no
  button presses. It says "No button presses available" again.

## v2026122402 - 2026-12-24

### Changed

- Renamed Home Assistant Connection to **HA Extend Connector**. A copy already
  in a project keeps its name until you rename it in Composer.

### Removed

- **This breaks compatibility:** Removed **Light became unavailable** from HA
  Light, which now has only the light's own events. Before updating, write down
  any actions on it. An event that is no button press, such as **Scene ID**, is
  removed too. If it has actions, Device Setup lists it under **Programming to
  move**: add an HA Event device for it and move them there.

## v2026122401 - 2026-12-24

### Added

- Added HA Relay, for a Home Assistant switch that another Control4 driver
  operates as a relay, such as a heater timer or gate. It adds no button to the
  Control4 app. In Quick Setup, choose **Relay** instead of **Switch** for the
  device.

### Changed

- **This breaks compatibility:** HA Light now reports paddle presses only
  through the light's own button events, where Composer now offers **Single
  Tap**, **Double Tap** and **Triple Tap**. Events such as **Top - 1 tap** no
  longer run on a Light. Move their actions to the matching button event. Any
  that still have actions stay in Composer and name the event to use. This
  includes actions you moved to **Top - 1 tap** or **Bottom - 1 tap** for
  v2026122001. **Hold Repeat** has no matching event: **Pressed** runs once for
  each hold. HA Switch and extra buttons do not change. To choose when to
  update, first set **Automatic Updates** to **Off** on Home Assistant
  Connection. After updating, follow **Move button Programming after an update**
  in the HA Light guide.
- Changed HA Blinds to show each position a blind reports while it moves and,
  when Control4 moves it, the position it is going to. It showed only fully open
  or fully closed until the blind stopped. An unavailable blind now keeps its
  last position in Control4, and a blind controlled by tilt shows as a louver.
  **This breaks compatibility:** for a blind that only opens and closes,
  Control4's own level now reads 2 when fully open and 1 partway, not a
  percentage. In Programming, use the driver's **Position** variable, which
  still reads 100 when open.
- Changed HA Thermostat to report small changes from a remote temperature sensor
  at most every 5 minutes. A change of 0.25 °C or more still shows at once.

### Fixed

- Fixed HA Light showing a connected Control4 light as off for a few minutes
  after a controller restart. It now waits for the light to report.
- Fixed the LED of a keypad button connected to an HA Light. It now follows the
  light on and off.
- Fixed HA Thermostat's preset showing blank after a driver update until the
  preset changed.
- Fixed HA Blinds ignoring Control4's Open and Close commands. Up and Down
  already worked.

## v2026122001 - 2026-12-20

### Added

- Added **Show Only in This Room** to HA Thermostat to restrict visibility and
  room connections when an installer requests it.

### Changed

- Changed update checks to use both Control4-HA and Control4-Extend-HA during
  the repository rename.
- Changed the Coordinator to update active drivers at startup and prepare other
  packages when you add a device.
- Changed Quick Setup to let you replace a missing source while keeping the
  Control4 driver and its Programming.
- Changed Quick Setup to sort by room and name and include the original room in
  screen reader labels for matching names.
- Changed HA Light and Switch to list the same named button gestures.
- Changed HA Light to separate single taps from hold releases, so existing
  single-tap actions on release should move to **Top - 1 tap** or **Bottom - 1
  tap**.

### Fixed

- Fixed replacement remotes losing Programming or changing linked lights.
- Fixed Quick Setup changing visibility in unrelated rooms when adding devices.
- Fixed replacement choices for button remotes that control a separate light.
- Fixed dimming when a button is held during a fade or a ramp starts twice.
- Fixed Toggle switching a synchronized group of lights twice on one press.
- Fixed missing thermostat status after a driver update.
- Fixed remote temperature sensor selection and repeated scheduled presets.
- Fixed Quick Setup skipping the selected room and Navigator refresh when a new
  Light connected automatically.
- Fixed Quick Setup resetting room visibility when reconnecting an existing
  Light.
- Fixed the Coordinator connecting with a different file after a certificate or
  key failed to restore and added instructions for retrying restoration or
  removal.
- Fixed lost edits to unchanged lights and switches when refreshing a filtered
  list.
- Fixed cancellation of a source replacement when the connection drops before
  confirmation.
- Fixed duplicate HA Fan documentation so all speeds share one PDF.
- Fixed HA Light losing the selected color when dimming a color light.

## v2026121501 - 2026-12-15

### Fixed

- Home Assistant Connection logs an error, at Error, when handling a message
  from Home Assistant fails. Before, the message was dropped with nothing in the
  log.

## v2026121302 - 2026-12-13

### Fixed

- An HA Light keeps showing the white it was set to when its light works in
  mireds and Home Assistant reports a few Kelvin off, such as 6493 K for 6500 K.

## v2026121301 - 2026-12-13

### Fixed

- An HA Light with color temperature shows its white when Home Assistant moves
  it only a few Kelvin, such as from 3000 K to 2970 K.

## v2026121003 - 2026-12-10

### Changed

- The README says the project is in beta, and that stable releases are the ones
  to run while prereleases are previews for testing.

## v2026121002 - 2026-12-10

### Changed

- First stable release, with the same driver code as v2026121001. Drivers on the
  **Production** update channel install it.

## v2026121001 - 2026-12-10

### Changed

- The requirements now name the tested versions: Home Assistant 2026.12.0 and HA
  Gesture Bridge 0.1.4.
- To go back to an earlier release, the update instructions now say to turn off
  **Automatic Updates** first, so the next check doesn't reinstall the newer
  release.
- The setup skill covers every driver Quick Setup adds, not only the Light and
  Switch, and points to the Installation Manual's chapter for each driver.

## v2026120904 - 2026-12-09

### Fixed

- The Light's **State** and **Available** variables follow the light, as the
  Switch's do. They used to stay at Unknown and false, so Programming that read
  them never saw the light's state.

## v2026120903 - 2026-12-09

### Fixed

- When Quick Setup can't install a driver, it now says whether Home Assistant
  Connection doesn't include it (choose **Update Drivers** in its Actions) or
  the controller couldn't save it (its Lua output gives the reason). A migration
  that can't install or load a driver points to **Update Drivers** instead of
  importing the driver in Composer.
- A migration that stops just before moving control names what changed, such as
  the device being unavailable, a driver update or changed Programming, instead
  of "The project or Home Assistant target changed". One that keeps the original
  for review because of a saved setting names the setting and its value.
  **Continue** says when the drivers aren't all on the same version.
- Every Light offers the **ENTITY_ID** variable in Programming, not only one
  updated from a BP Light. Existing variables keep their numbers.
- Indicator colors chosen on the Light's setup page are kept after a restart.
- An invalid Fan **Speed thresholds** value now says in **Last Command Result**
  what it needs. The fan still uses even steps until it is fixed.

## v2026120902 - 2026-12-09

## v2026120901 - 2026-12-09

### Added

- **Remove old drivers** finishes a migration from Quick Setup. After **Check
  removal**, it removes the old drivers marked ready, a legacy player's retired
  mini-apps included, so you no longer delete each one in Composer. Quick Setup
  asks you to confirm, checks each driver again just before removing it, and
  keeps any driver that no longer passes. If it can't remove a driver, the row
  tells you to delete it in Composer.

### Fixed

- The Light's **Entity Selection** list shows each device by name and room
  instead of its Home Assistant ID. Choosing a device Home Assistant then
  refuses keeps showing the device the light still controls.
- A Switch command sent while the switch is unavailable, or before Home
  Assistant is connected, now says why in **Last Command Result**, as the other
  drivers do. It used to leave the previous result in place.
- A Coordinator connected to Home Assistant over HTTP signs in at once. It used
  to miss Home Assistant's first message on almost every connection, so each
  reconnect took minutes and some never signed in. HTTPS was not affected.
- A thermostat with Scheduling Enabled off no longer applies a scheduled preset,
  and turning scheduling off releases an Until Next hold.
- Guided migration of an earlier HA Switch finishes again. It had stopped before
  moving control with "The old driver remains in place", because it counted the
  old switch's own Home Assistant connection as a connection left behind.
- An older legacy fan for a fan that oscillates can be migrated. Its unused
  Oscillation connection used to stop the migration with "a connection Quick
  Setup does not recognize".
- Migrating a legacy Climate moves its thermostat's room temperature connections
  to the new thermostat, and a legacy Humidifier moves its room temperature
  control. The migration used to stop and ask for a review of them in Composer.
  The new Humidifier reports no temperature, so the room's temperature link
  stays with the old driver and goes when you remove it.
- Quick Setup no longer offers to migrate an older driver with a connection it
  cannot move. It says to remove that connection in Composer first. Such a
  migration used to start and then stop with no way to finish.
- Updating the Coordinator puts this release's copy of every driver it carries
  in the controller's driver store, including drivers no device uses yet. Those
  files used to stay at whichever release first put them there.
- When a migration step fails, Quick Setup says what failed instead of only "The
  old driver remains in place", and the Coordinator's log records it.
- An older driver you removed in Composer before its migration moved control no
  longer stops you from starting another migration.
- Quick Setup checks a moved Turn On, Turn Off or Toggle inside an If block or a
  loop, as it does at the top level of a Programming event.
- Migrating a color Light moves its Advanced Lighting scenes, whether a scene
  sets the light's color or leaves it alone, and after you restore a project
  backup. Such a scene used to stop the migration and ask you to move the light
  in Composer.

### Changed

- A BP Switch migrates in Quick Setup the same way as the older suite drivers,
  with one list, one review and one result. Its relay and its On, Off and Toggle
  button links move to the new Switch. Only the Coordinator the switch uses
  lists it, and a switch that controls a dimmable light finds it in the light
  list.
- Programming that Quick Setup can't check keeps the older driver in place until
  you change it. Quick Setup no longer asks you to confirm that you moved it.

## v2026120802 - 2026-12-08

### Fixed

- Quick Setup adds a device from the driver this Coordinator carries. A driver
  file no device used could stay at the earlier release after an update, and a
  device added from it ran that release until the next update.

## v2026120801 - 2026-12-08

### Added

- Thermostat: a preset can set a humidity target or humidity mode when the
  thermostat controls humidity, its own or a linked humidifier's.
- Fan: on/off and 2-speed packages, beside the 3-, 4-, 5-, 6- and 9-speed ones.
  Quick Setup picks the package with the speed count Home Assistant reports, or
  the on/off package for a fan without speed control.

### Changed

- Thermostat: a thermostat that can hold a Heat/Cool range has heat and cool
  setpoints in every mode, so a preset edited in any mode keeps both bounds.
  Home Assistant's single target is the heat setpoint in Heat, the cool setpoint
  in Cool, and both in another mode, such as Auto.

- Each release attaches `Control4-HA.zip` with every driver and PDF in place of
  `control4-ha-drivers.zip`.

- Every driver offers Log Level **6 - Ultra**, as the template does. With Print,
  Ultra prints whole Home Assistant requests and messages, the access token
  included. Lower levels never include them.

- Thermostat: with Hold Modes Enabled and Scheduling Enabled both False, the
  hold list offers Off as well as Permanent. Off means no hold; the next manual
  change sets Permanent again.

- Light: On with no On mode set in Control4 turns the light on at its Default On
  Brightness (100% unless changed), rather than leaving Home Assistant to
  restore its last brightness.

- Light: a dimmer whose Home Assistant light has no transitions fades over the
  Control4 rate in steps, up to four a second, rather than changing at once.

- Fan: each package has a fixed speed count and names, as the predecessor fan
  drivers did; Composer lists it as **HA Fan (N Speed)**. The default package
  has six speeds. A predecessor 2- to 6-speed fan migrates to the package with
  its count.

- Composer lists the device drivers under the categories Control4's own drivers
  use, such as Security, Sensors, Motorization, Comfort, Utility and
  Audio/Video, in place of Other, Fan and Experience Button.

### Removed

- Fan: the **Speeds** property. A fan changes speed count by changing to the
  package with that count.
- The `control4-ha-setup.zip` release download. Copy the setup skill from the
  repository at the release's tag instead.
- Light: in connected mode, Advanced Lighting Scenes and load groups no longer
  pass through the Light driver to its connected light or group. Add the
  connected light or group to the scene or load group instead. The app tile,
  programming commands and the paddles still control it.
- Light: the **App Control Link** connection. The app follows the Top, Bottom or
  Toggle Control Link, as before when no App Control Link was connected; choose
  one under **Light controlled by the app** when the paddles control different
  lights.

## v2026120705 - 2026-12-07

### Changed

- The drivers update through the driver template's GitHub updater, as Finite
  Labs' own drivers do. Home Assistant Connection has **Automatic Updates**, on
  by default for a new installation and checking every 30 minutes, **Update
  Channel** (Production or Prerelease) and an **Update Drivers** action, whose
  result shows in the Lua tab with **Log Mode** set to **Print**. Releases up to
  2026120701 can't update themselves to this one: import Home Assistant
  Connection from this release once, then check **Update Channel**, which starts
  at Production.

### Removed

- **Check for driver updates** and **Driver update status**: **Update Drivers**
  and the Lua tab take their place. Quick Setup and migration no longer wait for
  a saved update to finish.

## v2026120701 - 2026-12-07

### Changed

- Light and Switch **Device Setup** no longer offer **Review an older driver**:
  migrate an original switch with **Migrate older drivers** in Home Assistant
  Connection's **Quick Setup**.
- **Driver update status** calls the Coordinator Home Assistant Connection, its
  driver name, in both the installed versions and update progress.
- Device Setup accepts newer HA Gesture Bridge 1.x releases, which button
  delivery already accepted.
- Devices handle Home Assistant updates with less work on the controller: their
  connection to Home Assistant Connection is checked when a device is set up or
  rewired, not for every update. Original drivers sharing Home Assistant
  Connection also get their updates with less work.
- Quick Setup migrates an older-suite Apple TV or Android TV player that is the
  room's player, not only one that opens apps beside another player: HA Media
  Apps takes its video and room selection, the Media Player its room audio.
- The HA Media Apps guide gives the steps for a new room in each setup and the
  connections each ends with.
- The HA Media Apps and Media Player guides say to set Send Menu Tap on ON to
  False on Control4's Apple TV driver when it is the room's player: otherwise it
  taps Menu as the room switches to it and closes the app that just opened.
- Media Player's Latency Diagnostics report times how long Device Setup takes to
  list the project's apps.
- Home Assistant Connection shows a Home Assistant icon in Composer instead of
  the default driver icon.
- The Thermostat guide says that a driver update removes Programming that tests
  the thermostat's built-in variables directly, and how to write it so it is
  kept.

### Fixed

- Room volume up and down work on a Media Player whose Home Assistant player
  only reports a volume level, as Home Assistant steps its volume.
- **Check for driver updates** no longer fails with "Couldn't reach GitHub" once
  the release list grows past what one response can hold: it reads the list a
  few releases at a time, and a Production installation still finds the newest
  stable release behind many prereleases.
- An update that stops because the project's drivers or its saved files changed
  no longer blocks Quick Setup and later updates: **Driver update status** says
  which drivers were updated, and **Check for driver updates** starts it again.
- Quick Setup names an older Event, Select or Humidifier driver and what to
  review on it, instead of "review its undefined", explains every device marked
  Needs attention, and words each reason the same way everywhere.
- Blinds, Garage Door, Fan, Thermostat, Select and Media Player say why in Last
  Command Result when they can't take a command: an action, position, option,
  preset, speed or comfort setting the device doesn't offer, a Media Player app
  it can't open, or a button that needs **Remote Entity ID**. A Light linked to
  a Control4 light says whether each command reached it.
- A thermostat schedule preset whose temperature Home Assistant refuses now
  shows that refusal, and its fan and preset modes are not sent.
- A successful Call Service on Home Assistant Connection clears an earlier
  failure from **Last action**.
- When Quick Setup can't copy a button switch's Button behavior or LED Behavior,
  its row says why and which values to set in the new driver's Properties.
- Home Assistant Connection starts faster, holding the controller for less time:
  it reads each driver's model and version once while starting instead of many
  times.
- When a migration step can't check the project, the Coordinator's log now says
  why, not just the message on the migration page.
- A Blinds driver says why in Last Command Result when Programming asks for a
  position it can't take, instead of doing nothing without a word: the cover
  only opens and closes, Position control is set to Open and close, or the
  position is outside 0 to 100.

## v2026120601 - 2026-12-06

### Fixed

- **Check for driver updates** no longer stops partway when Director reloads a
  driver without confirming it; it checks that the new version is running and
  goes on.
- When a legacy mini-app is connected to an App input of HA Media Apps, the
  migration's result now says so instead of reporting the input as unconnected.
- Migrating an older suite Apple TV player finds Control4's Apple TV Universal
  Minidriver for its Apple TV+ mini-app, which Home Assistant lists as TV.
- A migration waiting for Universal Minidrivers to be added in Composer now
  continues after a driver update, instead of saying it could not be verified,
  and its message always lists only the apps still missing.
- The migration page lists only the apps still to add in Composer, in any room,
  and once the migration has connected them, the apps to test by the names rooms
  show. Old mini-app names appear only in the list of drivers to remove.
- Once **Check removal** finds every old driver removed, the migration is
  finished and cleared. Choosing **Done** no longer leads back to its results.

### Removed

- The HA Custom App driver. Every app is Control4's Universal Minidriver for it;
  when the project has none for an app, add it in Composer.

## v2026120502 - 2026-12-05

### Added

- HA Media Apps connects a Universal Minidriver you add to its room in Composer
  when it is the room's only device with App inputs; its new **Added App**
  property says what it connected, or why not.
- On an Android TV, a Universal Minidriver opens by its Android TV package even
  when Home Assistant doesn't list the app.

### Fixed

- A migration can add a project's first Media Player, or first driver of any
  kind; if a driver can't be installed, it names the file to import and changes
  nothing.
- Migrating an older suite Apple TV or Android TV player that only opens apps
  sets Room Player, and asks in the review when the room has several players.
- The Media Player that replaces such a player keeps the name rooms showed.

### Changed

- Streaming apps are Control4's Universal Minidrivers: the suite no longer
  carries its own twelve app drivers, and the Custom App remains for a service
  without one. The Media Player's Device Setup offers the apps already in the
  project.
- A migration of several drivers adds all the new drivers before it moves the
  first original; one that can't be added leaves its original as it was.
- Migrating an older suite Apple TV or Android TV player replaces its mini-apps
  with Control4's Universal Minidrivers already in the project, or asks you to
  add one, or to choose a Custom App; the old mini-apps are removed with it.

## v2026120501 - 2026-12-05

### Added

- Quick Setup can now migrate an older suite Apple TV or Android TV player that
  only opens apps. It becomes a Media Player with your remote and button
  settings, and HA Media Apps takes over its apps and room selection. When the
  room has one other player, it is set as Room Player.
- Quick Setup can now migrate an older suite Alarm to the Alarm Panel. Its
  security panel and partition keep their names and room connections, and its
  arm, delay, zone and notification settings carry over. Migrate its zone binary
  sensors first. Programming that arms or disarms it moves to the new partition.
  An alarm that checks its own PIN in Control4 waits until Home Assistant asks
  for the code and the PIN is cleared.

### Fixed

- After Home Assistant restarts, drivers go back to sharing Home Assistant
  updates instead of each keeping its own, so the Coordinator carries the same
  load as before the restart.
- An older suite sensor that shows a temperature or humidity reading can now be
  migrated, and a temperature or humidity connection on it moves to the new
  sensor. Before, it stopped every other older suite driver from migrating.
- One older suite driver no longer stops every other one from migrating. Quick
  Setup reads the Home Assistant device each one uses from its settings, so one
  with a connection it does not know, no device selected, or a Manual and an
  Automatic selection that differ holds back only a migration of the same
  device. If a driver's settings cannot be read at all, the migration names it
  instead of asking you to resolve a duplicate control.
- An older suite driver that uses a diagnostic, configuration or hidden entity
  in Home Assistant, such as a battery sensor, can now be migrated. Quick Setup
  still leaves those entities out of its list for adding new drivers.
- An older suite driver that cannot migrate yet says what to change: choose a
  device, re-enter one of two selections that differ, enable the device in Home
  Assistant, connect it to the Home Assistant Gateway, or check a connection
  Quick Setup does not recognize.

### Changed

- Each step of the migration in Quick Setup names the button to choose next, and
  the last step's button is now **Show old drivers to remove**.
- To update by hand, import Home Assistant Connection first: it carries every
  driver of the release and updates each one in place when it loads. The guides
  also say that a BP Switch and the older suite drivers keep working as they are
  until you migrate them.

## v2026120401 - 2026-12-04

### Added

- Media Apps beside Control4's own Apple TV or Android TV driver: set **Room
  Player** on HA Media Apps to that driver, and rooms open apps through Home
  Assistant while keeping Control4's driver as their player.
- Show current humidity in the Humidifier’s opening dial with a % Humidity
  label.

### Fixed

- In a project with more than one Home Assistant Connection, a device added from
  one connection's Quick Setup is set up on that connection, instead of left not
  set up when Control4 had connected it to another one.
- Stop automatic thermostat preset repeats when scheduling is disabled and keep
  editing a rejected preset from applying it. Clear withdrawn fan modes in
  Navigator, preserve exact setpoints on thermostats without a configured step,
  and continue to accept legacy humidity mode commands.
- HA Media Apps shows its Media Player as soon as Device Setup connects it,
  instead of "Not connected" until the controller restarts.
- Each Media App shows the player it is connected to as soon as Device Setup
  adds it, instead of "Not connected" until the controller restarts.
- With Passthrough Mode off, turning off a room that opened an app on HA Media
  Apps carries out the player's Room Off once, instead of twice, which on an
  Apple TV pressed Home twice and opened the app switcher.

## v2026120301 - 2026-12-03

### Added

- New drivers for Home Assistant alarm panels, binary sensors, blinds,
  thermostats, fans, garage doors, humidifiers, locks, media players, sensors,
  events and selects, each added from Quick Setup in the room you choose.
- Media Apps: add streaming apps such as Netflix, Disney+ and YouTube to a room
  from the Media Player's Device Setup, and open them on the player.
- BP drivers for these families update in place. Most drivers from the older
  Home Assistant suite move through a guided migration in Quick Setup that keeps
  rooms and connections; you move their Programming in Composer and Quick Setup
  checks it. Its alarm panel and Apple TV and Android TV players move in a later
  release.
- Push and email notifications from the Coordinator, Binary Sensor and Alarm
  Panel, set up in Properties.
- Light keypad links for white temperature and hue, and Coordinator actions to
  list Home Assistant's services and run one.
- A Quick Start and an Installation Manual, as PDFs with every release.
- Media Player browsing from the room: Browse, Favorites and Sources tabs with
  pictures, folders of any size, Play next and Add to queue, and search for
  players that can search, such as Music Assistant.
- A Music Assistant player's queue in Now Playing: the whole queue on Home
  Assistant 2026.12 and later, and choosing an item to play on 2027.1 and later.
- Lock History under Manage Lock (press and hold the lock): the lock's recent
  changes with who made them, and Control4's own lock history names who changed
  it.
- Lock Users under Manage Lock with Lock Code Manager from the Home Assistant
  marketplace, showing each user's current PIN, a **Code used** Programming
  event that names the user, and the reason for a refused user change in the
  lock's History.

### Fixed

- Device Setup no longer asks to reconnect to Home Assistant to check the
  indicator lights of a connected device that has no button reporting.

### Changed

- The Coordinator restores selected Home Assistant device states sooner after
  startup and reconnect.
- Configured Device Setup names sensors use schema 2 from the names-only Gesture
  Bridge catalog.
- Device Setup reopens unchanged lists faster and does fewer Home Assistant
  registry reads when the Gesture Bridge already identified a switch.
- The Media Player's outputs also connect to analog video and multi-channel
  audio inputs, as the older Apple TV and Android TV drivers did.
- A room can use the Media Player as its volume device, so room volume controls
  the player.
- An updated Media Player shows these new connections after the controller
  restarts.
- The Media Player's progress bar moves during playback, and a player that can
  seek gets skip back and skip forward buttons. When a room action fails, the
  touch screen says why.
- Media Player Programming chooses sources and sound modes from the player's
  lists, and adds Seek, Clear Playlist, Join and Unjoin.
- Now Playing shows a station's logo, or the Media Player's icon, when Home
  Assistant has no picture, instead of keeping the previous item's cover.
- Each driver says in Last Command Result why it declined a command.
- Every driver's Log Level offers 5 - Trace, which shows the commands it
  handles.

### Removed

- The BP Generic Sensor's Poll Timer: Home Assistant already sends every change.
