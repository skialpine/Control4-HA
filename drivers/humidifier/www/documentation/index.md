# <span style="color:#109EFF">Home Assistant Humidifier</span>

<!-- #embed ../../../../documentation/from-connector.md -->

Use Quick Setup on HA Extend Connector to add a humidifier or dehumidifier to a
Control4 room. To choose a different entity later, open **Device Setup** on the
driver. For a humidifier that a thermostat runs, such as an ecobee's, enter it
in the HA Thermostat's **Humidifier Entity ID** instead, on that driver's
**Advanced Properties** tab in Composer, so its controls appear on that
thermostat.

The driver uses the Control4 thermostat controls for humidity only. The room's
thermostat view shows the current humidity, the humidity mode and whether the
device is humidifying, dehumidifying or idle. The humidity modes are **Off**
followed by the modes Home Assistant reports, such as **Home** or **Eco**, or
**Humidify** or **Dehumidify** when it reports none. Choosing a mode turns the
device on; **Off** turns it off.

In Navigator, the opening dial shows current humidity above the **% Humidity**
label. Use the **Humidity** tab to change the target or mode. Select the
**Humidity** variable in Programming. The thermostat proxy exposes the opening
dial value through its temperature variables.

A humidifier offers a humidify target and a dehumidifier a dehumidify target,
each limited to the range and step Home Assistant reports. A target outside the
range sends nothing and shows the accepted range in the **Last Command Result**
variable. Programming uses the thermostat's humidity commands and conditions,
and **Device became unavailable** runs when the entity stops reporting.
