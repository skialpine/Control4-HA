<img alt="Home Assistant for Control4" src="./images/header.png" width="500"/>

______________________________________________________________________

# <span style="color:#109EFF">Overview</span>

> DISCLAIMER: This software is neither affiliated with nor endorsed by either
> Control4 or Home Assistant.

> [!IMPORTANT]
> This project is in beta. Its drivers pass lab testing on Control4 controllers,
> but few real projects run them yet. Two kinds of release are published:
>
> - **Stable releases** are the ones to run. GitHub marks the newest one
>   **Latest**, and the drivers' default **Production** update channel installs
>   only these.
> - **Prereleases** are previews for testing. Choose the **Prerelease** update
>   channel only if you want to help test them.

Bring the devices you already run in
[Home Assistant](https://www.home-assistant.io) into Control4. One driver, **HA
Extend Connector**, connects to your Home Assistant server on the local network.
Its **Quick Setup** finds your Home Assistant devices and adds a Control4 driver
for each one you choose, in the room you pick: lights, switches, sensors,
thermostats, humidifiers, fans, blinds, garage doors, locks, alarm panels, media
players with their streaming apps, events and selects. Each driver shows its
device's state in Control4 apps and touchscreens, and sends Control4's commands
to Home Assistant.

Projects that already use the BP Home Assistant drivers update in place. The BP
Switch and the older Home Assistant driver suite move through a guided migration
in Quick Setup that keeps rooms and connections and checks the Programming you
move in Composer.

If these drivers help you, you can support the project:

[![Buy me a coffee](https://img.buymeacoffee.com/button-api/?text=Buy%20me%20a%20coffee&emoji=&slug=Jeff.Heller&button_colour=FFDD00&font_colour=000000&font_family=Cookie&outline_colour=000000&coffee_colour=ffffff)](https://buymeacoffee.com/jeff.heller)

# <span style="color:#109EFF">Index</span>

<div style="font-size: small">

- [System Requirements](#system-requirements)
- [Features](#features)
- [Compatibility](#compatibility)
  - [Supported Devices](#supported-devices)
  - [Moving from Older Drivers](#moving-from-older-drivers)
- [Installer Setup](#installer-setup)
  - [Driver Installation](#driver-installation)
  - [Driver Setup](#driver-setup)
    - [Driver Properties](#driver-properties)
      - [Connection Settings](#connection-settings)
      - [Update Settings](#update-settings)
      - [Notification Settings](#notification-settings)
      - [Diagnostic Settings](#diagnostic-settings)
    - [Driver Actions](#driver-actions)
  - [Programming Reference](#programming-reference)
  - [Connections](#connections)
  - [Updating the Drivers](#updating-the-drivers)
- [Documentation](#documentation)
- [Support](#support)
- [Changelog](#changelog)

</div>

# <span style="color:#109EFF">System Requirements</span>

- Control4 OS 3.3.0 or later, and Composer Pro to set up the project
- A current Home Assistant release that the Control4 controller can reach by
  host name or IPv4 address, over HTTP or HTTPS (tested with Home Assistant
  2026.12.0)
- A Home Assistant administrator account, to create a long-lived access token
- Optional: the
  [HA Gesture Bridge](https://github.com/skialpine/HA-Gesture-Bridge)
  integration in Home Assistant, for wall switches, dimmers and remotes with
  button presses and indicators (tested with HA Gesture Bridge 0.1.4). If Quick
  Setup or Device Setup asks you to update the driver and HA Gesture Bridge to
  compatible versions, install the HA Gesture Bridge release listed here
- Optional: [Lock Code Manager](https://github.com/raman325/lock_code_manager)
  from the Home Assistant marketplace, for lock users and their codes under
  Manage Lock

# <span style="color:#109EFF">Features</span>

- Local connection to Home Assistant, with no cloud service in between
- One package to install: HA Extend Connector carries every other driver and
  adds each one as you need it
- Quick Setup finds your Home Assistant devices and suggests the Control4 room
  whose name matches each device's Home Assistant area
- Native Control4 devices: lights, thermostats, blinds, locks, security panels,
  fans and media players behave like any other Control4 device in scenes,
  keypads and Programming
- Live state from Home Assistant, shown in Control4 apps as it changes
- Streaming apps in the room, such as Netflix and YouTube, through Control4's
  Universal Minidrivers, opened on a Home Assistant media player
- Push and email notifications for binary sensors, alarm panels and the
  connection
- In-place updates for the BP drivers, and guided migration for the BP Switch
  and the older suite, keeping rooms and connections and checking the
  Programming you move
- Driver updates from GitHub, by hand or automatically, with every driver
  updated together

# <span style="color:#109EFF">Compatibility</span>

## Supported Devices

<div style="font-size: small">

| Home Assistant device                  | Home Assistant domain    | Control4 driver        | In Control4                                                      |
| -------------------------------------- | ------------------------ | ---------------------- | ---------------------------------------------------------------- |
| Light                                  | `light`                  | Home Assistant Light   | A light with on/off, level and, where reported, color and white  |
| Switch, outlet or on/off equipment     | `switch`, on/off `light` | Home Assistant Switch  | An on/off button and relay, with Turn On, Turn Off and Toggle    |
| Switch that works as a relay           | `switch`                 | HA Relay               | A relay for another driver, with no button in the app            |
| Door, window, motion or other sensor   | `binary_sensor`          | HA Binary Sensor       | A contact or motion sensor, with optional notifications          |
| Temperature, humidity or other reading | `sensor`                 | HA Generic Sensor      | A reading with its unit, and variables for Programming           |
| Thermostat                             | `climate`                | HA Thermostat          | A thermostat with modes, setpoints, presets, schedules and holds |
| Humidifier or dehumidifier             | `humidifier`             | HA Humidifier          | A humidity control with its modes and target                     |
| Fan                                    | `fan`                    | HA Fan (1 to 9 speeds) | A fan with on/off and its speeds                                 |
| Blind, shade or cover                  | `cover`                  | HA Blinds              | A blind with open, close, level and, where reported, tilt        |
| Garage door                            | `cover` (garage)         | HA Garage Door         | Relay and contact connections for a garage door controller       |
| Lock                                   | `lock`                   | HA Lock                | A lock with lock, unlock and jam reporting                       |
| Alarm panel                            | `alarm_control_panel`    | HA Alarm Panel         | A security panel and partition, with its arm modes and codes     |
| Media player                           | `media_player`           | HA Media Player        | A media source with transport controls, volume and Now Playing   |
| Streaming apps on a media player       | `media_player`           | HA Media Apps          | Control4's Universal Minidrivers for Netflix, YouTube and others |
| Event, such as a button or doorbell    | `event`                  | HA Event               | Programming events for each press or ring                        |
| Choice list, such as a mode            | `select`                 | HA Select              | The current option, and a command to choose another              |

</div>

Other Home Assistant entity types, such as cameras, vacuums, valves, water
heaters and sirens, have no driver yet. A driver offers only what Home Assistant
reports its device can do: a light without color shows no color controls, for
one.

## Moving from Older Drivers

Each older Home Assistant driver either updates in place or moves with a guided
migration in **Quick Setup**. Save a project backup and keep the original driver
files first. A driver that replaces a BP driver keeps the BP name in Composer,
so a project updated in place looks the same.

<div style="font-size: small">

| Older driver                                                                                                                                    | How it moves                                                                                                                                                                                      |
| ----------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| BP Coordinator, Light, Binary Sensor, Generic Sensor, Thermostat, Fan (every speed count), Blinds, Garage Door, Lock, Alarm Panel, Media Player | Update in place: import HA Extend Connector from a release                                                                                                                                        |
| BP Switch                                                                                                                                       | Guided migration in Quick Setup                                                                                                                                                                   |
| Older suite Light, Switch, Sensor, Binary Sensor, Blind, 2 to 6 speed Fans, Humidifier, Lock, Climate, Event, Select                            | Guided migration in Quick Setup. A Blind on a garage door moves to Garage Door                                                                                                                    |
| Older suite Apple TV and Android TV media players                                                                                               | Guided migration in Quick Setup. A Media Player and HA Media Apps take the player's place, as the room's player or beside another player, and Control4's Universal Minidrivers replace their apps |
| Older suite Alarm                                                                                                                               | Guided migration in Quick Setup. Migrate its zone binary sensors first                                                                                                                            |

</div>

A driver updated in place keeps its room, connections, Programming and selected
device. A guided migration creates the new driver in the same room and moves the
device and connections. You move the listed Programming to the new driver in
Composer, such as copying each listed event's script, and Quick Setup checks
your changes (**Check Composer changes**) before moving control. Test the result
before you remove the original in Composer.

# <span style="color:#109EFF">Installer Setup</span>

## Driver Installation

> [!NOTE]
> Install the latest stable release. Prereleases are previews for testing. Read
> the release notes before changing an existing project, and keep a project
> backup.

1. Download `HA.Coordinator.c4z` from the latest stable
   [release](https://github.com/skialpine/Control4-HA/releases/latest). It
   carries every other driver in the suite.

1. In Home Assistant, check that each device you plan to use works, give it a
   name you will recognize, and set its area. A device whose area matches a
   Control4 room is suggested for that room.

1. In Home Assistant, open your profile and select **Security**. Under
   **Long-lived access tokens**, create a token named **Control4** and copy it.
   Keep it private: it gives full access to your Home Assistant.

1. In Composer Pro, save a project backup, then
   [install](https://docs.control4.com/help/c4/software/cpro/dealer-composer-help/content/composerpro_userguide/adding_drivers_manually.htm)
   `HA.Coordinator.c4z` and add **HA Extend Connector** to the project. Add no
   other suite driver: Quick Setup adds them for you.

1. Enter the [Connection Settings](#connection-settings): **HA Host**, **HA
   Protocol**, and the token in **HA Token**.

1. When [Driver Status](#driver-status-read-only) says **Connected to Home
   Assistant**, open the **Quick Setup** tab. Choose a type of device, select
   the devices you want, check each one's Control4 name and room, and confirm.

1. Open each new driver's **Device Setup** tab to check that it shows the device
   you chose, then control it from a Control4 app.

The Quick Start manual in each [release](#documentation) walks through these
steps in more detail.

## Driver Setup

This section covers **HA Extend Connector**. Each driver that Quick Setup adds
has its own documentation, in Composer and in the
[Installation Manual](#documentation).

### Driver Properties

#### Connection Settings

##### Driver Status (read-only)

What the connection is doing, or what to check when it can't connect, such as
`Connected to Home Assistant`.

##### HA Host

The host name or IPv4 address of Home Assistant. Use the address Home Assistant
answers at itself, not one that redirects to it.

##### HA Protocol \[ **_HTTP_** | HTTPS \]

How to connect. Use HTTPS when possible, and HTTP only on a trusted network.

##### HA Port

The port Home Assistant answers on. Leave it blank to have the driver check the
common ports; it fills in the port when exactly one of them answers.

##### HA Token

The Home Assistant long-lived access token. If Home Assistant rejects it, the
driver stops trying until you enter a new one.

##### CA Certificate

For HTTPS with your own certificate authority, paste the authority's
certificate, including its BEGIN and END lines. It survives driver updates. **CA
Certificate Path** names a file on the controller instead; a pasted certificate
is used first.

##### Client Certificate and Client Private Key

When Home Assistant requires a client certificate, paste the certificate and its
unencrypted private key. The driver keeps both, the key encrypted, and they
survive driver updates. **Certificate Path** and **Private Key Path** name files
on the controller instead.

##### HA Version (read-only)

The version Home Assistant reports.

##### Status (read-only)

The connection's state, such as `Connected`, `Connecting...`,
`Waiting to retry connection...` or `Disconnected`.

#### Update Settings

##### Driver Version (read-only)

The installed release.

##### Automatic Updates \[ Off | **_On_** \]

When on, the driver checks for a newer release every 30 minutes and installs it.

##### Update Channel \[ **_Production_** | Prerelease \]

Which releases an update considers: stable releases, or previews too.

#### Notification Settings

##### Notify when disconnected \[ **_Off_** | Push | Email | Push and email \]

##### Notify when reconnected \[ **_Off_** | Push | Email | Push and email \]

Be told when the connection to Home Assistant is lost and when it comes back.
The first connection after the driver starts is not announced. Notifications go
through the project's Push Notification and Email Notification agents, need no
Programming, and need a 4Sight or Connect subscription to be delivered.

##### Notification email

The address email notifications go to.

##### Notification status (read-only)

Whether the chosen notifications can be delivered, or what to fix.

#### Diagnostic Settings

##### Log Level \[ 0 - Fatal | 1 - Error | 2 - Warning | **_3 - Info_** | 4 - Debug | 5 - Trace | 6 - Ultra \]

How much the driver logs. Choose **5 - Trace** for detailed diagnostics. **6 -
Ultra** with Print also prints whole Home Assistant requests and messages, the
access token included; use it only to troubleshoot, then turn it back down.

##### Log Mode \[ **_Off_** | Print | Log | Print and Log \]

Where logs go: **Print** for the Lua tab, **Log** for the controller log.
Logging turns off after three hours. Below **6 - Ultra**, logs never include the
access token or the contents of Home Assistant messages.

##### Latency Diagnostics \[ **_Off_** | On \]

Collects the timing measurements that **Print timing summary to Lua** reports.

##### Last action (read-only)

Whether the last action or Programming request was sent, and what to check if it
failed.

### Driver Actions

##### Update Drivers

Installs the newest release from the chosen [Update Channel](#update-settings)
now. Set **Log Mode** to **Print** to see the result in the **Lua** tab.

##### Connect to Home Assistant, Disconnect from Home Assistant

Opens or closes the connection.

##### Retry linked device connections

Asks every linked driver to check its connection again.

##### Run a Home Assistant service

Runs a Home Assistant action now, with the same fields as the
[Call Service](#call-service) command, so you can try it before writing
Programming. It operates the device.

##### Print connection diagnostics to Lua, Print linked Home Assistant IDs to Lua, Print Home Assistant services to Lua, Print timing summary to Lua, Reset Timing Samples

Write a report to the **Lua** tab: the connection's state, the Home Assistant
IDs linked drivers use, every action Home Assistant offers with its fields, or
the timing measurements. **Reset Timing Samples** clears the measurements.

## Programming Reference

### Events

- **Home Assistant Connected**
- **Home Assistant Disconnected**

### Commands

##### Call Service

Runs a Home Assistant action. Enter the action in **Service**, such as
`light.turn_on`, the device's Home Assistant ID in **Entity ID**, and its data
as JSON in **Data**, such as `{"brightness_pct":50}`. Use `${VAR1}` to `${VAR3}`
in Data to insert Control4 variables. Leave Entity ID or Data blank when the
action does not need it. If the action fails, **Last action** says what to
check.

##### RetrySelected

Retries the connections of the devices linked to Home Assistant, as the **Retry
linked device connections** action does.

##### PrintTiming

Prints the timing summary to the **Lua** tab and the **Latency Report**
variable.

##### ResetTiming

Clears the timing measurements.

### Variables

- **Latency Report**: the last timing summary, written by **Print timing summary
  to Lua**.

## Connections

##### HA Suite Coordinator

The output every suite driver connects to. Quick Setup and each driver's
**Device Setup** make this connection; you don't wire it by hand.

## Updating the Drivers

**Automatic Updates** installs each new release, or run **Update Drivers**. An
update downloads every driver it needs before replacing any, and updates HA
Extend Connector last. Releases up to 2026120701 cannot update themselves:
update them by hand once by importing HA Extend Connector from the new release.
It carries every driver of the release and updates each one in place when it
loads. Update by hand also when a certificate file is kept in the driver's
folder.

# <span style="color:#109EFF">Documentation</span>

Each [release](https://github.com/skialpine/Control4-HA/releases) attaches two
manuals as PDFs:

- **Quick Start**: from a fresh install to a first working device.
- **Installation Manual**: every driver, moving from older drivers, updates and
  troubleshooting.

Each driver's documentation is also in Composer, on its **Documentation** tab:
[HA Extend Connector](drivers/coordinator/www/documentation/index.md),
[Light](drivers/light/www/documentation/index.md),
[Switch](drivers/switch/www/documentation/index.md),
[Relay](drivers/relay/www/documentation/index.md),
[Binary Sensor](drivers/binary-sensor/www/documentation/index.md),
[Sensor](drivers/sensor/www/documentation/index.md),
[Thermostat](drivers/climate/www/documentation/index.md),
[Humidifier](drivers/humidifier/www/documentation/index.md),
[Fan](drivers/fan/www/documentation/index.md),
[Blinds](drivers/blinds/www/documentation/index.md),
[Garage Door](drivers/garage/www/documentation/index.md),
[Lock](drivers/lock/www/documentation/index.md),
[Alarm Panel](drivers/alarm/www/documentation/index.md),
[Media Player](drivers/media-player/www/documentation/index.md),
[Media Apps](drivers/media-apps/www/documentation/index.md),
[Event](drivers/event/www/documentation/index.md) and
[Select](drivers/select/www/documentation/index.md).

For contributors: [release readiness](documentation/release-readiness.md) and
[source provenance](documentation/provenance.md).

# <span style="color:#109EFF">Support</span>

If you have questions or issues integrating these drivers with Control4 or Home
Assistant, file an issue on GitHub:

https://github.com/skialpine/Control4-HA/issues/new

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
- An older Chowmain fan for a fan that oscillates can be migrated. Its unused
  Oscillation connection used to stop the migration with "a connection Quick
  Setup does not recognize".
- Migrating an older Chowmain Climate moves its thermostat's room temperature
  connections to the new thermostat, and an older Chowmain Humidifier moves its
  room temperature control. The migration used to stop and ask for a review of
  them in Composer. The new Humidifier reports no temperature, so the room's
  temperature link stays with the old driver and goes when you remove it.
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
- When an old Chowmain mini-app is connected to an App input of HA Media Apps,
  the migration's result now says so instead of reporting the input as
  unconnected.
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
