# <span style="color:#109EFF">Home Assistant Sensor</span>

<!-- #embed ../../../../documentation/from-connector.md -->

Use Quick Setup on HA Extend Connector to add the sensor to a Control4 room.
Open **Device Setup** on this driver to choose a different measurement later.
**Reading** in Composer shows the confirmed value and the unit reported by Home
Assistant. Choose **Refresh Sensor** in Actions to request the latest reading
for the selected sensor.

In Composer **Connections**, use **Temperature Value** for a compatible
temperature input or **Humidity** for a compatible humidity input. The **Sensor
Type** setting under **Troubleshooting** defaults to Automatic. Select a type
explicitly when the integration leaves out what the sensor measures. If it
reports a temperature without its unit, **Unit Fallback** lets you select
Celsius or Fahrenheit. Choose the scale the sensor actually reports.

Programming can react to a changed reading, check availability, and read the
formatted **Reading** or the **Numeric Reading** variable. Before using the
numeric value, check **Reading is numeric**. The last numeric value remains
stored through an outage or a change to a text reading so an invalid reading
cannot appear as zero.

The package retains the legacy HA Generic Sensor identity, temperature and
humidity connections, and Programming variables. The last confirmed numeric
values stay available through the legacy numeric aliases. Use **Sensor is
available** or **Reading is numeric** to guard these readings.

Every sensor also offers the legacy suite's status variables:
**STATUS_SENSOR_STATE**, **STATUS_SENSOR_ENTITY_ID**, the last changed, updated
and reported times, the context ID, and one **STATUS_SENSOR_ATTRIBUTES\_**
variable for each Home Assistant attribute, with list items numbered. Links and
attributes named like credentials, such as access_token, are left out. A sensor
with more than 64 attributes offers the first 64 by name. Programming that used
these variables on a legacy sensor must be pointed at the new driver's
variables.

The sensor follows Home Assistant's live updates, which carry every change, so
it needs no polling: a BP Generic Sensor's **Poll Timer** goes away in an
in-place update. Verify the selected sensor and connected inputs after an
in-place update.

Programming can also read **Sensor Value** (the numeric reading) and **Sensor
String** (the reading as text). Quick Setup can replace a legacy sensor driver;
its unavailable event moves to **Device became unavailable**.
