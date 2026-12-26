# <span style="color:#109EFF">Home Assistant Lock</span>

<!-- #embed ../../../../documentation/from-connector.md -->

Choose a lock in Device Setup. Use the lock controls in Control4 to lock or
unlock it. The current state comes from Home Assistant. While the lock is
locking, unlocking or opening, the app keeps showing it as it was and **Lock
State** in Properties says what it is doing; if the lock is moving when the
driver starts or reconnects, it shows unknown until the lock settles. A reported
jam marks the lock as faulted and fires the Lock's own **Fault** event. Toggle
acts on the state Control4 shows: it unlocks a locked lock and locks an unlocked
or jammed one, so toggling a jammed lock tries to lock it again. While the lock
is moving Control4 still shows where it was, so a second tap repeats the first
rather than reversing it.

If your lock needs a code, enter it in **Lock Code** in Properties. The code is
sent only with this lock's requests and is never shown or logged. You can
instead leave **Lock Code** empty and set a **Default code** on the lock entity
in Home Assistant, when that option is available. If Home Assistant rejects the
code, **Command Outcome** in Properties says which setting to check.

Use **Quick Setup** on HA Extend Connector to add the driver in a room. To
reconnect an existing driver, choose the lock in **Device Setup**.

**Lock State** in Composer Connections is a relay output for Control4 relay
drivers: closing the relay locks, opening it unlocks, and a toggle or pulse
switches the lock. The relay shows closed while Home Assistant reports the lock
locked and open while it reports it unlocked.

## Programming

The Lock's own **Lock**, **Unlock** and **Toggle** actions control it. A lock or
unlock that no Control4 request asked for, such as a key, keypad, thumb turn,
the Home Assistant app or an automation, also fires the Lock's **Locked
Manually** or **Unlocked Manually** event, and its last action names who changed
it when Home Assistant reports that. Starting the driver fires no lock event.

The driver adds these, with its events under **Device Specific Event**.

Events:

- **Online** and **Offline**: Home Assistant starts or stops reporting the lock.
- **Low battery**: 25% or less, at most once a day.
- **Command confirmed** and **Command failed**: whether the lock got where
  Control4 asked.
- **Code used**: someone used their code (see Users and History).
- **Lock jammed**: the same as the Lock's own **Fault**.
- **Device became unavailable**: Home Assistant stops reporting the lock, or the
  connection to it drops.

Conditions: **is online**, **is locked**, **is unlocked**, **is jammed** (or
**Lock is jammed**) and **has low battery**.

Variables:

- **LOCK_STATE**: `locked`, `unlocked`, `jammed` or `unknown`.
- **ONLINE**, **JAMMED** and **LOW_BATTERY**: true or false.
- **BATTERY_PERCENT**: -1 until Home Assistant reports a battery, then the last
  level it reported. **Battery Level** appears once a battery is reported, and
  goes back to -1 when Home Assistant stops reporting it.
- **COMMAND_OUTCOME**: `none` until the first command, then `pending`,
  `confirmed`, `failed: <reason>` or `expired`.
- **LAST_CODE_USER** and **LAST_CODE_ACTION**: who used a code last, and what it
  did.

**Command Outcome** in Properties shows where the last lock or unlock from
Control4 got to. `expired` means the lock did not get there within 30 seconds:
check it in Home Assistant.

## Showing the lock in the Control4 app

The app and touch screens list a lock through a Control4 **Door Lock** driver.
Add a **Door Lock** in the same room, then in Composer Connections connect its
**Relay** input to this lock's **Lock State** output. The Door Lock then shows
the lock's state and locks and unlocks it.

## Users and History

Press and hold the lock in the app and choose **Manage Lock**. Its **Users** tab
adds and changes the lock's users, and its **History** tab shows this lock's own
history.

**Users** manages the people who can open the lock with a PIN. It needs **Lock
Code Manager**, which you install from the Home Assistant marketplace and set up
with this lock (see Known limits). With it, **Users** lists the lock's users
from Home Assistant, and you can add a user, change a name or PIN, turn a user
on or off, or delete a user. Each user keeps the number Lock Code Manager gave
them. A PIN is 1 to 16 digits, and a new user needs one; it goes to Lock Code
Manager. **Users** shows each user's current PIN, read from Home Assistant each
time you open it, so a PIN changed there shows here too; Control4 never saves or
logs it. Anyone who can open Manage Lock in the app sees the PINs. The app asks
for a PIN on every edit: leave the one shown to keep it. A user shows as active
when they are turned on, even while a Lock Code Manager condition (such as a
schedule) keeps their code off. A change is reported done only once Home
Assistant shows it; if it cannot be confirmed, **History** says "not confirmed":
open **Users** again to see whether it was made.

When Home Assistant or this driver refuses a change, such as a PIN another user
already has, the app only says it failed. The reason appears at the top of this
lock's **History** in Manage Lock, from **Control4 app**, for example "Adding
Sam failed: Sam has a PIN another user already has", and in **Last Command
Result** in Properties, which also says what the last change did. The driver
keeps the last 10 for a day; a driver restart clears them. Control4's own
history, from a tap on the lock, does not show them.

When Lock Code Manager sets up several locks together, they share their users: a
change made on one lock applies to all of them. **User Codes** in Properties
counts the lock's users and says whether Lock Code Manager manages the lock,
which other locks share its users, and which users are still waiting to reach
the lock.

When Lock Code Manager reports that a user's code was used, the Lock fires
**Code used** in Programming, with the user in **LAST_CODE_USER** and
**Locked**, **Unlocked** or **Used** (when the lock does not say) in
**LAST_CODE_ACTION**. The lock change is named after that user.

**History** lists each time the lock locked, unlocked, opened or jammed in the
last 7 days, up to 50, newest first, with who made each change: the user whose
code was used, as Lock Code Manager recorded it in Home Assistant, or who Home
Assistant reports. If History cannot be read from Home Assistant, it says so in
its first row. A tap on the lock opens Control4's own history, which names the
user too. If Home Assistant reports the change before the code, it does so only
when the code follows within a second and Home Assistant names no one else.

## Known limits

- **Users** needs Lock Code Manager from the Home Assistant marketplace; without
  it Users offers no users and no changes. Schedules and other conditions are
  set in Home Assistant, not in Control4.
- The admin code and the lock's own settings are not managed from Control4; the
  **Settings** tab in Manage Lock stays empty.
- History cannot name a user deleted since they used their code; that change
  shows who Home Assistant reports.
- Every request uses **Lock Code**, or Home Assistant's default code when it is
  empty; Programming cannot give a code for one request.
- Control4 cannot unlatch a lock; open it from Home Assistant. The lock controls
  show a lock Home Assistant reports open as unlocked.
- When Home Assistant stops reporting the battery, Control4's lock battery
  badge, **Battery** and **Low Battery** keep their last values.

## Updating a BP Lock

This driver keeps the BP Lock file name, model, connections and setting names.
Installing HA Extend Connector updates an existing BP Lock 102 in place. The
room, connections, Programming and the saved entity are kept. The saved **Lock
Code** stays in place. After the update, open **Device Setup** to confirm the
selected device and its current state.

## Updating from an earlier HA Lock

Programming is kept. The **Last Command Result** variable no longer shows user
changes; the property of that name does. In Properties, **Lock state** is now
**Lock State**, **Battery level** is **Battery**, and **User codes** is **User
Codes**. **Command Outcome** says why a lock or unlock was refused.
