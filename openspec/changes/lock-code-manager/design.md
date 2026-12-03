# Design

## Context

- The Lock's Manage Lock screen (`src/ha/lock-manage.lua`) answers History from Home Assistant's history and answers Users, Settings and CustomSettings empty. `drivers/lock/driver.xml` reports `max_users 0`.
- The Coordinator answers child data reads from `src/ha/data-reads.lua`. Each read is domain-checked with allowlisted keys and is either one `rpc` plus a `result` shaper, or a `fetch(context)` that the Coordinator answers itself. `fetch` cannot make Home Assistant requests today, so a read that needs two steps (find the entry, then read it) has no home.
- The hub routes `event` messages to entity subscriptions or the filtered event path (`src/ha/hub.lua`). Nothing subscribes to a Home Assistant bus event for a child yet.
- Lock Code Manager (see proposal) has documented actions for every change, a credential-used bus event, and WebSocket commands that it documents for its own dashboard. Its entities include text entities for names and PINs and sensors for slot state; PIN entities are not read; Users takes PINs from Lock Code Manager's own reply.
- `contract.lockChangedBy` is the single place that turns a changed-by value into a source name.

## Goals / Non-Goals

**Goals:**
- All Lock Code Manager knowledge lives in one Coordinator module, so the Lock only sees a plain users list, actions and events.
- Only a Users read that asks for them returns PINs, for that Lock's Users list or to confirm or compare a change; every other read takes masked data.
- Every write goes through Lock Code Manager's documented actions.

**Non-Goals:**
- Any per-integration code path (Z-Wave JS, Matter, Schlage and others stay behind Lock Code Manager).
- Admin code, lock settings and custom settings (Settings tabs stay empty).
- Creating or editing conditions, or Lock Code Manager entries, from Control4.

## Decisions

### One Coordinator module for Lock Code Manager
Add `src/ha/lock-code-manager.lua`, used by `data-reads.lua`. It finds the entries that list a lock, shapes users and slot status, and builds action calls. **Alternative:** put the calls in the Lock driver. Rejected: the Coordinator owns the Home Assistant connection, and keeping the dependency in one module limits the blast radius if Lock Code Manager changes its WebSocket shape.

### Requests and first events in the read context
`Hub:_readData` adds two functions to the read context: `context.call(message)`, a promise for one Home Assistant reply, and `context.first(message)`, which subscribes, resolves on the first event and unsubscribes. Every lock user read and action is a `fetch` built on them. **Alternative:** a fixed rpc chain declared in the READS table. Rejected: actions branch on what the first read finds (the slot, its entry, its name), which a declarative chain would have to grow a language for.

### Users read from the lock's own slots
Users come from the first event of `lock_code_manager/subscribe_lock_codes` for the lock entity, asked with `reveal` so each slot carries `configured_code`, the PIN Lock Code Manager holds for the user. Recorded masked on 9.0.0, it lists each slot on that lock with slot, name, managed, enabled, active (conditions applied), in_sync, the entry's id and title, and code length, with `code: null`. Reads for changes and History stay masked. The shaper keeps an allowlist of those fields and drops everything else. **Alternatives:** look the entry up first and read it (rejected: two more requests for what one lock read gives); read the slot entities' states (rejected: the PIN text entity holds the PIN in its state).

### Control4 user ID is the slot number, resolved in the Coordinator
Slots are stable in Lock Code Manager, while Control4 user IDs must stay fixed across reads. The Lock sends only the slot. Each action first reads the lock's slots (as above), so it acts only on a managed slot of the child's own lock, and takes the entry id and current name from that read; a slot not found is refused before anything is sent. Rename takes the slot's name text entity from the first event of `subscribe_code_slot` for that entry and slot; the shared-lock list comes from `get_config_entry_data`. A lock that an entry lists but that has no users yet is managed too: Lock Code Manager answers `not_found` only for a lock no entry lists, so its entry is found among `config_entries/get` and `get_config_entry_data`. **Alternatives:** a suite-side ID map (rejected: new state that can drift); passing the entry id from the child (rejected: a child could then act on another lock's entry).

### Writes through documented actions only
Add: `add_user`. Delete: `delete_user` with credentials cleared. On or off: `enable_user` / `disable_user`. PIN: `set_credential` with type PIN. New users go to the lock's entry, found from its existing slots; a lock with no slots yet is found among the entries from `config_entries/get` and `get_config_entry_data`. Each write is followed by a Users re-read, so Control4 shows what Home Assistant reports. Control4 checks that a PIN is 1 to 16 digits, and that a new user has one, with the same limits the Coordinator checks (`contract`): Lock Code Manager reports the configured code's length, not the lock's limits, so the lock's own length limits and duplicate PINs are refused by Home Assistant and its reason, without the PIN, goes to Last Command Result. Debug suppression already covers ADD_USER and EDIT_USER.

### Code used from the credential-used event
The Coordinator subscribes once to `lock_code_manager_credential_used` when a Users read first finds a managed lock, filters by the lock entity in the event target, and forwards as a new `notice` message kind on the Device Link the name and operation to that Lock. The operation is `lock`, `unlock` or `unknown` (always `unknown` for a use recorded with `use_credential`, as on virtual locks); unknown becomes Used. The Lock sets LAST_CODE_USER and LAST_CODE_ACTION, fires Code used, and passes the name as the source of the matching LOCK_STATUS_CHANGED within a short window. **Alternative:** read `changed_by` only. Rejected: most integrations do not set it to a user name.

### max_users through CAPABILITY_CHANGED
`max_users` stays 0 in `driver.xml`; the Lock sends CAPABILITY_CHANGED with a user limit after a Users read finds the lock managed, and 0 again when it is not. Lock Code Manager 9.0.0 allocates slots itself and reports no fixed count, so the limit is a constant set above any lock's slot range. Locks without Lock Code Manager never offer user changes: with `max_users` 0 Manage Lock shows no Users tab, including before the first read. A Home Assistant without Lock Code Manager answers its read `unknown_command`, which counts as not managed. With the limit go `can_add_remove_user`, `can_edit_user` and `can_edit_user_pin`, true when managed, as every Control4 lock driver that manages users declares them (from their driver.xml on Control4's driver site); without them the app reports every add as failed (tested on the lab 2026-12-03). `driver.xml` also declares the three true, beside `max_users` 0: the app needs them from the start, and `max_users` 0 keeps Users hidden until a read finds the lock managed.

### Users shows each user's current PIN
The app reports an add or PIN change as failed unless the reply echoes its own request (USER_ADDED or USER_CHANGED, in the user's slot) and Users then lists that user with the PIN it sent; a blank PIN or a placeholder such as "****" fails (tested on the lab 2026-12-03). The owner also wants Users to show current PINs, as the Schlage app does (decided 2026-12-03). So every Users read asks Lock Code Manager for the PIN it holds for each user, which is the one just set, and the Lock shows it. PINs are read fresh each time Users opens, because they can change in Home Assistant, used for that reply and dropped, sent to the proxy and the Lock with the traced-without-parameters calls, and never saved or logged. The read when the lock is first reported asks for none. The app asks for a PIN on every edit, so an edit with a PIN reads the user's PIN fresh first, and one that sends the PIN Users shows keeps it rather than setting it again. Each change is reported to the app only once a fresh read shows it (with the PIN, when one was set); otherwise History says it was not confirmed. Only the newest Users read's answer counts, and a reply without a slot list fails the read. **Alternatives:** hold only the PIN the app just set for 60 seconds (the first build; replaced: PINs set elsewhere never showed, and it was a second mechanism); a property to hide PINs (rejected by the owner); a placeholder PIN (rejected: tested, the app still fails).

### Refused changes in History
The lock proxy has no notification for a refused change, so the app shows only Failed. The Lock keeps the last 10 refusals, each naming the change and Home Assistant's or its own reason (Lock Code Manager's reasons name no PIN), for a day in memory, places them by time in the lock's History from "Control4 app", and sends History again at once, because the app reads it only when Manage Lock opens. A failed History read still sends the refusals. **Alternative:** a push notification through the project's agent (rejected by the owner: needs setup in each project).

### History source from the same name
Lock Code Manager records every code use on the user's `event.<entry>_<user>_credential_used` entity, with the user's name, the target lock and the operation, and Home Assistant keeps that in its history. The `lock_history` read finds those entities with one `search/related` request for the lock's entry and asks for their history in the same request as the lock's, so names survive restarts and cover the whole 7 days. The Coordinator names each change with the first code use that made it, oldest first and each use once, by one rule in `contract.codeUseMade` that the Lock also uses for the live source (a use up to 15 seconds before a settled change or 2 seconds after it, in its direction; an unknown operation fits either; locking, unlocking and jammed are never named). A use that arrives after the Lock already reported its change is spent on that change, so it names no later one. If Lock Code Manager is missing or any of its requests fails, History lists the lock's changes with their changed-by values. **Alternative:** keep the last 50 uses in the Lock's memory (the first build). Rejected 2026-12-03: names were lost on every restart or update, and History and the live source matched differently.

## Risks / Trade-offs

- [Lock Code Manager changes its dashboard WebSocket shape] → One module, shaper tests against recorded replies, and Users falls back to empty with a User codes message rather than failing the Lock.
- [One entry covers several locks] → User codes lists the shared locks, so the installer knows a change here applies there too.
- [Writes reach the lock later than Home Assistant accepts them] → Users shows Home Assistant's view with sync status in User codes, which names each user still waiting for the lock.
- [A PIN leaks through a new field] → The shaper keeps an allowlist of fields, not a blocklist, and tests assert that only Users and the app's own reply carry a PIN, and that debug output never does.
- [Anyone who can open Manage Lock sees PINs] → The owner's choice, as in the Schlage app; Control4's own app permissions decide who can open Manage Lock.
- [A deleted user's event entity leaves the entry] → Their past uses are no longer found, and those rows show the changed-by value.

## Migration Plan

No migration. The Lock updates in place; without Lock Code Manager it behaves as today. Rollback is the previous Lock and Coordinator build.

## Open Questions

None.
