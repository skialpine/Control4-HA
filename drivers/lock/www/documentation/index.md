# Home Assistant Lock

Choose a lock in Device Setup. Use the lock controls in Control4 to lock or
unlock it. The current state comes from Home Assistant. While the lock is
locking, unlocking or opening, Control4 keeps showing it as it was and says what
it is doing; right after the driver starts or reconnects it shows unknown until
the lock settles. A reported jam marks the lock as faulted and makes the **Lock
jammed** Programming event and **Lock is jammed** condition available. Toggle
unlocks a locked or locking lock and locks it in any other reported state, so
toggling a jammed lock tries to lock it again.

If your lock needs a code, enter it in **Lock Code** in Properties. The code is
sent only with this lock's requests and is never shown or logged. You can
instead leave **Lock Code** empty and set a **Default code** on the lock entity
in Home Assistant, when that option is available. If Home Assistant rejects the
code, **Last Command Result** says which setting to check.

Use **Quick Setup** on the Home Assistant Connection to add the driver in a
room. To reconnect an existing driver, choose the lock in **Device Setup**.
[Installation and troubleshooting](https://github.com/skialpine/Control4-HA/blob/main/documentation/installation.md)

**Lock State** in Composer Connections is a relay output for Control4 relay
drivers: closing the relay locks, opening it unlocks, and a toggle or pulse
switches the lock. The relay shows closed while Home Assistant reports the lock
locked and open while it reports it unlocked. In Programming, the Lock's own
**Lock**, **Unlock** and **Toggle** actions control it. A lock or unlock that no
Control4 request asked for, such as a key, keypad, thumb turn, the Home
Assistant app or an automation, also fires the Lock's **Locked manually** or
**Unlocked manually** event, and its last action names who changed it when Home
Assistant reports that. Starting or reconnecting the driver fires no lock event.
**Battery Level** reports the lock's battery percentage when Home Assistant
provides it (-1 once it stops), and **Device became unavailable** fires once
when Home Assistant stops reporting the lock.

## Showing the lock in the Control4 app

The app and touch screens list a lock through a Control4 **Door Lock** driver.
Add a **Door Lock** in the same room, then in Composer Connections connect its
**Relay** input to this lock's **Lock State** output. The Door Lock then shows
the lock's state and locks and unlocks it.

## History

Press and hold the lock in the app and choose **Manage Lock**.

**History** lists each time the lock locked, unlocked, opened or jammed in the
last 7 days, up to 50, newest first, with who made each change when Home
Assistant reports it. A tap on the lock opens Control4's own history, which
names who changed it the same way.

## Known limits

- User codes, the admin code and the lock's own settings are not managed from
  Control4; set them in Home Assistant or the lock's app. The **Users** and
  **Settings** tabs in Manage Lock stay empty.
- Every request uses **Lock Code**, or Home Assistant's default code when it is
  empty; Programming cannot give a code for one request.
- Control4 cannot unlatch a lock; open it from Home Assistant. The lock controls
  show a lock Home Assistant reports open as unlocked.
- Control4's lock battery badge keeps its last level once Home Assistant stops
  reporting the battery.

## Updating a BP Lock

This driver keeps the BP Lock file name, model, connections and setting names.
Importing it updates an existing BP Lock 102 in place. The room, connections and
Programming are kept, and the saved entity remains selected. The saved **Lock
Code** stays in place. After the update, open **Device Setup** to confirm the
selected device and its current state.
