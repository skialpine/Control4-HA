# Evidence by driver family

Where each family's qualification comes from, so a reader can tell a lab fixture
from a real device. "Controller" means a Control4 controller running the suite
against the lab Home Assistant; "physical" means a real device in an owner's
home. Recorded 2026-12-06 from the expand-ha-driver-families task records.

Every family passed the clean-load run (task 6.9): from a project with no Home
Assistant drivers, Quick Setup on the Coordinator alone added one driver per
family in the room named after the entity's area, each reported its device
connected, and reopening Quick Setup offered no duplicates. Each driver then
operated its Home Assistant entity, or for read-only families matched it.

| Family        | Lab fixture                                          | Controller evidence beyond the clean load                                                                                                                         | Physical device |
| ------------- | ---------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------- |
| Light         | Lab lamp (demo/YAML entity)                          | Original BP Light updated in place by importing the Coordinator (9.9). Keypad button link toggled it (7.4).                                                       | None claimed    |
| Switch        | HA Demo switch                                       | Explicit BP Switch migration and restore (first-demo qualification). Turn off and on accepted by Home Assistant.                                                  | None claimed    |
| Binary Sensor | HA Demo binary sensors                               | Published BP 102 updated in place with its contact wiring and variables kept (2.4). Alarm Panel zone after reboot (6.5).                                          | None claimed    |
| Sensor        | HA Demo sensors                                      | Published BP 110 updated in place with its settings, temperature wiring, variables and Programming kept (2.4). Room placement and reruns (1.4).                    | None claimed    |
| Fan           | HA Demo fans                                         | Published BP 102 and 103 packages updated in place with speed mapping and Programming (9.2). Nine-speed rests on tests by decision.                               | None claimed    |
| Blinds        | HA Demo covers                                       | Published BP 102 updated in place with a keypad link and Programming (9.3).                                                                              | None claimed    |
| Garage Door   | HA Demo garage cover                                 | Published BP 101 updated in place; Control4's Relay Garage Door Controller opened and closed it through relay and contacts (9.3).                                 | None claimed    |
| Thermostat    | HA Demo climate entities                             | Original BP Thermostat updated in place (3.5).                                                                                                                    | None claimed    |
| Lock          | Lab virtual locks and HA Demo lock                   | Published BP 102 updated in place with Programming (9.4).                                                                                                         | None claimed    |
| Alarm Panel   | HA Demo alarm panel                                  | Published BP 101 updated in place with partition connection and settings (9.4); legacy alarm migration with a zone (9.6). Alarm Panel 102 rests on tests.        | None claimed    |
| Media Player  | Demo players, a Music Assistant player and MPD       | Published BP 102 updated in place with AV routing (9.5); legacy player migrations as launcher and as the room's player (9.7, 9.11).                              | Apple TV (8.4)  |
| Media Apps    | Demo players with Control4 Universal Minidrivers     | Device Setup added apps and opened them through Home Assistant (8.4, use-universal-minidrivers).                                                                  | Apple TV (8.6)  |
| Event         | HA Demo event                                        | Legacy Event migration with Programming by event type (9.8).                                                                                                      | None claimed    |
| Select        | HA Demo select                                       | Legacy Select migration with Set Option Programming (9.8).                                                                                                        | None claimed    |
| Humidifier    | HA Demo humidifier                                   | Legacy Humidifier migration (9.8); linked thermostat humidity (8.3a).                                                                                             | None claimed    |

The physical Apple TV checks are the owner's: catalog app IDs, opening apps and
remote keys (8.4), and Control4's Apple TV driver as the room's player (8.6).
No other family claims a physical device.

## Awaiting native verification

The owner closed these tasks on 2026-12-06 without the real-device check; each
stays here until it is run:

- Waking a sleeping Apple TV through Control4 (8.4).
- The owner's check with the suite Media Player as the room's player on a real
  Apple TV (8.6).
- A keypad button's LED answer, read back from a keypad with hardware. A keypad
  without hardware has no LED variables (7.4).
