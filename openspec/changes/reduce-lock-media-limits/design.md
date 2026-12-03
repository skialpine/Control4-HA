# Design

## Context

See proposal.md for the motivation and specs/ for the behavior. The research behind this design read three sources: the DriverWorks Lock proxy reference, the Media Service Proxy (MSP) guide for OS 3.2.1 with its "MSP By Numbers" samples, and Home Assistant core's `lock`, `media_player`, `zwave_js`, `matter`, `zha` and `music_assistant` components.

**Lock today**
- `src/ha/lock-adapter.lua` maps Home Assistant states to the four values the Lock proxy accepts for `LOCK_STATUS`: unknown, locked, unlocked and fault. Locking, unlocking and opening map to unknown.
- Toggle acts only when the lock is locked, unlocked or open.
- The saved Lock Code is the only code.
- `driver.xml` declares `max_users` 0 and `has_settings` false.
- `endpoint-state.lua` projects only the lock's battery attributes.

**Media Player today**
- `drivers/media-player/driver.xml` uses the `media_service` proxy, so the MSP governs it, not the media_player proxy.
- The UI has Now Playing, Actions and a Dashboard, but no Tabs or Screens.
- GetQueue answers with shuffle and repeat flags only.
- ProgressChanged is sent only when Home Assistant pushes a state, so the bar stands still between reports.
- `source_list` is projected, up to 100 entries. `media_position_updated_at`, `sound_mode_list` and `group_members` are not.

**Coordinator**
- `hub.lua` `_request` sends any WebSocket message and returns its result.
- `operations.lua` already relays a `return_response` service result to a child driver (the "prepare" operation).

## Goals / Non-Goals

**Goals:**
- Every Home Assistant capability a Control4 surface can show is reachable, and is gated on the device reporting it.
- Requests that return data (browse, search, queue, users, history) share one Coordinator path.

**Non-Goals:**
- Showing a Home Assistant group as Control4 room grouping. Director owns rooms and sessions, and the MSP states that multi-zone is "done at the Director level not the driver level".
- Lock admin codes and lock settings such as auto-lock and volume. Home Assistant has no general API for them.
- A queue for players other than Music Assistant. Home Assistant has no general queue.

## Decisions

### Transitional lock states
**Decision:**
- During locking, unlocking and opening, Lock re-sends nothing to `LOCK_STATUS`; the proxy keeps the last settled value.
- Lock sends `LAST_ACTION_DESCRIPTION` "Locking…", "Unlocking…" or "Opening…".
- The **Lock state** property shows the movement.

**Why:** the proxy has no transition values (Lock proxy reference, section 72). Sending unknown makes Navigator show a blank lock for the few seconds a bolt moves.

**Alternative rejected:** sending unknown, which is today's behavior.

### Toggle in every state
**Decision:** Toggle follows Home Assistant's state precedence:

| State | Toggle sends |
|---|---|
| locking | unlock |
| unlocking or opening | lock |
| jammed | lock |

An unknown lock takes no commands. The suite treats every unknown device as not ready (`contract.reportsAvailable`, `operations.lua`), and the Lock keeps that shared rule.

**Why lock for jammed:** securing the door is the safer reading of an ambiguous request. A jam most often happens while locking, so a retry is what a homeowner expects.

**Alternative rejected:** doing nothing, which today leaves the button dead.

### Who changed the lock
**Decision:**
- Lock remembers each Control4 request for a short window: the request plus the time Home Assistant needs to confirm it.
- A settled change that matches a pending request is sent with `SOURCE` Control4.
- Any other settled change is sent with `MANUAL` true, so LockedManually and UnlockedManually fire (Lock proxy reference, section 71).
- When Home Assistant reports `changed_by`, Lock passes it to the description as well.
- The first state after start or reconnect goes through `LOCK_STATUS_INITIALIZE`.

**Why:** Home Assistant's `changed_by` is filled by only some integrations, and the pending-request match works for every lock. The separate Schlage driver uses the same match.

**Verify first:** `LOCK_STATUS_INITIALIZE` is undocumented, though the Schlage driver relies on it. Task 2.1 confirms on the lab controller that it updates status without firing events. If it does not, Lock suppresses the movement events for the first snapshot itself.

### No Set Lock State
**Decision (2026-12-02):** the Lock offers no device-specific commands. Set Lock State repeated the Lock proxy's own Lock, Unlock and Toggle, so Composer showed the same actions twice. Migration from Chowmain's Home Assistant Lock, which had no proxy, maps its Set Lock State steps to the proxy's actions. Unlatching (`lock.open`) and a code for one request needed that command and are left out until installers ask for them; the Lock proxy's own OPEN keeps meaning unlock, as a bound relay sends it.

### Requests that return data
**Decision:** add one Coordinator operation that runs a Home Assistant WebSocket command or a `return_response` service for a child driver. It returns the result over the Device Link in pages of a bounded size.
- Browse uses `media_player/browse_media`.
- Search uses `media_player/search_media`.
- The queue uses `music_assistant.get_queue`.
- User codes use Lock Code Manager's actions and WebSocket commands.
- History uses `history/history_during_period`, limited to the lock entity and a recent window.

**Why:** one path, with one limit on payload size and one way to time out. It extends the existing "prepare" relay instead of adding plumbing per feature.

**Alternative rejected:** each driver opening its own WebSocket. Children have no Home Assistant credentials, by design.

### Media browsing in Control4
**Decision:** follow the MSP Tabs and Screens model:
- `<Tabs>` for Browse, Favorites, Sources and Queue, each shown only when the player reports that capability;
- List screens filled through DataCommand and `DATA_RECEIVED`, paged with DATA_OFFSET and DATA_COUNT;
- `SEARCH` and `SEARCH_FILTER` for search;
- the action on an item sends `play_media` with `enqueue` where the player supports it.

Thumbnails at Home Assistant's own addresses use the artwork path in `media-artwork.lua`: the Coordinator swaps each for an opaque ID, reads the pictures a page shows with its token, and the controller serves them (`browse-images.lua`). Public `http(s)` thumbnails, such as station logos and flags, go to the touch screen as they are, as Home Assistant's own app shows them, so the Coordinator does not fetch hundreds of outside pictures per folder. An address with a login, or a query that names a token, signature, key or session, is not shown.

**Why:** this is the documented MSP way, and it renders on every Navigator.

**Alternative rejected:** a Custom Select list in Programming only. It never reaches the homeowner.

### Live progress
**Decision:**
- Project `media_position_updated_at`.
- While the player is playing, a one-second timer sends ProgressChanged with the extrapolated position, capped at the item's length.
- The timer stops when the player is not playing, or when no room has the player selected.

**Why:** the MSP allows ProgressChanged at most once a second, and most integrations do not push position during playback.

### Seek, grouping, sound mode and clearing the playlist
**Decision:**
- Skip back 15 s and skip forward 30 s are Dashboard `<Transport>` buttons with ButtonType CUSTOM. They and the Seek command send `media_seek` with a clamped position. The MSP has no seek, so this is the only room surface.
- Join and Unjoin use a DYNAMIC_LIST of the other suite Media Players whose player reports GROUPING.
- `group_members`, `sound_mode` and `sound_mode_list` are projected and shown in variables.
- Every new control is gated on the matching MediaPlayerEntityFeature bit, added to `media-features.lua`:

| Feature | Bit |
|---|---|
| SEEK | 2 |
| CLEAR_PLAYLIST | 8192 |
| SELECT_SOUND_MODE | 65536 |
| BROWSE_MEDIA | 131072 |
| MEDIA_ENQUEUE | 2097152 |
| SEARCH_MEDIA | 4194304 |
| GROUPING | 524288 |

### Lock user codes
**Decision:**
- Use Lock Code Manager (from the Home Assistant marketplace) when it is installed and manages the lock; the Lock carries no per-integration code tables. Home Assistant has no general lock-code action (only lock, unlock and open; architecture discussion 1000 is open), and Lock Code Manager puts Z-Wave JS, Matter, ZHA, Zigbee2MQTT, Schlage and other locks behind one set of actions, reads each write back from the lock and never touches codes it did not create.
- The Coordinator finds the lock's Lock Code Manager entry, lists its users and runs its actions. A read that needs several Home Assistant requests runs in the Coordinator, which strips every PIN before the result reaches the Lock.
- Map ADD_USER, EDIT_USER, DELETE_USER and REQUEST_USERS (Lock proxy reference, section 67) onto Lock Code Manager's add, change, enable or disable, and delete actions, and set `max_users` through CAPABILITY_CHANGED while it manages the lock.
- Without Lock Code Manager the Users list is empty, and the lock keeps lock control and history.

**Alternative rejected:** mapping each integration's own code actions (zwave_js, matter, zha, schlage). A first version did this; it is per-integration knowledge that Lock Code Manager already maintains, and each integration's actions keep changing.

### Messages on the touch screen
**Decision:** send the MSP DriverNotification event with the same text Lock and Media Player already write to Last Command Result, for room actions only.

## Risks / Trade-offs

- **Data size:** large browse or history results over the Device Link → page on the Coordinator, and cap each page's size and the number of items per request.
- **Navigators render browse screens differently** → qualify on the touch screen and the app, and keep List screens simple.
- **`LOCK_STATUS_INITIALIZE` is undocumented** → verify on the lab controller first, with a fallback that suppresses events.
- **Manual detection can be wrong** when someone moves the lock by hand within the window of a Control4 request → keep the window short and log the match at Trace.
- **Lock Code Manager is a community integration** → the Lock works fully without it, and gains Users only when it is installed and manages the lock; codes are never logged.
- **The lab may lack devices:** no Z-Wave lock, no Music Assistant player → use Home Assistant demo entities and template entities where they exist. Record which claims rest on real devices, and leave those checks open until a real device is available.

## Migration Plan

Every new control is additive and gated on what the device reports, so updating in place keeps existing Programming working. Removed Known limits leave the guides in the same release. Rollback is installing the previous package.

## Open Questions

- The skip amounts (15 s back, 30 s forward) could become properties after lab feedback. That would not change the specs.
