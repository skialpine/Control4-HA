# Home Assistant Fan

Use Quick Setup on the Home Assistant Coordinator to add the fan to a Control4
room. Open **Device Setup** on the fan to choose a different device.

Use the fan control to turn it on or off. Home Assistant fans that report speed
control can report a confirmed speed after a command. The driver uses the number
of steps reported by Home Assistant, including nine-step fans, or a percentage
scale when the device reports a finely adjustable range. Check **Speed
Reported** before using **Speed Percent** in Programming.

In Composer **Connections**, use **On Button Link**, **Off Button Link** or
**Toggle Button Link** to configure a compatible Control4 keypad. Programming
also offers on, off, toggle and an availability check. Use **Set Fan Option** to
choose oscillation or a preset from a compatible fan. Its list is filled from
the current Home Assistant device. Programming can read the reported setting
through **Oscillation state** and **Fan preset**.

Under **Properties**, **Speeds** fixes the number of speeds the fan control and
Programming use. Automatic follows the count Home Assistant reports. With a
fixed count, **Speed thresholds** can set the highest percentage of each speed
except the top one, such as `15,30,45,60,75` for six speeds; leave it blank for
even steps. **Power on speed** chooses whether turning the fan on resumes the
previous speed or starts at the preset chosen on the fan control. **Toggle and
button speed** chooses whether Toggle and the On Button Link use the Power on
speed or start at full speed.

**Cycle Up Button Link** and **Cycle Down Button Link** step the fan one speed
up or down; stepping down from the lowest speed turns it off. **Cycle Button
Link** turns a stopped fan on at its Power on speed, steps up one speed on each
press, and turns the fan off after the top speed. A legacy fan's Toggle / Cycle
link moves to it during migration. In Programming, **Oscillate** turns
oscillation on or off and **Set Preset** chooses one of the fan's Home Assistant
presets.

## Updating a BP Fan

This driver keeps the BP Fan's file name, model, connections and setting names.
Importing it updates an existing BP Fan in place, including the 3-, 4-, 5-, 6-
and 9-speed packages, each under its own file name. The room, connections and
Programming are kept, and the saved fan entity remains selected. Each updated
fan keeps its original speed count in **Speeds**, so saved speed Programming
sets the same percentage, and **Toggle and button speed** is set to full speed
as before. After the update, open **Device Setup** to confirm the selected fan
and its current state.
