# <span style="color:#109EFF">Home Assistant Blinds</span>

<!-- #embed ../../../../documentation/from-connector.md -->

In HA Extend Connector, open **Quick Setup** and choose **Blinds**. Select the
cover, review its destination room, and confirm the new driver. To switch covers
later, open **Device Setup** on the driver.

Open and close the cover from the blind editor. Stop and position controls use
the features reported by the selected cover. In Composer **Programming**, use
**Set Tilt** to control compatible slats separately. **Tilt Position** shows the
last reported tilt percentage. A value of −1 means the position is unknown. Use
**Position** for the lift percentage.

When Control4 moves the cover, it shows the position the cover is going to. When
something else moves it, Control4 shows it opening or closing if Home Assistant
reports that. Either way it shows each position Home Assistant reports. The
driver learns how long the cover takes from the moves Control4 makes. If the
cover becomes unavailable, Control4 keeps the last position while **Available**
turns off and **Position** changes to −1.

Under **Properties**, or **Troubleshooting** in Device Setup, use **Position
control** to choose automatic detection, reported percentages, or open and close
controls. **Control method** selects which movement the native blind control
uses when the cover has slats. The lift and tilt Programming actions keep their
specific roles.

Use the **Open Button Link**, **Close Button Link**, or **Toggle Button Link**
to assign a keypad action. **Step-by-Step Button Link** stops supported movement
and reverses the last reported direction after the cover stops. Test the linked
button against its intended cover.

To use a Control4 relay-controller blind driver, connect its relay input to
**Blind Relay** and its closed and open inputs to **Closed Limit Contact** and
**Open Limit Contact** in Composer Connections. The relay accepts open, close,
toggle, trigger, and pulse. The closed contact closes at the closed position,
and the open contact closes only at a reported position of 100%. Neither contact
closes while the cover moves, stops partway, or is unavailable.

In Programming, **Blind became unavailable** fires once when Home Assistant
stops reporting the selected cover. Recovery does not fire it again.

## Updating a BP Blinds

This driver keeps the BP Blinds file name, model, connections and setting names.
Installing HA Extend Connector updates an existing BP Blinds 102 in place. The
room, keypad links, Programming and scenes are kept, and the saved cover remains
selected. After the update, open **Device Setup** to confirm the selected cover
and its current state.

BP Blinds 102 sends every command to the slats when a cover reports any tilt
feature, so it cannot set the lift position of a cover that has both lift and
tilt. After the update, open, close and level move the lift and **Set Tilt**
moves the slats.

Quick Setup can replace a legacy Blind driver. It moves the Step-by-Step link,
relay, and both contacts to this driver's connections and carries **Control
Method** and **Blind Type** over as **Control method** and **Position control**.
The review shows both sets of settings before you continue. A saved setting
without a matching choice keeps the original in place until you change it. A
legacy Blind that controls a garage door moves to Home Assistant Garage Door
instead.
