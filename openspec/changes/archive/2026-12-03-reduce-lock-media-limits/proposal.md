# Proposal

## Why

The Lock and Media Player guides now list known limits. Most of these limits come from our drivers, not from Control4 or Home Assistant. Home Assistant can unlatch a lock, report who changed it, seek, browse a library, list sources, group players and set sound modes. Control4 can show manual lock events, lock history, user codes, media lists, browse screens and custom transport buttons. The goal is the best experience a homeowner and an installer can get in Control4, not parity with older drivers. Each limit should remain only when Control4 or Home Assistant imposes it.

## What Changes

**Lock**
- While the lock is locking, unlocking or opening, keep showing the last settled state, and say "Locking…", "Unlocking…" or "Opening…" in the last action instead of showing unknown.
- Toggle works in every state: it unlocks a lock that is locking, locks one that is unlocking or opening, and retries locking a jammed lock.
- Remove **Set Lock State**: it repeats the Lock proxy's own Lock, Unlock and Toggle. Migration from Chowmain's Home Assistant Lock moves its steps to those actions. Unlatching and a code for one request went with it (decided 2026-12-02); they return if installers ask.
- Tell Control4 whether a change came from Control4 or from someone at the lock, so the manual lock and unlock events fire. Start without firing a movement event.
- Manage lock users from Control4 through Lock Code Manager when it is installed in Home Assistant and manages the lock, with no per-integration code. Without it, the lock keeps control and history.
- Fill Control4's lock history from Home Assistant's history for the lock.

**Media Player**
- Keep the progress bar moving during playback between Home Assistant updates.
- **Select Source** offers the player's sources as a list instead of a typed name.
- The room shows a **Sources** list for players that report sources, and selecting one switches to it.
- Add skip back and skip forward buttons to the room's controls, and a **Seek** action in Programming, for players that can seek.
- Add **Join** and **Unjoin** actions in Programming for players that can group.
- Add a **Sound Mode** action for players that report sound modes.
- Add a **Clear Playlist** action for players that support it.
- Browse the player's library and favorites from the room, for players that can browse. Search too, where the player supports search.
- Show the queue of upcoming items, and play one from it, for players that expose a queue (Music Assistant).
- Show a message on the touch screen when a room action fails, not only in a variable.

**Guides**
- Remove each limit from the Lock and Media Player **Known limits** as it goes. Keep only the limits Control4 or Home Assistant impose.

No change breaks an existing project. Every new control appears only when the device reports that it supports it.

## Capabilities

### New Capabilities

`native-security` and `native-media` are introduced by `expand-ha-driver-families`, which is not yet archived. This change adds requirements to them under the same paths.

- `native-security`: lock control in every state, the source of a change, user codes and history.
- `native-media`: a moving progress bar, a source list, seek, grouping, sound mode, library browsing and search, the queue, and action messages.

### Modified Capabilities

None. No capability under `openspec/specs/` changes.

## Impact

- **Lock code:**
  - `src/ha/lock-adapter.lua`
  - `src/ha/endpoint-state.lua` (projects `changed_by` and the supported features)
  - `drivers/lock/driver.xml` (actions, capabilities, Programming)
- **Media code:**
  - `src/ha/media-player-adapter.lua`, `src/ha/media-features.lua` and `src/ha/endpoint-state.lua` (`media_position_updated_at`, `sound_mode_list`, `group_members`)
  - `drivers/media-player/driver.xml`: transport buttons, actions, and the Tabs and Screens UI.
- **Coordinator:** a request type that returns data to a child driver, for browsing, the queue, user codes and history. `hub.lua` already relays responses, and `operations.lua` already sends `return_response`.
- **Docs:** the Lock and Media Player guides, the CHANGELOG, and the tests for each adapter.
- **Test setup:** checks on a Control4 controller with a test Home Assistant instance. Real-device checks for user codes and browsing are needed where testing has no such device.
