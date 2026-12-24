# Blinds, Garage Door, and Thermostat evidence

The closest pinned Finite Labs example for these packages is the generic
DriverWorks example in template revision
`1041c5fe4fd0329fd5363a5da65e9e710362baa4`. Its libraries supply handler
dispatch, lifecycle conventions, published values, logging, and setup-page
transport. The suite's shared endpoint adapter supplies the selected-entity
binding and feedback lifecycle. The template has no dedicated covering,
relay/contact, or ThermostatV2 library. The family adapters use the native proxy
messages for those surfaces.

| Starting state and task                                                                                                             | Observable result                                                                                                                                                                                            | Evidence                                                    |
| ----------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ----------------------------------------------------------- |
| A simple shade is selected. Use its native editor to open it, then try an intermediate position.                                    | Open requests the selected cover. An unsupported intermediate position sends no request.                                                                                                                     | Lua simulator, native editor pending                        |
| A position-and-tilt shade is selected. Change lift in the editor and slat tilt in Programming.                                      | Each request sends its own percentage. When an updated tilt arrives, the reported lift stays the same. Open, Close and Stop are distinct actions for lift and tilt.                                          | Lua simulator, native editor pending                        |
| A shade has linked keypad buttons. Press Open and then test Close and Toggle.                                                       | The connected button requests its assigned movement.                                                                                                                                                         | Lua simulator, physical keypad pending                      |
| A shade loses feedback and later returns with fewer capabilities.                                                                   | Control pauses while unavailable. The new report updates position and removes unsupported discrete control and Stop. Identical state reports do not repeat notifications.                                    | Lua simulator                                               |
| A stock Garage Door experience has wired relay and limit connections. Open the closed door and simulate travel followed by loss.    | The open request targets the door. Motion and loss report separately and neither sets an open or closed limit.                                                                                               | Lua simulator, stock experience and physical motion pending |
| A partly open door reconnects. Wait for full open, then close it from Programming or a linked button.                               | Status shows partly open, asserts only the open limit at full open, releases both limits during travel, and asserts only the closed limit at full close.                                                     | Lua simulator, native experience pending                    |
| A Cover or Garage Door has a saved open and close override. Reopen its settings and request an intermediate position.               | The property persists. The native control uses discrete endpoints and continues to offer Stop when the endpoint supports it. A reported position can be displayed without accepting intermediate targets.    | Lua simulator, native editor pending                        |
| A selected cover has a step keypad link. Open, stop partway and click again.                                                        | The link requests Stop during reported movement and reverses the last known direction after confirmation. Reconnection loses the remembered direction.                                                       | Lua simulator, predecessor and physical keypad pending      |
| A thermostat with a single setpoint is selected. Change the setpoint in the thermostat editor.                                      | Home Assistant receives a scalar setpoint. The driver applies the advertised step and waits for feedback.                                                                                                    | Lua simulator, native editor pending                        |
| A thermostat reports separate heat and cool bounds. Request the heating bound in Fahrenheit while Home Assistant uses Celsius.      | Home Assistant receives the converted heating bound and current cooling bound. The proxy receives the updated bound after confirmed state arrives.                                                           | Lua simulator, native editor pending                        |
| A thermostat reports separate heat and cool bounds. Adjust either bound, then adjust the other before feedback.                     | Home Assistant receives both requested bounds in the final range regardless of edit order. The proxy waits for confirmed feedback. After a rejection or reselection, the next edit uses the confirmed range. | Lua simulator, native editor pending                        |
| A thermostat has fan modes, a comfort preset, and a humidity target. Choose supported options and try an out-of-range target.       | Mode and preset go to their exact actions. Out-of-range humidity sends nothing.                                                                                                                              | Lua simulator, Navigator and Programming pending            |
| A thermostat recovers after losing feedback and later reports a different unit.                                                     | The native proxy receives the confirmed scale and temperature. Available comfort choices disappear during loss and return with the thermostat.                                                               | Lua simulator, native editor pending                        |
| An installer opens Device Setup on an established driver. Search, choose a device, reopen, and inspect the saved settings.          | The shared setup flow restores the selected endpoint and preserves applicable connections.                                                                                                                   | Composer and installed candidate pending                    |
| An installer begins in Coordinator Quick Setup. Select each family and review its room before confirming.                           | The driver is created in the approved room with its saved endpoint and verified Coordinator binding.                                                                                                         | Composer and installed candidate pending                    |
| An installed BP driver has saved room links and Programming. Preview a replacement, verify feedback and restore the original route. | The installer can review the old and new connections before cutover and recover the predecessor route.                                                                                                       | Exact package and live replacement pending                  |

Blinds uses the native blind proxy for lift. Tilt currently uses Control4
Programming and the typed tilt variable. A separate native louver panel and
shade association still need qualification. Test a binary shade, a
position-capable shade, and a slatted cover with both settings. A move from
Control4 tells the proxy its real target. A move from elsewhere tells it the end
the shade heads for, until the shade settles, if the shade reports opening and
closing. Otherwise the proxy shows the shade stopped at each position it
reports. The native effect of the proxy's stopped notification on initial
feedback and loss still needs a Controller Programming check.

Garage Door provides a native Cover proxy and the relay and contact outputs for
the stock Control4 garage experience. The installer can keep the preferred room
control visible when both are configured. The stock experience connections
require installer verification. Unknown and motion both leave the two electrical
limit contacts idle. The driver status and Programming report loss separately.
The legacy Cover package declares a separate Step-by-Step / Up-Stop-Down keypad
binding. The new drivers use standard Home Assistant cover commands to implement
that sequence. Exact click behavior and migration of saved references remain to
be verified on an installed predecessor.

## Original BP cover updates and migration

BP Blinds 102 keeps its blind proxy, so the suite Blinds keeps the BP file name,
model, Device Link input and keypad link numbers, and importing it updates the
original in place. BP Garage Door 101 had no proxy, and the suite Garage Door
needs the blind proxy for native control, so it migrates to the suite driver
through the Coordinator's staged migration, the same workflow as Switch. The
original is released from the Coordinator only after the replacement is bound
and has claimed the saved cover. Its keypad links land on the native Open,
Closed and Toggle links of the replacement's cover proxy, its relay on the
Garage Door Relay and its closed and open sensors on the limit contacts. Saved
Programming is listed with the replacement's matching command and must be moved
before cutover.

BP Blinds 102 cannot position a cover that supports tilt. On such a cover it
reports and sets only the tilt, and it sends the tilt request with the wrong
field, which Home Assistant rejects. The suite Blinds reports lift as the level
and tilt separately.

| Original task                                         | Suite path                                                                                                                              | Evidence                                    |
| ----------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------- |
| A BP Blinds or Garage Door is reviewed for migration. | The review identifies the family, saved cover, room and version, and keeps the original in place when anything undeclared is connected. | Lua simulator with Director bindings        |
| A staged cutover runs on a BP cover.                  | The replacement is bound, the original released, the cover selected and feedback read before naming.                                    | Lua simulator; controller rehearsal pending |
| A keypad drives the BP Garage Door.                   | The link moves to the replacement proxy's matching native link and returns on undo.                                                     | Lua simulator; controller rehearsal pending |

## Legacy Blind parity and migration

The legacy Blind offers a relay and closed and opened contacts for Control4
relay-controller blind drivers, a Step-by-Step link and a State Unavailable
event. The suite Blinds now declares Blind Relay, Closed Limit Contact and Open
Limit Contact, shares the Garage Door contact behavior, and fires
Blind became unavailable once when Home Assistant stops reporting the cover. The
closed contact closes at the closed position and the open contact only at a
reported position of 100%.

A legacy Blind migrates through the same staged workflow. Its Step-by-Step link,
relay and contacts move to the suite connections, and its State Unavailable
event maps to the new event. Control Method and Blind Type carry over as Control
method and Position control. The replacement stores and reads back those
settings before the original releases the cover. A saved value without a
matching choice keeps the original in place.

| Original task                                                 | Suite path                                                                                                    | Evidence                                                                                              |
| ------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------- |
| A relay-controller driver opens, closes or toggles the blind. | Blind Relay accepts open, close, toggle, trigger and pulse.                                                   | Lua simulator; connections declared on the controller; pairing with a relay-controller driver pending |
| A relay-controller driver reads the limits.                   | The contacts follow the confirmed limit and neither closes while moving, stopped partway or unavailable.      | Lua simulator                                                                                         |
| Programming reacts to the blind going offline.                | Blind became unavailable fires once on loss and not on recovery.                                              | Lua simulator                                                                                         |
| A legacy Blind with non-default settings is replaced.         | Settings are staged on the blank replacement and verified before release; an unmapped value blocks migration. | Lua simulator; controller rehearsal pending                                                           |

An independent browser review of the candidate Device Setup pages exercised
keyboard navigation, focus after a refused save, and restoring the saved
position mode on reopening at 480 × 530 and 960 × 720. The transport was
simulated. Composer Properties, stock controller connections, and Navigator
still need native verification for Garage Door.

The controller read back the existing Demo selection after a candidate Blinds
reload. An intermediate target left the Demo state at its starting position in
Open and close mode. In Automatic, the same native target received HA acceptance
and Control4 published the confirmed new percentage. A final command restored
the starting position and an independent HA read verified it.

ThermostatV2 uses Home Assistant's configured temperature scale. A thermostat
whose units are unavailable can still accept a supported mode selection. For
dual setpoints, the driver waits for the first service result before sending any
later edits together. The display updates only from Home Assistant state
reports.

The Thermostat carries the BP Thermostat 108 comfort workflow on ThermostatV2.
Native hold modes, schedule presets, Navigator extras, the remote temperature
input, display and setpoint precision, and the `FORCED_STATE` variable are
implemented. A scheduled preset becomes one `set_temperature` request that
includes `hvac_mode`, followed by its fan mode and HA preset. The original
driver sent separate calls with fixed pauses. A scheduled event is skipped while
a hold applies. A timed hold survives a reload and presses the clear-hold button
when it expires. Without scheduling, a manual setpoint change becomes a
Permanent hold, and the clear-hold button is not pressed.

Helpers are explicit and scoped. The mode selector must be a `select` or
`input_select`, and the clear-hold button a `button` or `input_button`. Each is
used only while its feature is enabled. The Coordinator accepts only
`select_option` or `press` for them, and only for helpers the driver has
selected. Home, Away and Sleep each need a distinct option the selector
currently offers. Two names on one option are refused because the current choice
could not be read back. A lost helper withdraws only its feature and Comfort
Status names it. A never-pressed button reports `unknown` in Home Assistant and
still counts as available.

| Home Assistant capability                  | Control4 surface                                                     |
| ------------------------------------------ | -------------------------------------------------------------------- |
| `hvac_modes`, `hvac_mode`                  | `ALLOWED_HVAC_MODES_CHANGED`, `HVAC_MODE_CHANGED`, `SET_MODE_HVAC`   |
| `hvac_action`                              | `HVAC_STATE_CHANGED` and the Current HVAC action variable            |
| Feature 1, `temperature`                   | Single setpoint and its limits and resolution                        |
| Feature 2, `target_temp_low`/`high`        | Heat and cool setpoints, sent together as one range                  |
| Feature 4, `humidity`                      | Set Target Humidity and the Target humidity variable                 |
| Feature 8, `fan_modes`                     | `ALLOWED_FAN_MODES_CHANGED`, `SET_MODE_FAN` and the preset fan field |
| Feature 16, `preset_modes`                 | Set Comfort Setting, Navigator Preset Modes and the preset field     |
| `current_temperature`, `current_humidity`  | Temperature and humidity, unless a remote sensor is in use           |
| `min_temp`, `max_temp`, `target_temp_step` | Setpoint limits and the coarser of step and Setpoint Precision       |
| Selected `select`/`input_select` helper    | Home, Away and Sleep in Set Comfort Setting and Navigator            |
| Selected `button`/`input_button` helper    | Pressed when a hold is cleared or expires                            |

The comfort simulator suite passed 88 assertions. It covers helper scope and
projection, timed hold expiry across a reload, a missing clear-hold button,
mapped and ambiguous comfort names, helper loss with continued control, preset
storage and application, the remote sensor, precision and the forced state.
[Comfort tests](../../test/test_ha_climate_comfort.lua) Native schedule
execution, Navigator extras and in-place update of an installed original need
controller qualification.

The wave-two adapter suite passed 147 simulated assertions. It ran the pinned
template's Programming, condition, binding and proxy entry points with synthetic
Home Assistant reports and captured requests. It also verified that a service
reply alone leaves the last confirmed feedback intact.

Native contract sources:
[Control4 DriverWorks proxy protocol](https://control4.github.io/docs-driverworks-proxyprotocol/),
[Home Assistant cover features](https://contributors.home-assistant.io/core/entities/cover/),
[Home Assistant climate actions](https://www.home-assistant.io/integrations/climate/).
