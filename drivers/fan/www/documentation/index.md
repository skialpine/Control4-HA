# <span style="color:#109EFF">Home Assistant Fan</span>

<!-- #embed ../../../../documentation/from-connector.md -->

Use Quick Setup on HA Extend Connector to add the fan to a Control4 room. Open
**Device Setup** on the fan to choose a different device.

In the Control4 app, the fan appears in its room's **Lights** menu, as
Control4's own fans do, not under **Comfort**. To show or hide it, open the
room's **Navigator** tab in Composer, choose **Lights** and click **Modify...**.

Use the fan control to turn it on or off. Home Assistant fans that report speed
control can report a confirmed speed after a command. Each package has a fixed
number of speeds, because Control4 reads the count from the driver file: the
default has six, and the 2-, 3-, 4-, 5-, 6- and 9-speed packages have their own.
The 1-speed package is for a fan Home Assistant can only turn on and off. Quick
Setup adds the package with the number of speeds Home Assistant reports, or the
default when no package matches. A legacy 2- to 6-speed fan migrates to the
package with its own number of speeds. Composer lists each package as **HA Fan
(N Speed)**. Two to five speeds are named Low to High, as Control4's own fans
name them; six and nine speeds are numbered. A fan keeps the speed count and
names it had when it was added, so to change them, remove the fan and add it
again. Each speed sets an even share of Home Assistant's percentage. Check
**Speed Reported** before using **Speed Percent** in Programming.

In Composer **Connections**, use **On Button Link**, **Off Button Link** or
**Toggle Button Link** to configure a compatible Control4 keypad. Programming
also offers on, off, toggle and an availability check. Use **Set Fan Option** to
choose oscillation or a preset from a compatible fan. Its list is filled from
the current Home Assistant device. Programming can read the reported setting
through **Oscillation state** and **Fan preset**.

Under **Properties**, **Speed thresholds** can set the highest percentage of
each speed except the top one, such as `15,30,45,60,75` for six speeds; leave it
blank for even steps. **Power on speed** chooses whether turning the fan on
resumes the previous speed or starts at the preset chosen on the fan control.
**Toggle and button speed** chooses whether Toggle and the On Button Link use
the Power on speed or start at full speed. The on/off package has one speed, so
it hides these three settings.

**Cycle Up Button Link** and **Cycle Down Button Link** step the fan one speed
up or down; stepping down from the lowest speed turns it off. **Cycle Button
Link** turns a stopped fan on at its Power on speed, steps up one speed on each
press, and turns the fan off after the top speed. A legacy fan's Toggle / Cycle
link moves to it during migration. In Programming, **Oscillate** turns
oscillation on or off and **Set Preset** chooses one of the fan's Home Assistant
presets.

## Updating a BP Fan

This driver keeps the BP Fan's file name, model, connections and setting names.
Installing HA Extend Connector updates an existing BP Fan in place, including
the 3-, 4-, 5-, 6- and 9-speed packages, each under its own file name. The room,
connections and Programming are kept, and the saved fan entity remains selected.
Each updated fan keeps its package's speed count, so saved speed Programming
sets the same percentage, and **Toggle and button speed** is set to full speed
as before. After the update, open **Device Setup** to confirm the selected fan
and its current state.
