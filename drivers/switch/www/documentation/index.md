# <span style="color:#109EFF">Home Assistant Switch</span>

<!-- #embed ../../../../documentation/from-connector.md -->

A Home Assistant switch, outlet or other on/off equipment, as an on/off button
in the Control4 app and a relay for other drivers. The icon shows the state Home
Assistant reports.

For a lamp you want in Lighting, use **Home Assistant Light**. For a relay with
no button in the app, use **HA Relay**.

## Choose a Device

<!-- #embed ../../../../documentation/device-setup.md -->

## Program It

In Composer **Programming**, use **Turn On**, **Turn Off** and **Toggle**. For a
device with buttons, choose the button and number of taps, such as **Top - 1
tap**. Hold and release have their own events. If a new device's events do not
appear, refresh Composer.

**Button behavior** in Device Setup chooses whether the app control, the button
events or both are on. With **Button presses only**, the app controls nothing.

<!-- #embed ../../../../documentation/device-indicators.md -->

## Keypads From a Legacy Switch

Keypad buttons programmed for the original switch keep working. Button 0 turns
the switch on, button 1 turns it off, and any other button toggles it.

<!-- #embed ../../../../documentation/device-status.md -->
