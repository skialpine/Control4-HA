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

| Home Assistant device                  | Driver in Composer                  |
| -------------------------------------- | ----------------------------------- |
| Light                                  | Home Assistant Light                |
| Switch, outlet or on/off equipment     | Home Assistant Switch               |
| Door, window, motion or other sensor   | HA Binary Sensor                    |
| Temperature, humidity or other reading | HA Generic Sensor                   |
| Thermostat                             | HA Thermostat                       |
| Humidifier or dehumidifier             | HA Humidifier                       |
| Fan                                    | HA Fan (2 to 9 speeds)              |
| Blind, shade or cover                  | HA Blinds                           |
| Garage door                            | Home Assistant Garage Door          |
| Lock                                   | HA Lock                             |
| Alarm panel                            | HA Alarm Panel                      |
| Media player                           | HA Media Player                     |
| Streaming apps on a media player       | HA Media Apps and one driver per app |
| Event, such as a button or doorbell    | HA Event                            |
| Choice list, such as a mode            | HA Select                           |

Drivers that replace a BP driver keep its name, so a project updated in place
looks the same in Composer.

<!-- #chapter documentation/installation.md -->

<!-- #chapter drivers/coordinator/www/documentation/index.md -->

<!-- #chapter documentation/device-setup.md -->

<!-- #chapter documentation/connected-control4-lighting.md -->

<!-- #chapter drivers/light/www/documentation/index.md -->

<!-- #chapter drivers/switch/www/documentation/index.md -->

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

<!-- #chapter drivers/app-custom/www/documentation/index.md -->

## Streaming app drivers

Each app below has its own driver with its logo. HA Media Apps adds them to a
room when you choose them in the Media Player's **Device Setup**, so you rarely
add one yourself. Selecting an app in the room opens it on the player. Use the
Custom App for a service not listed here.

Apple Music, Apple TV, Disney+, ESPN, HBO Max, Hulu, Netflix, Paramount+,
Peacock, Plex, Prime Video and YouTube.

<!-- #covers app-applemusic app-appletv app-disneyplus app-espn app-hbomax app-hulu app-netflix app-paramountplus app-peacock app-plex app-primevideo app-youtube -->

<!-- #chapter drivers/event/www/documentation/index.md -->

<!-- #chapter drivers/select/www/documentation/index.md -->

## Moving from older drivers

Save a project backup and keep the original driver files before you change a
project. There are two kinds of older Home Assistant drivers, and they move
differently.

**BP Home Assistant drivers.** These update in place: import the matching
package from this release, and the existing driver keeps its room,
connections, Programming and selected device. Chapters whose driver keeps more
than that, such as saved codes or speeds, have an **Updating a BP** section.
Update the Coordinator last, then check each driver's **Device Setup** tab.

A BP Switch and a BP Garage Door need a different kind of driver, so they move
with a guided migration instead: open **Quick Setup** on Home Assistant
Connection, where they are listed at the top. See **Migrate older switch
drivers** in the Home Assistant Connection chapter and the Garage Door chapter.

**The older Home Assistant driver suite.** These drivers are replaced, not
updated. Quick Setup moves each one's device, connections and Programming to a
new driver, and lets you check the result before the old driver is removed. See
**Replace a legacy Home Assistant driver** in the Device Setup chapter, and
**Move programming from other older drivers** in the Home Assistant Connection
chapter.

After moving a driver, send a safe command from a Control4 app, check that its
state is shown, and run one program that uses it. Keep the backup until every
moved driver passes these checks.

<!-- #chapter documentation/updates.md -->

## Troubleshooting

Start with **Find where setup stopped** in the installation chapter. Then:

- **One driver**: open its **Device Setup** tab. Its status says what is wrong
  and what to do. **Last Command Result** in Programming says why its last
  command did not work.
- **Every driver**: check **Driver Status** on Home Assistant Connection. A
  stopped connection stops every driver.
- **More detail**: set **Log Level** to **4 - Debug**, or **5 - Trace** for the
  connection, and **Log Mode** to **Print** to read the **Lua** tab. Logging
  turns itself off after three hours. Logs never include access tokens or the
  contents of Home Assistant messages.

When you ask for help, note the release revision, your Home Assistant version,
the driver and the exact status it showed. Leave out tokens, certificate keys
and private names.
