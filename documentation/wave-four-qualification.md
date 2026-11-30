# Event, Select and humidity latency qualification

On 2026-11-30 the lab controller ran the revision 2026-11-30 Coordinator,
Thermostat, Humidifier, Select and Event drivers against Home Assistant Demo and
template entities. Each driver had **Latency Diagnostics** On, Log Mode Off at
level 3, and its timing was reset before the run. The drivers time with the
controller's `C4:GetTickCount`, which counts whole milliseconds. Home Assistant
times are its own `time_fired` stamps. The two clocks are never compared, and no
round trip is split into one-way times. None of these figures measures a
physical response.

The commands went through Director to the native proxies: the HA Humidifier on a
hygrostat with Home and Eco modes, the Thermostat linked to a dehumidifier
through **Humidifier Entity ID**, and the Select. Event was driven by pressing
the Home Assistant button behind it. In the first run, each round sent one
command to each of two or three entities at the same time. The Thermostat was
measured again on its own after the timing fix below.

## Home Assistant service acceptance

The Coordinator times each request from sending it to Home Assistant's reply.
All requests were accepted.

| Request                   | Samples | Min ms | Median ms | p95 ms | Max ms |
| ------------------------- | ------: | -----: | --------: | -----: | -----: |
| `humidifier.set_humidity` |      20 |     23 |        29 |     95 |    101 |
| `humidifier.set_mode`     |      13 |      5 |        23 |     25 |     25 |
| `humidifier.turn_on`      |       9 |     25 |        26 |     92 |     92 |
| `humidifier.turn_off`     |       9 |     25 |        27 |     89 |     89 |
| `select.select_option`    |      10 |     23 |        24 |     49 |     49 |

The `set_mode` samples include the five sent after `turn_on` when a mode was
chosen while the hygrostat was off. The slow tail matches rounds in which
several entities were commanded at once.

## Driver processing

Each endpoint driver times its own work: handing a command to the Coordinator
(dispatch) and publishing a confirmed report to the proxy (feedback).

| Driver and phase                               | Samples | Median ms | p95 ms | Max ms |
| ---------------------------------------------- | ------: | --------: | -----: | -----: |
| Humidifier dispatch                            |      33 |        14 |     18 |     18 |
| Humidifier feedback                            |      29 |         2 |      4 |      4 |
| Thermostat linked-humidifier dispatch          |      19 |        33 |     34 |     34 |
| Thermostat linked-humidifier report            |      19 |        50 |     54 |     54 |
| Select dispatch                                |      10 |        14 |     18 |     18 |
| Select feedback                                |      10 |         4 |      4 |      4 |
| Event feedback (report to event and variables) |      10 |         4 |      4 |      4 |

The Thermostat samples cover 9 setpoint and 10 power commands to the linked
dehumidifier. A linked humidifier's report also refreshes the thermostat's
helper status and every published option, not only the humidity controls.

## Confirmed state in Home Assistant

A listener on Home Assistant's event stream paired each service call with the
entity's next state change, both stamped by Home Assistant. Across 86 paired
samples the median was 0.21 ms and the maximum 1.15 ms. The Demo and template
entities change state as soon as they accept the call. A real humidifier reports
on its own schedule. Calls that left the state unchanged, such as choosing the
mode already in use, have no state change to pair with.

## Instrumentation fixed during the run

The Thermostat's commands and reports for linked helper entities were not timed:
the operation names were never registered, so the timer ignored them. Both are
now registered, and the climate comfort tests check that a linked humidifier's
command and report are timed.
[Climate comfort tests](../test/test_ha_climate_comfort.lua)
