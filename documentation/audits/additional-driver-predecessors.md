# Additional driver predecessor evidence

The original BP command harness passed 303 assertions across 11 families on the
candidate build. [Source pins](../../provenance/sources.json) identify each
original command source and its provenance. The task matrix uses those source
revisions. Published archive identities were checked separately through each
archive's embedded driver XML. A matching version or connection number alone
does not establish that an installed project survives an update.

All nine original families use Device Link 999. All expose Entity ID and the
`ENTITY_ID` variable. Other settings, bindings and Programming tasks are listed
where the XML or source establishes them. No additional events or conditions are
declared in the pinned XML for these nine. The contact, proxy and variable
surfaces supply their own Programming operations.

| Family and model  | Pinned source version | Published archive and embedded version                                     | Tasks to preserve                                                                                                                                                                                     |
| ----------------- | --------------------- | -------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| HA Alarm Panel    | 102                   | `HA.Alarm.Panel.c4z` 101                                                   | Arm, disarm and view status through the security panel and partition at 5001 and 5002. Select the partition for a room through 7002. Preserve supported modes and code behavior.                      |
| HA Binary Sensor  | 102                   | `HA.Binary.Sensor.c4z` 102                                                 | Retain the selected entity, contact output 1 and state changes seen by connected devices and Programming.                                                                                             |
| HA Blinds         | 102                   | `HA.Blinds.c4z` 102                                                        | Move, stop, set position or tilt where supported. Verify capability and level readback through blind 5001 and bindings 200–202.                                                                       |
| HA Fan            | 104                   | `HA.Fan.c4z` 102 and `HA.Fan.3-speed.c4z` through `HA.Fan.6-speed.c4z` 103 | Control power and distinguish speed variants through fan 5001 and button bindings 200–202. The pinned nine-speed source also needs archive-level qualification.                                       |
| HA Garage Door    | 101                   | `HA.Garage.Door.c4z` 101                                                   | Open or close through relay 1, preserve closed/open limit contacts 2–3 and bindings 200–202.                                                                                                          |
| HA Generic Sensor | 110                   | `HA.Generic.Sensor.c4z` 110                                                | Retain sensor type, unit fallback and refresh settings. Refresh manually, read value and last update, keep four existing state variables and temperature/humidity links 500/600.                      |
| HA Lock           | 102                   | `HA.Lock.c4z` 102                                                          | Lock, unlock and verify native lock status at 5001. Review configured code handling without copying a secret to migration evidence.                                                                   |
| HA Media Player   | 102                   | `HA.Media.Player.c4z` 102                                                  | Control playback and volume, read now-playing state and retain audio/video routing through 2001, 4001, 5001 and 7000.                                                                                 |
| HA Thermostat     | 108                   | `HA.Thermostat.c4z` 108                                                    | Preserve current temperature, mode and setpoints through thermostat 5001, temperature 1 and room selection 7000. Review schedule, hold, external mode settings and saved Set Comfort Setting scripts. |

The published Alarm Panel archive is one revision behind the harness. The
published Fan archives cover the default and three- through six-speed products.
The pinned Fan 104 source and nine-speed variant, and Alarm Panel 102, do not
have matching published archive evidence. By the maintainer's decision
(2026-12-06), their in-place updates rest on the package checks and the
controller runs of the archived Fan 102 and 103 and Alarm Panel 101 packages. A
provided archive for either would be rehearsed like the others.

Every BP family whose suite driver keeps the original proxy updates in place:
Binary Sensor, Generic Sensor, Thermostat, Fan (one package per original file
name), Blinds, Garage Door, Lock, Alarm Panel and Media Player keep their
original package and model, input 999, connection numbers and saved Programming
variables. Switch migrates because its suite driver needs a proxy the original
never had. Binary Sensor and Generic Sensor were the first in-place candidates
using their original package and model, input 999, sensor outputs and saved
Programming variables. Simulated startup and reload verify the retained variable
IDs, settings and selected target. Their native project update and saved
Programming readback are recorded in the lab table below. The remaining candidates need individual
retained-identity review or a verified replacement path. Thermostat now uses a
retained identity like the sensors.

### In-place updates on the lab controller

Each published BP package was installed, linked to the Coordinator and given a
saved entity, then updated by importing the suite package under the same file
name.

| Original                                            | Result after the update                                                                                                                                                                                                                                                                           |
| --------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Binary Sensor 102 | Same three devices, rooms and Device Link (2026-12-06). One kept its Contact Sensor output wired to a stock door contact; turning the Home Assistant sensor on and off opened and closed the door contact. Entity ID and ENTITY_ID (variable 1001) kept, all connected. |
| Generic Sensor 110 | Same two devices, rooms and Device Link (2026-12-06). One kept its Temperature Value output wired to a thermostat, its saved Sensor Type (Temperature) and Unit Fallback (Celsius), and SENSOR_STATE, SENSOR_STATE_INT, SENSOR_STATE_FLOAT, SENSOR_LAST_UPDATED and ENTITY_ID at variable IDs 1001 to 1005 with their types. A Programming line testing SENSOR_STATE_FLOAT, added while the device ran BP 110, still tested the same variable after the update. BP's Poll Timer has no counterpart: the suite driver follows Home Assistant live. |
| Fan 102 and the 3-, 4-, 5- and 6-speed 103 packages | Same devices, Device Link, proxy and ENTITY_ID variable, all connected. Saved Programming on the fan proxy remained. Speed 1 on the 3-speed fan set 33%. On a fan Home Assistant reports as a percentage scale, speed 1 on the 4-speed fan set 25% and read back as speed 1, as in the BP driver. |
| Blinds 102                                          | Same device, Device Link, proxy and saved cover. A native position target moved the cover from 30% to 50% and reported it.                                                                                                                                                                        |
| Lock 102                                            | Same device and saved lock. Unlock and lock were confirmed by Home Assistant.                                                                                                                                                                                                                     |
| Alarm Panel 101                                     | Same device, both proxies and saved panel, connected. Partition room selection is not yet exercised.                                                                                                                                                                                              |
| Media Player 102                                    | Same device and saved player. MEDIA_TITLE, MEDIA_ARTIST, MEDIA_ALBUM, MEDIA_APP_NAME and ENTITY_ID kept variable IDs 1001 to 1005 and now report the playing media. Audio and video routing is not yet exercised.                                                                                 |

The nine-speed Fan 104 and Alarm Panel 102 have no published archive to install,
so their updates are covered by the package checks and their siblings' runs
above, by the maintainer's decision.

### Thermostat in-place update

The candidate keeps `HA.Thermostat.c4z`, model `HA Thermostat`, Device Link
input 999, temperature input 1, ThermostatV2 5001 and room selection 7000. It
also keeps the property names, Set Comfort Setting command and the
`FORCED_STATE` then `ENTITY_ID` variable order. An original is distinguished
from an updated instance by manufacturer BP and version 108, so routine suite
updates never update an original automatically. The installer updates it by
importing the package. Simulated startup verifies the saved entity selection and
settings. Native update, saved schedule and Programming readback, and rollback
to the archived 108 package remain qualification steps.

The checks below describe the original behavior that the update must preserve.

The released revision 108 archive declares scheduling, hold modes, a clear-hold
button and an external mode selector. The archived runtime enables native
scheduling when configured, saves named presets and suppresses scheduled preset
changes during an active hold. A timed hold clears through the selected HA
button when it expires. The external mode selector provides options for the
saved Home, Away and Sleep mappings. The native climate preset and the
separately configured selector are distinct operations.

The rehearsal needs one fixture with those options enabled. Confirm the original
runs a saved schedule and a saved Programming comfort command. Record the
primary climate target, separately selected helper roles and option mappings,
room assignments, preset fields and hold state. Then update in place and verify
the same tasks, an unavailable helper while primary temperature control remains
available, and the original package and references after rollback.

[Legacy driver task matrix](legacy-driver-parity.md) records the separate a
later build compatibility scope.
