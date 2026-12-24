# Home Assistant for Control4: Installation Manual

<!-- #version -->

This manual is for the installer who adds the Home Assistant drivers to a
Control4 project, moves a project from older Home Assistant drivers, and keeps
the drivers current. Each driver chapter is the same text the driver shows in
Composer's Documentation tab. For a first device in a few steps, read the Quick
Start from the same release.

<!-- #contents -->

## About the suite

One package, `HA.Coordinator.c4z`, installs the suite. Add **Home Assistant
Connection** to the project. It connects to Home Assistant, and its **Quick
Setup** adds a driver for each Home Assistant device you choose. Each driver
shows its device's state in Control4 and sends Control4's commands to Home
Assistant.

| Home Assistant device                  | Chapter                      | Shown in Composer as   |
| -------------------------------------- | ---------------------------- | ---------------------- |
| Light                                  | Home Assistant Light         | Home Assistant Light   |
| Switch, outlet or on/off equipment     | Home Assistant Switch        | Home Assistant Switch  |
| Switch that works as a relay           | Home Assistant Relay         | HA Relay               |
| Door, window, motion or other sensor   | Home Assistant Binary Sensor | HA Binary Sensor       |
| Temperature, humidity or other reading | Home Assistant Sensor        | HA Generic Sensor      |
| Thermostat                             | Home Assistant Thermostat    | HA Thermostat          |
| Humidifier or dehumidifier             | Home Assistant Humidifier    | HA Humidifier          |
| Fan                                    | Home Assistant Fan           | HA Fan (1 to 9 speeds) |
| Blind, shade or cover                  | Home Assistant Blinds        | HA Blinds              |
| Garage door                            | Home Assistant Garage Door   | HA Garage Door         |
| Lock                                   | Home Assistant Lock          | HA Lock                |
| Alarm panel                            | Home Assistant Alarm Panel   | HA Alarm Panel         |
| Media player                           | Home Assistant Media Player  | HA Media Player        |
| Streaming apps on a media player       | Home Assistant Media Apps    | HA Media Apps          |
| Event, such as a button or doorbell    | Home Assistant Event         | HA Event               |
| Choice list, such as a mode            | Home Assistant Select        | HA Select              |

A driver that replaces a BP driver keeps the BP name in Composer, so a project
updated in place looks the same.

<!-- #chapter documentation/installation.md -->

<!-- #chapter drivers/coordinator/www/documentation/index.md -->

<!-- #chapter documentation/device-setup.md -->

<!-- #chapter documentation/notifications.md -->

<!-- #chapter documentation/connected-control4-lighting.md -->

<!-- #chapter drivers/light/www/documentation/index.md -->

<!-- #chapter drivers/switch/www/documentation/index.md -->

<!-- #chapter drivers/relay/www/documentation/index.md -->

<!-- #chapter drivers/binary-sensor/www/documentation/index.md -->

<!-- #chapter drivers/sensor/www/documentation/index.md -->

<!-- #chapter drivers/climate/www/documentation/index.md -->

<!-- #chapter drivers/humidifier/www/documentation/index.md -->

<!-- #chapter drivers/fan/www/documentation/index.md -->

<!-- #chapter drivers/blinds/www/documentation/index.md -->

<!-- #chapter drivers/garage/www/documentation/index.md -->

<!-- #chapter drivers/lock/www/documentation/index.md -->

<!-- #chapter drivers/alarm/www/documentation/index.md -->

<!-- #chapter drivers/media-player/www/documentation/index.md -->

<!-- #chapter drivers/media-apps/www/documentation/index.md -->

<!-- #chapter drivers/event/www/documentation/index.md -->

<!-- #chapter drivers/select/www/documentation/index.md -->

## Moving from older drivers

Save a project backup and keep the original driver files before you change a
project. Each older Home Assistant driver either updates in place or moves with
a guided migration in **Quick Setup**:

| Older driver                                                                                                                                       | How it moves                                                                                                                                                                                      |
| -------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| BP Coordinator, Light, Binary Sensor, Generic Sensor, Thermostat, Fan (every speed count), Blinds, Garage Door, Lock, Alarm Panel and Media Player | Update in place: import Home Assistant Connection from this release                                                                                                                               |
| BP Switch                                                                                                                                          | Guided migration in Quick Setup, since it gains an app control the original lacked                                                                                                                |
| Older suite Light, Switch, Sensor, Binary Sensor, Blind, 2 to 6 speed Fans, Humidifier, Lock, Climate, Event and Select                            | Guided migration in Quick Setup. A Blind on a garage door moves to Garage Door                                                                                                                    |
| Older suite Apple TV and Android TV media players                                                                                                  | Guided migration in Quick Setup. A Media Player and HA Media Apps take the player's place, as the room's player or beside another player, and Control4's Universal Minidrivers replace their apps |
| Older suite Alarm                                                                                                                                  | Guided migration in Quick Setup. Migrate its zone binary sensors first                                                                                                                            |

**Drivers that only a migration replaces.** A BP Switch and every older suite
driver do not update in place, and importing this release's packages leaves them
as they are. Each keeps working as it does today until you migrate it, so you
can update the suite now and migrate them when you are ready. Only a migration
gives them the suite's features and fixes.

**Updating in place.** The existing driver keeps its room, connections,
Programming and selected device. Chapters whose driver keeps more than that,
such as saved codes or speeds, have an **Updating a BP** section. Import Home
Assistant Connection first: it carries every driver of the release and updates
each one in place when it loads. Then check each driver's **Device Setup** tab.

**Guided migration.** Open **Quick Setup** on Home Assistant Connection.
**Migrate older drivers** lists every driver to move. It creates the new driver
in the same room and moves its device and connections. You move the listed
Programming to the new driver in Composer, such as copying each listed event's
script, and Quick Setup checks your changes (**Check Composer changes**) before
moving control. A legacy Apple TV or Android TV player's mini-apps are replaced
by Control4's Universal Minidrivers for their apps; add any the project lacks in
Composer. Test the result, then choose **Remove old drivers** to remove the
originals Quick Setup checks as ready. See **Migrate older drivers** in the Home
Assistant Connection chapter and **Replace a legacy Home Assistant driver** in
the Device Setup chapter.

After moving a driver, send a safe command from a Control4 app, check that its
state is shown, and run one program that uses it. Keep the backup until every
moved driver passes these checks.

<!-- #chapter documentation/updates.md -->

## Troubleshooting

Start with **Find where setup stopped** in the installation chapter, and **When
setup needs attention** in the Device Setup chapter. Then:

- **One driver**: open its **Device Setup** tab. Its status says what is wrong
  and what to do. **Last Command Result** in Programming says why its last
  command did not work.
- **Every driver**: check **Driver Status** on Home Assistant Connection. A
  stopped connection stops every driver.
- **More detail**: set **Log Level** to **4 - Debug**, or **5 - Trace** for the
  connection, and **Log Mode** to **Print** to read the **Lua** tab. Logging
  turns itself off after three hours. Below **6 - Ultra**, logs never include
  access tokens or the contents of Home Assistant messages.

When you ask for help, note the release revision, your Home Assistant version,
the driver and the exact status it showed. Leave out tokens, certificate keys
and private names.
