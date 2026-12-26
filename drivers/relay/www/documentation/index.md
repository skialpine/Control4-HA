# <span style="color:#109EFF">Home Assistant Relay</span>

<!-- #embed ../../../../documentation/from-connector.md -->

Choose this driver for a Home Assistant switch that another Control4 driver
operates as a relay, such as a heater timer, fireplace, gate or pump. It doesn't
add a button to the Control4 app.

In Composer Connections, connect the other driver to **Relay**. Closing the
relay turns the switch on and opening it turns the switch off. The relay reports
the state that Home Assistant confirms.

In **Quick Setup**, select the switch. Its row starts as **Switch**: change that
to **Relay**, then choose **Review devices**. If you want an on/off button in
the app, choose **Home Assistant Switch**, which has a relay connection too.

If the relay has a contact sensor, Home Assistant lists the sensor as its own
device. Add it with **HA Binary Sensor**.

> [!WARNING]
> This switches real equipment. Test with the equipment in view, and give
> heaters, fireplaces and similar equipment a shut-off timer that works without
> Control4. While Home Assistant is disconnected, commands are not sent,
> **including Off**, and are not repeated later.

## Choose a Device

Add HA Extend Connector first. A new Relay connects to it on its own when there
is only one. If there are several, connect **HA Suite Coordinator** to the one
you want in Composer **Connections**.

1. Open **Device Setup** and choose **Choose device**, or **Change device** if
   one is already selected.
1. Search by name, room or exact Home Assistant entity ID. Choose **Reload
   devices** if the list is out of date.
1. Select a switch or toggle helper and choose **Use selected device**.

## Programming

In Composer **Programming**, the Relay has:

- **Turn On**, **Turn Off** and **Toggle** commands.
- Events for when the switch turns on, turns off or becomes unavailable.
- Conditionals for whether it is on, off or available.

The Relay only controls the switch. To use a wall switch's buttons or indicator
lights in Control4, choose **Home Assistant Switch**.

## When Something Is Wrong

| What you see                | What to do                                                                           |
| --------------------------- | ------------------------------------------------------------------------------------ |
| Not configured              | Choose a device. If you can't, connect this driver to HA Extend Connector.           |
| Device unavailable          | Check the device in Home Assistant. Select **Refresh device state** when it appears. |
| Home Assistant disconnected | Check the address and account on HA Extend Connector.                                |

Set **Log Mode** to **Print** to see troubleshooting messages in the Composer
Lua tab, or to **Log** to write them to the controller log. Logging turns off
after three hours. The **Print device diagnostics to Lua** action shows the
Relay's status and its last command result.
