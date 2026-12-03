# Proposal

## Why

Home Assistant has no general lock-code action: its `lock` domain offers only lock, unlock and open, and every integration manages codes with its own actions (architecture discussion 1000 is still open). Lock Code Manager, from the Home Assistant marketplace, puts Z-Wave JS, Matter, ZHA, Zigbee2MQTT, Schlage and other locks behind one set of actions, reads each write back from the lock, and names who used a code. The Lock should use it to give Control4 full user management and better history, with no per-integration code in the suite, and keep working without it.

## What Changes

- When Lock Code Manager is installed and manages the lock, Control4's Manage Lock › **Users** lists the lock's users read back from Home Assistant, and adds, edits (name, PIN, on or off) and deletes them through Lock Code Manager's actions. Users shows each user's current PIN, read from Home Assistant each time it opens and never saved or logged in Control4, as the Schlage app shows them.
- **History** names the user who used a code ("Unlocked by Alice"), from the code uses Lock Code Manager records in Home Assistant's history; Control4's own lock history names them from Lock Code Manager's credential-used event when it arrives before the lock change.
- A new **Code used** Programming event on the Lock, with the user's name and whether they locked, unlocked or (when the lock does not say) used their code, for each use Lock Code Manager reports.
- **User codes** in Properties says whether Lock Code Manager manages the lock, which other locks share its users, and when a change has not reached a lock yet (sync status and failures).
- A PIN that isn't digits, or is longer than 16 digits, is refused in Control4; one the lock or Lock Code Manager refuses (length, already in use) shows Home Assistant's reason, never the PIN.
- A user whose code works only some of the time (a Lock Code Manager condition, such as a schedule) shows as not active when the condition is off. Setting schedules from Control4 is out of scope (it would mean creating Home Assistant helpers).
- Without Lock Code Manager, nothing changes: lock control, History and the system History source keep working, and Users stays empty.
- This change replaces task 6.1 of `reduce-lock-media-limits` (lock users), whose per-integration version was removed.

## Capabilities

### New Capabilities
- `lock-users`: managing a lock's users and seeing who used a code, through Lock Code Manager when it manages the lock, and the Lock's behavior without it.

### Modified Capabilities
<!-- None: the main specs have no lock capability yet. The "Lock users from Control4" requirement in reduce-lock-media-limits' native-security delta moves here. -->

## Impact

- **Coordinator** (`src/ha/data-reads.lua`, `src/ha/hub.lua`, new `src/ha/lock-code-manager.lua`): new lock reads that list the lock's users (with PINs only when the Lock asks for them) and run Lock Code Manager's actions on that lock's own slots; a read context that can make several Home Assistant requests and take one subscription event; a subscription to Lock Code Manager's credential-used event for the locks children select.
- **Lock** (`src/ha/lock-manage.lua`, `src/ha/lock-adapter.lua`, `drivers/lock/driver.xml`): the Users tab flows, `max_users` through CAPABILITY_CHANGED, the Code used event and its variables, and the **User codes** property.
- **Dependency:** Lock Code Manager (Home Assistant 2026.11 or later) is optional. Its documented actions carry every change. Its WebSocket commands, which it documents as for its own dashboard, are used only for reads and kept in one place.
- **Docs:** the Lock guide and Known limits, the CHANGELOG, and the installer manuals through the guide chapter.
- **Test setup:** Lock Code Manager on a test Home Assistant instance with its virtual lock. A real-lock check stays open until the owner authorizes one.
