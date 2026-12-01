# Home Assistant Switch

Choose this driver for equipment with on/off control. Use the Navigator button,
a connected relay control, or the driver's Turn on, Turn off and Toggle
programming commands. The icon and relay feedback follow the state reported by
Home Assistant.

In **Buttons only** mode the icon shows two buttons while button presses are
available for programming. App control is off in this mode.

If the switch controls a lamp you want to present as lighting in Control4,
choose **Home Assistant Light** instead.

<!-- #embed ../../../../documentation/device-setup.md -->

## Legacy button programming

Keypad buttons programmed for the original switch keep working: the relay and
Button Links accept their clicks. A click on button 0 turns the load on, button
1 turns it off, and any other button toggles it. Presses and releases are
ignored.
