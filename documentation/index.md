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
[Home Assistant](https://www.home-assistant.io) into Control4. One driver,
**Home Assistant Connection**, connects to your Home Assistant server on the
local network. Its **Quick Setup** finds your Home Assistant devices and adds a
Control4 driver for each one you choose, in the room you pick: lights, switches,
sensors, thermostats, humidifiers, fans, blinds, garage doors, locks, alarm
panels, media players with their streaming apps, events and selects. Each driver
shows its device's state in Control4 apps and touchscreens, and sends Control4's
commands to Home Assistant.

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
- One package to install: Home Assistant Connection carries every other driver
  and adds each one as you need it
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
| BP Coordinator, Light, Binary Sensor, Generic Sensor, Thermostat, Fan (every speed count), Blinds, Garage Door, Lock, Alarm Panel, Media Player | Update in place: import Home Assistant Connection from a release                                                                                                                                  |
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
   `HA.Coordinator.c4z` and add **Home Assistant Connection** to the project.
   Add no other suite driver: Quick Setup adds them for you.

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

This section covers **Home Assistant Connection**. Each driver that Quick Setup
adds has its own documentation, in Composer and in the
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
update downloads every driver it needs before replacing any, and updates Home
Assistant Connection last. Releases up to 2026120701 cannot update themselves:
update them by hand once by importing Home Assistant Connection from the new
release. It carries every driver of the release and updates each one in place
when it loads. Update by hand also when a certificate file is kept in the
driver's folder.

# <span style="color:#109EFF">Documentation</span>

Each [release](https://github.com/skialpine/Control4-HA/releases) attaches two
manuals as PDFs:

- **Quick Start**: from a fresh install to a first working device.
- **Installation Manual**: every driver, moving from older drivers, updates and
  troubleshooting.

Each driver's documentation is also in Composer, on its **Documentation** tab:
[Home Assistant Connection](drivers/coordinator/www/documentation/index.md),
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

<!-- #embed-changelog -->
