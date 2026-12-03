# Tasks

## 1. Test setup and recorded replies

- [x] 1.1 Install Lock Code Manager from the marketplace on a test Home Assistant instance with one entry over two virtual locks, and add two users, one with a schedule condition. Verify both users appear in Lock Code Manager's dashboard and the credential-used event fires for a recorded code use.
- [x] 1.2 Record (with PINs replaced by a fixed test value) the replies the suite will read: the first `subscribe_lock_codes` event, the first `subscribe_code_slot` event, the config entries list, the entry data and a credential-used event, without the test user ID. Save them as test fixtures. Verify the fixtures hold no real PIN.

## 2. Coordinator reads

- [x] 2.1 Add `context.call` and `context.first` to the read context in `Hub:_readData`. Verify with tests that a `fetch` can chain two requests, that `first` unsubscribes after one event, and that a failed request rejects the read.
- [x] 2.2 Add `src/ha/lock-code-manager.lua` with an allowlist shaper for the lock's slots (from `subscribe_lock_codes`) and for one slot's shared locks and name entity (from `subscribe_code_slot`). Verify with tests against the 1.2 fixtures: managed and unmanaged slots, a lock in no entry, shared locks listed, conditional users not active, and no shaped field contains the test PIN.
- [x] 2.3 Add the `lock_users` read (lock domain only) returning managed, the entry title, users and their sync status. Verify the read is refused for other domains and returns managed false with no entry.

## 3. Coordinator actions

- [x] 3.1 Add lock user actions (add, delete, enable, disable, set PIN, rename) that call Lock Code Manager's actions and rename through `text.set_value` on the slot's name entity. Each action reads the lock's slots first and acts only on a managed slot of that lock; add finds the entry from the lock's slots or, for a lock with no slots yet, from the entries list. Verify with tests the exact service data for each, that a slot not on the lock and a PIN that isn't digits are refused before sending, and that Home Assistant's errors come back without the PIN.
- [x] 3.2 Subscribe once to `lock_code_manager_credential_used` when a Users read finds a managed lock, and forward name, operation (`lock`, `unlock` or `unknown`) and credential type to the children of the lock in the event's target as a `notice`. Verify with tests: one subscription for several Locks, events for other locks not forwarded, an unnamed operation is unknown.

## 4. Lock driver

- [x] 4.1 Answer REQUEST_USERS from the `lock_users` read with Snap One's lock_users XML, and send CAPABILITY_CHANGED for max_users (a fixed limit, or 0 when not managed). Verify with tests the XML for active, inactive and conditional users, and an empty list without Lock Code Manager.
- [x] 4.2 Handle ADD_USER, EDIT_USER and DELETE_USER through the 3.1 actions, re-read Users after each, and report failures in Last Command Result. Verify with tests each command's action, the re-read, and that debug output never carries a PIN.
- [x] 4.3 Add the Code used event and LAST_CODE_USER / LAST_CODE_ACTION variables to `drivers/lock/driver.xml`, and use the user's name as the LOCK_STATUS_CHANGED source and the History source for matching changes. History names come from the Coordinator, which reads the code uses Lock Code Manager records on each user's event entity in Home Assistant's history (changed 2026-12-03 from a 50-use list in the Lock's memory, so names survive restarts). Verify with tests the event fires once per report, an unknown operation sets LAST_CODE_ACTION to Used, the source names the user, and changes with no report keep the changed-by source.
- [x] 4.4 Add the read-only **User codes** property: managed or not, shared locks, and slots waiting for the lock. Verify with tests each state's text.
- [x] 4.5 Update the Lock guide (Users, Code used, User codes, Lock Code Manager from the marketplace as optional) and its Known limits, and the CHANGELOG. Verify `make check` passes.

## 5. Plan reconciliation

- [x] 5.1 In `reduce-lock-media-limits`, mark task 6.1 and its native-security "Lock users from Control4" requirement as moved to this change. Verify `openspec validate` passes for both changes.

## 6. Qualification

- [x] 6.1 On a Control4 controller and a Home Assistant instance, add, rename, set a PIN, turn off and delete a user from the Control4 app, unlock with a code, and check Users, History, Code used, User codes and the second virtual lock. Verify each step against the lock-users spec scenarios and that no PIN appears in the Lua output.
- [x] 6.2 With Lock Code Manager removed, verify lock control and History still work and Users answers empty.
- [x] 6.3 Run the audit on the change and fix what pays back. Verify the test suite and `make check` pass.
- [x] 6.4 Show each user's current PIN in Users, read with `reveal` on every Users read (owner's decision 2026-12-03), replacing the 60-second hold. Verify with tests that only Users and the app's own reply carry a PIN, and in testing that Users shows each PIN, a PIN changed in Home Assistant shows on the next open, an add and a PIN change report success, and the Lua output shows no PIN. Done in testing 2026-12-03; the app asks for Users only when Manage Lock opens, so a change made in Home Assistant while it is open shows after reopening it.
- [x] 6.5 Read PINs only for Users and for a change that compares or confirms one, report a change done only once a fresh read shows it, count only the newest Users read, and fail a read whose reply has no slot list. Verify with tests (background read, out-of-order replies, unconfirmed add and delete, malformed slots) and in testing that Users, an add, a PIN change and a delete still work. Done in testing 2026-12-03.
- [x] 6.6 Run the independent UI review of the Lock's new and changed elements (Locks category, User codes, Last Command Result, Manage Lock Users and History content, Code used event, guide) and fix what it finds. Verify: the review is recorded here and the owner checks the visual items in Composer and Navigator. Review 2026-12-03 (source only, no rendered view): History now says "not confirmed" rather than "failed" for a change Home Assistant may have made; a partly made edit says some changes were saved, under the name Users showed; User codes names users not yet on the lock and drops "in step"; a change asked for after a failed read says the read failed; the not-managed text is one shared string; the blank-PIN, name-rule, rename-refusal and success messages and the Code used description are plainer; the guide says "this driver" and what Users offers without Lock Code Manager. Kept: the User codes property name (it is the lock's code status, not the Users tab) and the guide's example reason, which is Lock Code Manager's own wording. The owner checked the visual items in testing 2026-12-03 and found them fine: the Locks category, User codes wrapping and tooltip, the Code used event and its variables in Programming, Users hidden or empty when not managed, and a long History row.

## Workflow follow-up

- A check on a real lock waits for the owner's authorization.
- Archive the change after review and merge.
