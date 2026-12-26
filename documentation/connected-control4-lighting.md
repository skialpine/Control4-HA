## Control Another Control4 Light

A wall control's buttons can operate a Control4 light or group instead of a Home
Assistant one:

1. In Composer **Connections**, connect **Top Control Link**, **Bottom Control
   Link** or **Toggle Control Link** to the light or group that button should
   operate. Each link is separate.
1. If the links go to different lights, open **Device Setup** and choose which
   one the app controls under **Light controlled by the app**. When they all go
   to one light, the app uses it by itself.

Set the levels on the connected light, and leave this light's own **Min On** and
**Max On** at their defaults. In scenes and load groups, use the connected light
or group, not this driver.

For a keypad or remote whose buttons only run Programming, open **Device Setup**
and set **Button behavior** to **Button presses only**. The app then controls
nothing.
