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

- New drivers: HA Event, HA Select and HA Humidifier. The HA Thermostat can also
  show a linked Home Assistant humidifier's controls.
- Push and email notifications from the Binary Sensor, Alarm Panel and
  Coordinator, set up in Properties with no Programming.
- Media Apps: add streaming apps such as Netflix, Disney+ and YouTube to a room
  from the Media Player's Device Setup, and open them on the player.
- Media Player shows Home Assistant's artwork on Now Playing, and offers the
  older Android TV driver's button and Room Off choices.
- Light keypad links for white temperature and hue, and the older sensor
  driver's Programming variables on every Generic Sensor.
- Coordinator actions to list Home Assistant's services and run one.
- A Quick Start and an Installation Manual, as PDFs with every release.

### Changed

- Guided migration now covers the older Binary Sensor, Lock, Climate, Event,
  Select, Humidifier and garage door Blind drivers, with their Programming and
  connections. The BP Garage Door updates in place.

### Fixed

- A device says why it declined a command, and shows "unavailable" rather than
  "disconnected" when Home Assistant reports it so.
- The Thermostat keeps its reading through a driver reload, and changing
  connection 1 on a Climate, Binary Sensor or Garage Door no longer resets its
  setup.

### Removed

- The Generic Sensor's Poll Timer: Home Assistant already sends every change.
