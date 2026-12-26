# <span style="color:#109EFF">Home Assistant Thermostat</span>

<!-- #embed ../../../../documentation/from-connector.md -->

In HA Extend Connector, open **Quick Setup** and choose **Thermostat**. Select
the climate device, review its destination room, and confirm the new driver. To
change the thermostat later, open **Device Setup**.

To limit this thermostat to its own room, use **Actions → Show Only in This
Room**. This hides it from other rooms and disconnects those rooms from this
thermostat. It fills vacant temperature and control connections in its own room
and keeps any other thermostat already assigned there. Check the Lua tab for the
result. Quick Setup never runs this action automatically.

The native thermostat displays temperature, the selected mode, active heating or
cooling, and setpoints as reported by Home Assistant. To set the temperature,
use the single setting or heat and cool bounds shown by the thermostat. The
driver uses the temperature units reported by Home Assistant and waits for
updated feedback after accepting a request.

## Comfort settings, presets and swing

Navigator's thermostat extras list the thermostat's Home Assistant presets. In
Composer **Programming**, **Set Comfort Setting** selects one of them. **Set
Target Humidity** requests a supported humidity level. **Target humidity** shows
the reported target percentage. A value of −1 means the target is unknown.

If the thermostat runs a humidifier or dehumidifier that Home Assistant shows as
its own entity, as an ecobee does, enter that entity's ID in **Humidifier Entity
ID** on the driver's **Advanced Properties** tab in Composer. The thermostat
then shows its humidity modes, target and state, and choosing a humidity mode
turns it on or off. If the humidifier becomes unavailable, **Comfort Status**
says so and thermostat control continues.

If the thermostat reports swing modes, which aim its air flow, Navigator's
extras list them and **Set Swing Mode** selects one in Programming. **Swing
mode** shows the current one. A schedule preset can also set the swing mode.
Only Home Assistant's main swing mode is offered; a separate horizontal swing
setting is not.

Some thermostats choose Home, Away and Sleep through a separate Home Assistant
select. To use one, set **Mode States Enabled** to True and enter its entity ID
in **Mode Selection Entity ID**. Then choose the option used for **Home**,
**Away** and **Sleep**. Each name needs its own option. **Set Comfort Setting**
and Navigator then offer Home, Away and Sleep first. If the select becomes
unavailable, those three names are withdrawn and **Comfort Status** explains
why. Ordinary thermostat control continues.

## Schedules and holds

Set **Scheduling Enabled** to True to let the Control4 thermostat schedule apply
its saved presets. A preset can set the mode, setpoints, fan mode, swing mode
and a Home Assistant preset. A scheduled preset is skipped while a hold applies.
A thermostat that can hold a Heat/Cool range has heat and cool setpoints in
every mode, so a preset edited in any mode keeps both. In Heat or Cool, Home
Assistant's single target is the heat or cool setpoint, and in another mode,
such as Auto, both.

Set **Hold Modes Enabled** to True to offer Off, Permanent, 2 Hours and 4 Hours
holds. Timed holds continue after a driver restart and return to Off when they
expire. If the thermostat has a Home Assistant button that clears its own hold,
enter it in **Clear Hold Entity ID**. Choosing Off, or the end of a timed hold,
presses that button. Without scheduling, a manual setpoint change becomes a
Permanent hold.

## Other settings

Connect a Control4 temperature sensor to **Temperature** and select it as the
thermostat's remote sensor to show its reading instead of the thermostat's own.
If that sensor stops reporting, the thermostat's reading returns.

**Display Precision** sets how finely the current temperature is shown. A choice
of 1.0 shows Celsius in half degrees. In Fahrenheit, 1.0 and 0.5 show whole
degrees and 0.1 shows steps of 0.2 degrees. **Setpoint Precision** sets the
smallest setpoint change Control4 offers; in Celsius, 1.0 offers half degrees.
If the thermostat accepts only coarser steps, Control4 uses the thermostat's
step instead.

The **FORCED_STATE** variable lets Programming override the HVAC state shown on
the thermostat until Home Assistant reports a different one.

To keep setpoints within a narrower range than Home Assistant allows, set
**Custom setpoint limits** to On and enter **Custom setpoint minimum** and
**Custom setpoint maximum** in Home Assistant's temperature unit. The limits
never widen Home Assistant's own range. In Programming, **Device became
unavailable** fires once when Home Assistant stops reporting the thermostat.

## Updating a BP Thermostat

This driver keeps the BP Thermostat's file name, model, connections and setting
names. Installing HA Extend Connector updates an existing BP Thermostat 108 in
place. The room, connections, Programming, schedule and settings are kept, and
the saved climate entity remains selected. After the update, open **Device
Setup** to confirm the selected thermostat and its current state.

## Programming after an update

When this driver updates, Control4 removes any **If** that tests one of the
thermostat's built-in variables directly, such as `HVAC_MODE`. It happens with
other thermostat drivers too, not only this one. Programming on the thermostat's
events, its conditions such as "If the HVAC mode is Heat", and the driver's own
variables is kept. Write such tests with the thermostat's conditions, or add
them again after an update.
