# Home Assistant Lock

Choose a lock in Device Setup. Use the lock controls in Control4 to lock or
unlock it. The current state comes from Home Assistant. A reported jam marks the
lock as faulted and makes the **Lock jammed** Programming event and **Lock is
jammed** condition available.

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
locked and open while it reports it unlocked. In Programming, **Set Lock State**
locks, unlocks or toggles the lock, **Battery Level** reports the lock's battery
percentage when Home Assistant provides it (-1 once it stops), and **Device
became unavailable** fires once when Home Assistant stops reporting the lock.

## Known limits

- User codes, the admin code and the lock's own settings are not managed from
  Control4. Set them in Home Assistant or the lock's app.
- One **Lock Code** is used for every lock and unlock request.
- There is no command to unlatch (open) a lock. The lock controls show a lock
  Home Assistant reports open as unlocked.
- While the lock is locking, unlocking or opening, the lock controls show its
  state as unknown until Home Assistant reports the result. Toggle does nothing
  then, or while the lock is jammed.

## Updating a BP Lock

This driver keeps the BP Lock file name, model, connections and setting names.
Importing it updates an existing BP Lock 102 in place. The room, connections and
Programming are kept, and the saved entity remains selected. The saved **Lock
Code** stays in place. After the update, open **Device Setup** to confirm the
selected device and its current state.
