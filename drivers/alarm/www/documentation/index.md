# Home Assistant Alarm Panel

Choose an alarm in Device Setup and assign its security partition to the desired
room in Composer. Use the room's security controls to arm or disarm the alarm.
Enter your code at the Control4 prompt if your panel requires one. The alarm
reports its supported arm modes in Control4 Programming.

Control4 displays the state reported by Home Assistant, including arming, armed,
disarmed, entry delay, and triggered.

Use **Quick Setup** on the Home Assistant Connection to add the driver in a
room. The installer verifies room selection and the code prompt using a test
panel before configuring a live alarm.
[Installation and troubleshooting](https://github.com/skialpine/Control4-HA/blob/main/documentation/installation.md)

Under **Properties**, **Alarm zones** selects Home Assistant Binary Sensor
drivers to show as zones on the security panel; each zone follows its sensor.
**Exit delay (seconds)** and **Entry delay (seconds)** set the countdown shown
while the alarm arms and before it sounds, since Home Assistant does not report
them. The **Offer arm** settings turn off arm modes you do not want used; they
cannot add a mode Home Assistant does not support. Control4's keypad always
lists every arm mode; choosing one that is off or unsupported fails, and the
keypad says arming failed. **Last Command Result** says why a request failed,
such as a mode that is off, a missing or rejected code, or a lost connection.
**Require code to arm** can follow Home Assistant or always or never ask for a
code, and an optional **Alarm Code** is sent when the keypad sends none.

In Programming, **Exit delay started**, **Exit delay ended**, **Entry delay
started** and **Entry delay ended** follow the alarm's delays, and **Device
became unavailable** fires once when Home Assistant stops reporting the alarm.
Emergency buttons are accepted but do not trigger the alarm.

To be told about the alarm without Programming, set **Notify when armed**,
**Notify when disarmed**, **Notify when the alarm goes off** or **Notify when
unavailable** in Properties. Armed notifies once the exit delay ends. Each
choice is **Off**, **Push**, **Email** or **Push and email**. Email goes to
**Notification email**. **Notification status** shows whether the chosen
notifications can be delivered, or what to fix. Notifications go through the
project's Push Notification and Email Notification agents, need no Programming,
and need a 4Sight or Connect subscription to be delivered.

## Updating a BP Alarm Panel

This driver keeps the BP Alarm Panel file name, model, connections and setting
names. Importing it updates an existing BP Alarm Panel 101 or 102 in place. The
room, connections and Programming are kept, and the saved entity remains
selected. The partition room selection is kept. After the update, open **Device
Setup** to confirm the selected device and its current state.
