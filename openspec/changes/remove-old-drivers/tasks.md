# Tasks

## 1. Prove the platform first

- [x] 1.1 Prove that the page's own session may remove a device:
  - on the lab controller, add a throwaway driver;
  - open the Coordinator's Quick Setup page through the lab's page host with
    the session token it passes, and send `DELETE /api/v1/items/<id>` from the
    page;
  - verify the answer is `{"status":"Deleted"}` and that a readback no longer
    lists the device.

  Record the result here, with no controller names or tool names. If the page
  session is refused, stop and report to the owner before task 2.

  Result (2026-12-08, lab controller):
  - The page host gives a page the token from the controller's local login
    with Composer's client certificate.
  - The controller's preflight answer allows `DELETE` with an `Authorization`
    header for the origins pages use (`file://`, `null`, a local host).
  - A `DELETE /api/v1/items/<id>` sent with that token and a page origin
    answered 200 `{"status":"Deleted"}`. Director no longer listed the device,
    and a second `DELETE` and a `GET` answered 404 `item not found`.
  - A non-integer id answers 404 with an HTML body, so the adapter must check
    the JSON `status`.
  - A project editor that caches the project kept showing the removed device
    until it reloaded. Task 1.2 settles whether Composer Pro behaves the same.
- [x] 1.2 Owner check in Composer Pro (needs the owner, since only the owner
  runs Composer Pro):
  - remove a throwaway driver through the same request while Composer Pro has
    the project open;
  - record whether the project tree drops the driver without a refresh, and
    whether Composer's own page token is accepted.

  Result (2026-12-08): the owner migrated a legacy Switch in Composer Pro's
  Quick Setup and chose **Remove old drivers**. The button was offered, so the
  page had Composer's controller session; the removal was accepted, the row
  read "Removed from Control4." and the page showed **Done**. Director no
  longer lists the old driver, and the replacement remains. The project tree
  dropped the old driver without a refresh, so the docs need no refresh note.

  If the tree keeps the driver, the result text in task 3.4 tells the
  installer to refresh Composer.

## 2. The Coordinator's per-driver check

- [x] 2.1 Move the row computation in `Upgrade:reviewRemoval` into one
  function, `removalRows(evidence)`, which `reviewRemoval` calls. No behaviour
  changes: every existing removal test in `test_ha_migration.lua` and
  `test_ha_legacy_driver_profile.lua` passes unchanged.
- [x] 2.2 Add `Upgrade:prepareRemoval(id, scope, evidence)`:
  - it refuses while running, with no batch, with recovery required, or with a
    scope that doesn't match `removalScope(self.batch)`;
  - it refuses until every verified record has its testing and reference
    confirmation;
  - it builds the rows and answers `{ id, ready = true }` only when the row
    with that id reads ready;
  - for any other row, or an id not in the rows, it answers that row's state
    and message, or "This driver is not part of the migration";
  - with logging on, it traces the verdict.

  Tests cover: ready original, ready retired mini-app, blocked original (its
  message is returned), unknown id, wrong scope, missing confirmation, a
  running migration, and an original whose Programming changed after the
  last review.
- [x] 2.3 Route `prepare_removal {id, scope}` in `switch-upgrade-page.lua`.
  `review_removal` accepts an optional `removalResults` list and traces each
  entry (id, and status or error kind). A page test covers the
  request-to-reply round trip.

## 3. The page

- [x] 3.1 Add the `removeItem(id)` adapter to the Quick Setup page script:
  - it reads `apihost` and `apitoken` from the page URL and keeps to the same
    origin as `Kit.getJson`;
  - it sends a DELETE only to `/api/v1/items/<integer>`, with
    `redirect: "error"` and a 15 second timeout;
  - it resolves only on an OK response whose JSON `status` is `Deleted`;
  - it rejects with the status or error kind, and never with the token.

  JS tests cover: success, a 403, a 500, a non-JSON body, a timeout, a
  non-integer id refused before any request, and no session.
- [x] 3.2 Show **Remove old drivers** in the removal review when the page has
  a session and at least one row is ready. With no session, the page shows
  today's Composer instruction. Add the button to `switch-upgrade.html`, with
  styles in `commission-ui.css`. JS tests cover both cases and the
  no-ready-row case.
- [x] 3.3 Add the confirmation dialog:
  - it lists each driver to remove by name and room;
  - it says that removal can't be undone in Composer and that a project
    backup restores the drivers;
  - its buttons are **Remove old drivers** and **Cancel**.

  JS tests cover: Cancel removes nothing; the list matches the ready rows; and
  keyboard focus moves into and out of the dialog.
- [x] 3.4 Run the removal:
  - remove one driver at a time, in the order Check removal lists them;
  - for each driver, send `prepare_removal`, then `removeItem` only after a
    ready answer for that same id;
  - show "Removing…" and then the outcome on each row, with the other controls
    disabled;
  - a failed check keeps its message; a refused removal says "Quick Setup
    couldn't remove this driver. Delete it in Composer, then choose Check
    removal.";
  - a 401 or 403 stops the run;
  - finish with `review_removal`, carrying `removalResults`. Its rows and
    `done` decide what the page shows, including **Done** when every driver is
    removed.

  JS tests cover: all removed and done; a mix of ready, failed check and
  refused rows; a 403 stopping the run; and no DELETE without a ready answer
  for that id.

## 4. Documentation

- [x] 4.1 Update the Coordinator's Documentation tab, the device setup guide
  (`documentation/device-setup.md`), the installation manual and the quick
  start:
  - describe **Remove old drivers**, the confirmation and what each row
    shows;
  - keep the Composer Delete steps as the fallback;
  - add the Composer refresh note if task 1.2 needs it.

  `make check` passes, including the manuals check.
- [x] 4.2 Record the template gap in `documentation/template-reuse.md`: the
  page kit exports no authenticated write, so the suite carries the
  `removeItem` adapter until the template provides one. Draft the upstream
  issue text for the owner, but don't file it.
- [x] 4.3 Add an Unreleased CHANGELOG entry for the button. The README picks
  it up in the build, and `make check` passes.

## 5. Verification

- [x] 5.1 Run `make fmt-lua`, `make fmt-md`, `make check`, `make test`,
  `make build` and `make verify`. All pass.
- [x] 5.2 Lab round on the lab controller:
  - migrate a legacy Light and a legacy launcher player with two mini-apps
    through Quick Setup, and confirm testing;
  - choose **Remove old drivers** and confirm;
  - verify the old drivers and the retired mini-apps are gone from the project
    and the migration finishes with **Done**;
  - repeat with one original whose Programming was changed after Check
    removal, and verify that it is kept with its message while the others are
    removed.

  Record the results here, with no controller names, addresses or tool names.

  Result (2026-12-08, lab controller, legacy Switches): a legacy Switch was
  migrated through Quick Setup, its replacement turned the lab helper on and
  off, and testing was confirmed. Check removal marked the old driver ready;
  the removal check answered ready; the page's request (DELETE with the
  controller session) answered `Deleted` and a read of the id then answered
  404; Check removal, sent with that outcome, reported the driver removed and
  the migration done. A second legacy Switch was migrated the same way, and
  Programming was added to its old driver after Check removal: the removal
  check answered blocked with the reason, so no request is sent. With the line
  removed, the check answered ready, and the driver was removed and the
  migration finished.

  Result (2026-12-08, legacy Light and Apple TV player): a legacy Light and a
  legacy Apple TV player with Netflix and Plex mini-apps were migrated in one
  batch. Review flagged the project's missing Plex Universal Minidriver and
  held the player while the Light migrated; once the minidriver was added in
  Composer, the player resumed and both apps moved to HA Media Apps. Check
  removal listed the old player, its two retired mini-apps and the old Light as
  ready. Each was checked again and removed in that order, the player first:
  both mini-apps still passed their checks after it was gone. Every request
  answered `Deleted`, and Check removal reported all four removed and the
  migration done.

## Workflow follow-up

- Pre-merge audit and Codex review on the final head, then merge with the
  owner's OK.
- Archive the change after merge, and remove its branch and worktree.
