# Spec Delta

## Purpose

Lets an installer manage a lock's users from Control4's Manage Lock screen and see who used a code, through Lock Code Manager from the Home Assistant marketplace when it manages the lock, while the Lock keeps working without it.

## ADDED Requirements

### Requirement: Lock works without Lock Code Manager
The Lock SHALL control the lock, list History and name the system History source whether or not Lock Code Manager is installed. Without Lock Code Manager managing the lock, Manage Lock › Users SHALL answer an empty list and Control4 SHALL offer no user changes.

#### Scenario: Lock Code Manager not installed
- **WHEN** Home Assistant has no Lock Code Manager entry that lists the lock
- **THEN** lock, unlock and History work as before, Users answers empty at once, and **User codes** in Properties says users are not managed

#### Scenario: Lock Code Manager removed later
- **WHEN** Lock Code Manager stops managing a lock that it managed before
- **THEN** the Lock reports zero users to Control4 at its next refresh and Users answers empty

### Requirement: Users list read back from Home Assistant
When Lock Code Manager manages the lock, Users SHALL list each of its user slots on that lock with the slot number as the Control4 user ID, the user's name, and whether the user is active. The list SHALL come from Lock Code Manager's state in Home Assistant, not from what Control4 last sent.

#### Scenario: Users listed
- **WHEN** Lock Code Manager manages the lock with users in slots 1 and 3
- **THEN** Users lists those two users as user IDs 1 and 3 with their names and active state

#### Scenario: A child asks about another lock's user
- **WHEN** a user change names a slot that Lock Code Manager does not manage on this lock
- **THEN** nothing is sent to Home Assistant and Last Command Result says the user was not found

#### Scenario: Users changed in Home Assistant
- **WHEN** a user is added, renamed or turned off in Home Assistant
- **THEN** Users shows the change the next time the installer opens it

### Requirement: No PIN reaches Control4 or a log
The Lock and Coordinator SHALL never read a PIN back from Home Assistant, save one, log one, or send one anywhere but to Lock Code Manager's add-user and set-PIN actions and back to the app that set it (see the next requirement). Debug output SHALL suppress user commands that carry a PIN.

#### Scenario: Users listed
- **WHEN** Users lists the lock's users more than a minute after any add or PIN change
- **THEN** no reply, variable, property or log line carries a PIN

#### Scenario: PIN set with debug on
- **WHEN** the installer sets a user's PIN with Debug Mode on
- **THEN** the debug output shows the command without its PIN

### Requirement: The app sees the PIN it set
The app reports an add or PIN change as failed unless it sees the PIN it set. The Lock SHALL answer the change with the app's own request, and SHALL show that PIN in Users for that user only, held in memory, for one minute. An edit that sends the PIN Users shows SHALL keep the user's PIN.

#### Scenario: User just added
- **WHEN** the app adds Sam with a PIN and Users is listed within a minute
- **THEN** Users shows Sam with that PIN, no other user with a PIN, and a minute later no PIN

#### Scenario: Edit keeps the shown PIN
- **WHEN** the app renames Sam within a minute of adding them and sends the PIN Users shows
- **THEN** only the name changes

### Requirement: Users added, edited and deleted from Control4
When Lock Code Manager manages the lock, Control4 SHALL add a user (name, PIN, active), edit a user's name, PIN or active state, and delete a user through Lock Code Manager's actions. The change SHALL apply to every lock in that Lock Code Manager entry, and Users SHALL show the result read back after the action.

#### Scenario: User added
- **WHEN** the installer adds "Alice" with a PIN in Users
- **THEN** Lock Code Manager receives the user and PIN, and Users lists Alice once Home Assistant reports her

#### Scenario: User turned off
- **WHEN** the installer turns a user off
- **THEN** Lock Code Manager disables the user and Users shows the user as not active

#### Scenario: User deleted
- **WHEN** the installer deletes a user
- **THEN** Lock Code Manager removes the user and their PIN, and Users no longer lists the user

#### Scenario: Action refused
- **WHEN** Home Assistant refuses a user change
- **THEN** Users shows the list as Home Assistant reports it and Last Command Result says what failed, without the PIN

### Requirement: PIN checked before sending
Control4 SHALL refuse a new user without a PIN, and any PIN that is not 1 to 16 digits, and say why in Last Command Result, sending nothing to Home Assistant. An edit without a PIN SHALL keep the user's PIN. A PIN that Lock Code Manager or the lock refuses for another reason, such as the lock's own length limits or a PIN another user holds, SHALL be reported in Last Command Result with Home Assistant's reason, without the PIN.

#### Scenario: PIN with letters
- **WHEN** the installer sets the PIN "12a4"
- **THEN** no change is sent and Last Command Result says the PIN must be digits only

#### Scenario: New user without a PIN
- **WHEN** the installer adds a user with no PIN
- **THEN** no change is sent and Last Command Result asks for a PIN

#### Scenario: PIN refused by Home Assistant
- **WHEN** the installer sets a PIN that another user already holds
- **THEN** Last Command Result gives Home Assistant's reason without the PIN, and Users still lists the user as Home Assistant reports them

### Requirement: Refused changes in the lock's History
The app shows only that a user change failed. Every refused user change SHALL appear in the lock's History in Manage Lock, from "Control4 app", naming the change and the reason, for a day (the last 10, in memory), and the Lock SHALL send History again at once.

#### Scenario: Reason in History
- **WHEN** the app adds Sam with a PIN another user already holds
- **THEN** the lock's History shows "Adding Sam failed:" with Home Assistant's reason, from "Control4 app", without reopening Manage Lock

### Requirement: Who used a code
When Lock Code Manager reports that a user's code locked or unlocked the lock, the Lock SHALL name that user as the source in History and, when the report comes before Home Assistant reports the change, in Control4's own lock history, and fire a **Code used** Programming event with the user's name and whether they locked or unlocked in variables.

#### Scenario: Code unlocks the lock
- **WHEN** Alice unlocks the lock with her PIN and Lock Code Manager reports it
- **THEN** the unlock's source is Alice, LAST_CODE_USER is Alice, LAST_CODE_ACTION is Unlocked, and Code used fires once

#### Scenario: Action not reported
- **WHEN** Lock Code Manager reports a code use without saying whether it locked or unlocked
- **THEN** LAST_CODE_ACTION is Used, Code used fires once, and the next lock change within a few seconds names the user as its source

#### Scenario: History after a restart
- **WHEN** History opens after the Lock or Coordinator restarted, and Alice's code unlocked the lock earlier in the week
- **THEN** that unlock in History names Alice, from the code uses Home Assistant recorded

#### Scenario: No Lock Code Manager report
- **WHEN** the lock changes without a Lock Code Manager report
- **THEN** the source comes from Home Assistant's changed-by value as before and Code used does not fire

#### Scenario: Report after the change
- **WHEN** Home Assistant reports Alice's unlock a second before Lock Code Manager reports her code use
- **THEN** Control4's own lock history keeps the changed-by source, History names Alice, and her code use names no later change

### Requirement: User code status in Properties
The Lock SHALL show in **User codes** whether Lock Code Manager manages the lock, the other locks that share its users, and whether every user is in step with the lock. When a change has not reached the lock, it SHALL name the user slot that is out of step.

#### Scenario: In step
- **WHEN** Lock Code Manager reports every slot in step with the lock
- **THEN** User codes says users are managed by Lock Code Manager and in step

#### Scenario: Out of step
- **WHEN** a slot's PIN has not reached the lock
- **THEN** User codes names that slot as waiting for the lock

#### Scenario: Shared users
- **WHEN** the lock's Lock Code Manager entry also lists the back door lock
- **THEN** User codes says changes here also apply to the back door lock

### Requirement: Conditional users shown as not active
A user whose Lock Code Manager condition (such as a schedule) is off SHALL show as not active in Users. Control4 SHALL NOT create or change conditions.

#### Scenario: Schedule off
- **WHEN** a user's schedule condition is off
- **THEN** Users shows the user as not active, and turning the user on from Control4 enables the user without changing the condition
