# Tasks

## 1. Lock control in every state

- [x] 1.1 Keep the last settled `LOCK_STATUS` during locking, unlocking and
  opening. Send "Locking…", "Unlocking…" or "Opening…" as the last action, and
  show the movement in **Lock state**. Verify: a `test/` case for each
  transition checks that no `unknown` is sent and that the description is right.
  On a Control4 controller, Navigator keeps the settled icon while the test lock
  moves. Done (2026-12-02): on a Control4 controller, a lock Home Assistant
  reported locking kept LockStatus locked with "Locking…" as the last action,
  and a jam showed fault. The Navigator icon itself has not been looked at.
- [x] 1.2 Toggle in every state, following the design table: locking → unlock;
  unlocking or opening → lock; jammed → lock; an unknown lock declines, as every
  unknown device does. Verify: a test per state checks the Home Assistant action
  sent, and the test lock toggles from each state testing can produce. Done
  (2026-12-02): on a Control4 controller, Toggle unlocked a locked lock, locked an
  unlocked one, unlocked a locking one and locked a jammed one.
- [x] 1.3 ~~Offer **Open** in Set Lock State.~~ Removed (2026-12-02) with Set
  Lock State: the maintainer chose the Lock proxy's own Lock, Unlock and Toggle
  over a device-specific command that repeats them, and Migration moves the
  Chowmain Lock's Set Lock State steps to those actions. Unlatching returns if
  installers ask for it.
- [x] 1.4 ~~Add an optional **Code** to Set Lock State.~~ Removed with Set Lock
  State (2026-12-02); every request uses the saved Lock Code. A test traces a
  lock request at Trace with Log Mode on and fails if the saved code appears.
- [x] 1.5 Update the Lock guide and its Known limits for 1.1–1.4, plus the
  CHANGELOG. Verify: `make check` passes, and the Known limits list only the
  Control4 limits: four status values and the battery badge. Done (2026-12-02):
  the Lock is new in this release, so the CHANGELOG's new-driver line covers it
  and gets no separate line.

## 2. Who changed the lock

- [x] 2.1 On a Control4 controller, check whether `LOCK_STATUS_INITIALIZE` updates
  the status without firing Locked, Unlocked or manual events. Record the result
  in this task. Verify: Programming on each event shows no runs after a driver
  restart. Done (2026-12-02): yes. With Programming on the Lock's Locked event
  switching a test switch, restarting the Lock driver alone set the status (last
  action "Initial State") and fired nothing; a real lock in Home Assistant fired
  it, and a moving notice with an unchanged status did not.
- [x] 2.2 Send `MANUAL` and `SOURCE` with each settled change, by matching
  pending Control4 requests within a short window. Use `changed_by` in the
  description when Home Assistant reports it. Send the first snapshot after
  start or reconnect as initialization, or suppress its events if 2.1 failed.
  Verify: tests for a Control4 request, a manual change, a change outside the
  window, and start and reconnect. On a Control4 controller, changing the test lock
  in Home Assistant fires "Locked manually", and locking from Control4 does not.
  Done (2026-12-02): on a Control4 controller, locking in Home Assistant fired
  Locked manually, and locking from Control4 did not. Loss of the lock also sets
  unknown quietly. Changes from the Home Assistant app or automations count as
  made at the lock, since only Control4's own requests are known.
- [x] 2.3 Document the manual events in the Lock guide's Programming paragraph.
  Verify: `make check` passes. Done (2026-12-02).

## 3. Media Player: progress, sources, seek, grouping and modes

- [x] 3.1 Project `media_position_updated_at` and advance ProgressChanged once a
  second while playing, capped at the item's length. Stop when the player is not
  playing or no room has it selected. Verify: fake-clock tests for playing,
  paused, a new report and end of item. On a Control4 controller, the bar moves
  during playback on a player that pushes no position. Done (2026-12-02):
  fake-clock tests cover playing, paused, a new report and the end of the item.
  The test player carries the time Home Assistant read its position; on a
  touch screen the bar sat where the last report plus the time since puts it.
- [x] 3.2 Make **Select Source** a list of the player's sources. Verify: a test
  lists the sources from a player's `source_list`. In Composer the action offers
  the test player's sources, which needs your look in Composer. Done
  (2026-12-02): tested; the list in Composer awaits your look.
- [x] 3.3 Add skip back 15 s and skip forward 30 s Dashboard transport buttons
  and a **Seek** action. Gate them on SEEK and clamp to 0 and the item's length.
  Verify: tests for gating and clamping. On a Control4 controller the buttons
  appear for a seekable player, move playback, and are absent for one that
  cannot seek. Done (2026-12-02): tests cover gating and clamping. On a Control4
  controller Seek reached Home Assistant, but every demo player there fails
  `media_seek` inside Home Assistant, so a seek that moves playback needs a real
  player. On a touch screen the skip buttons appear beside Pause and Stop,
  and a press reaches Home Assistant.
- [x] 3.4 Add **Join** and **Unjoin** actions, gated on GROUPING, with a list of
  other suite Media Players that can group. Add a group variable from
  `group_members`. Verify: tests, plus a test join of two demo players shown in
  both group variables. Done (2026-12-02): on a Control4 controller, Join grouped
  the demo Walkman and Kitchen players, the leader's Media group listed both,
  and Unjoin split them. The demo lists a group only on its leader, so a player
  that can group but lists none shows itself.
- [x] 3.5 Add a **Sound Mode** action and a current sound mode variable
  (SELECT_SOUND_MODE), and a **Clear Playlist** action (CLEAR_PLAYLIST). Verify:
  tests for gating and the Home Assistant actions sent, plus a test check on a
  demo player that reports sound modes. Done (2026-12-02): on a Control4
  controller, Sound Mode set Movie and Media Player showed it; Clear Playlist
  was accepted.
- [x] 3.6 Send the MSP DriverNotification with the Last Command Result text when
  a room action fails. Verify: a test, and a touch screen shows the
  message for an unknown source. Done (2026-12-02): tests cover an unknown
  source and a refused request from a Navigator, and that Programming failures
  stay in Last Command Result. On a touch screen a refused skip shows Home
  Assistant's rejection with an OK button. The first test found that the skip
  buttons bypassed the notice; now fixed and tested.
- [x] 3.7 Update the Media Player guide and its Known limits for 3.1–3.6, plus
  the CHANGELOG. Verify: `make check` passes. Done (2026-12-02).

## 4. Requests that return data

- [x] 4.1 Add a Coordinator operation that runs a Home Assistant WebSocket
  command or a `return_response` service for a child driver. Return the result
  in bounded pages over the Device Link, with a timeout and an error status.
  Verify: Coordinator tests for success, paging, an oversized result, a timeout
  and a Home Assistant error. A child test checks the page reassembly. Done
  (2026-12-02): the `data` operation runs only the reads the Coordinator lists
  (media browsing and the Music Assistant queue so far), each on the child's own
  entity, and sends the result in pages of at most 12 KB, up to 256 KB in all.
  Larger results are refused as too large; Home Assistant has 20 s to answer.
  Tests cover success, paging with characters split across pages, an oversized
  result, a timeout, a Home Assistant error and refused reads; the child
  reassembles the pages through the real consumer. The allowlist lives only in
  the Coordinator, so the 20 child packages it carries grow by little (6 KB in
  all). On a Control4 controller the updated suite kept the Lock and Media Player
  working.

## 5. Browsing, search and the queue

- [x] 5.1 Add MSP Tabs and List screens for Browse, Favorites and Sources. Each
  appears only when the player reports BROWSE_MEDIA, or sources for Sources.
  Fill them through DataCommand and `DATA_RECEIVED` with paging, and play an
  item with `play_media`, using `enqueue` when supported. Verify: tests for the
  screen XML, gating, paging and the play request. On a touch screen and
  app, browse a demo player's library and play a favorite.
  Done 2026-12-02: the test MPD player browsed Radio Browser and played a
  station on the touch screen. No test player has a favorites folder, so
  favorites are covered by tests only.
- [x] 5.2 Serve browse thumbnails through the controller using the existing
  artwork path, never exposing Home Assistant URLs. Verify: tests check that no
  Home Assistant URL or token appears in screen data, and the test browse shows
  artwork.
  Done 2026-12-02: integration logos came through the controller and Radio
  Browser flags loaded as public pictures on a touch screen.
- [x] 5.3 Add search through `media_player/search_media` for players with
  SEARCH_MEDIA, using the MSP SEARCH and SEARCH_FILTER parameters. Verify:
  tests, plus a test search where a player supports it; otherwise record that no
  test device does.
  2026-12-02: the touch screen shows search for a Media Player bound to a Music
  Assistant player, whose entity reports SEARCH_MEDIA; a search listed results
  and tapping one played it.
- [x] 5.4 Show the queue for Music Assistant players through `get_queue` with
  the playing item marked, and play an item through `play_queue_item`. Verify:
  tests with a recorded `get_queue` response, plus a check on a Music Assistant
  player. Mark the check open until one is available for testing.
  Done 2026-12-02 on Home Assistant 2026.12.0: a touch screen listed the
  playing item and what plays after it, with pictures. Home Assistant before
  2026.12 returns only the playing and next items, which tests cover. Choosing
  an item needs Home Assistant 2027.1; on 2026.12 the room showed the message
  that says so.
- [x] 5.5 Update the Media Player guide, Known limits and CHANGELOG for 5.1–5.4.
  Verify: `make check` passes, and the Known limits list only the Control4 and
  Home Assistant limits: no native seek bar and no room grouping in Control4; no
  queue outside Music Assistant in Home Assistant.
  Done 2026-12-02: the guide covers browsing, search and the queue with their
  Home Assistant versions, and Known limits list only those three.

## 6. Lock users and history

- [x] 6.1 Moved (2026-12-03) to the `lock-code-manager` change, which plans and
  tracks lock users.
- [x] 6.2 Answer REQUEST_HISTORY with the lock's recent changes from
  `history/history_during_period`, newest first, with time and source. Verify:
  tests with a recorded history response, and the test lock's history appears in
  Control4. Done 2026-12-02: Manage Lock › History in the app listed the test
  lock's changes with time and source. History lists settled states only
  (locked, unlocked, open, jammed); the app shows Users and Settings tabs
  whatever the capabilities say, so Settings gets an empty reply.
  A real lock's week of history, read only on 2026-12-02: its hourly
  refresh resets changed_by to "unknown"; History keeps the change's own
  source, and sources are capitalized ("Thumbturn").
- [x] 6.3 Update the Lock guide, Known limits and CHANGELOG for 6.1–6.2. Verify:
  `make check` passes. Done 2026-12-02; the guide also explains the Door Lock
  connection the app needs to list a lock, and Manage Lock (press and hold).

## 7. Qualification

- [x] 7.1 Run the independent UI review of the new Lock and Media Player
  surfaces on a touch screen and app, and fix what it finds. Verify: the
  review is recorded here. Review 2026-12-03 (source only, no rendered view):
  Seek in Programming on a player that cannot seek now says so in Last Command
  Result, as the guide promises; the current source in Sources is marked
  "Current", not "Playing"; queue items over an hour show hours; the browse
  permission error is plainer; the Media Player guide says the skip buttons need
  something with a known length, and the Lock guide says unknown shows only when
  the lock is moving as the driver starts. Kept: "Home Assistant" as the source
  of a change no one is reported for (it is what Home Assistant knows), queue
  rows that explain Home Assistant 2027.1 is needed, entity IDs in Media group
  and the popup title. The owner checked on a touch screen 2026-12-03 that a
  player that cannot search shows no search button and one that can shows it.
  In Composer the same day the owner found Seek's Seconds a typed number box,
  and the Sound Mode list showing the player's modes, also with the player off.
  The Source list was empty for a test player that reports no sources, so the
  guide now says the list holds the sources Home Assistant reports. Not checked:
  Programming saved with a typed source, as no installation has the earlier
  Select Source.
- [x] 7.2 Update in place an existing Lock and Media Player with Programming on
  their current actions and events, and confirm that the Programming still runs
  and the new controls appear. Verify: the test results are recorded here. Done
  2026-12-03 on a Control4 controller: a Lock and a Media Player from the suite
  before this change had Programming on the Lock's Lock jammed event that locked
  the lock and paused the player. A jam in Home Assistant ran it. After updating
  both drivers in place, the same jam ran the same Programming again. The Lock
  then listed the Code used event, the User codes property and its user
  capabilities, and the Media Player's new Sound Mode action changed the
  player's sound mode in Home Assistant.

## Workflow follow-up

- PR #23 adds today's Known limits. Merge it first; groups 1, 3, 5 and 6 then
  shrink those lists.
