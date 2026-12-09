# Design

## Context

- **The removal review today.** `Upgrade:reviewRemoval` (`src/ha/migration.lua`)
  builds one row per migrated original:
  - it requires the installer's testing and reference confirmation, stored on
    each record;
  - it matches the page's removal scope to the saved batch;
  - for each original it runs `checkReplacement` with every scene verified,
    then `removalReview` (`migration-cutover.lua`). That confirms the original
    kept its retired name, released its gateway, and has no connections and no
    Programming left;
  - a legacy player adds a row for each retired mini-app
    (`miniApps.removalRows`), ready once its Universal Minidriver is on the
    matching App input and nothing programs it.

  A ready row reads "Ready to remove in Composer." When every row reads
  removed, the batch is deleted and the reply carries `done`.
- **The page today.** `checkRemoval` (`switch-upgrade-ui.js`) shows those rows
  and tells the installer to delete each ready driver in the Composer project
  tree, then choose **Check removal** again.
- **Removing a device.** DriverWorks has no call for it. The controller's web
  API removes one: on the lab controller, `DELETE /api/v1/items/<id>` with a
  bearer token answered `{"status":"Deleted"}`, and the device and its proxies
  were gone on readback. That probe used a token from the controller's local
  login, not the one Composer gives a page.
- **The page's session.** Composer opens a driver's setup page with `apihost`
  and `apitoken` in its URL. The template's page kit (`src/lib/ui/page.js`)
  parses them, but exports only `Kit.apiHost` and an authenticated read,
  `Kit.getJson`. Its internal `api()` helper, which can send any method, is not
  exported. The kit is a template copy and is not edited.
- **The Coordinator owns eligibility.** It reads the project and Programming;
  the page can't. The page owns the session token; the Coordinator has none.
  The removal therefore takes both: the Coordinator says which driver may go,
  and the page removes it.

## Goals / Non-Goals

**Goals:**

- One button removes every old driver the review found ready, with no Composer
  step.
- No driver is removed unless the Coordinator confirmed it ready immediately
  before.
- Every refusal or failure leaves the driver in place, says what happened, and
  falls back to today's Composer steps.
- The migration finishes through the existing path once every old driver is
  gone.

**Non-Goals:**

- Removing anything other than a migration's retired originals and retired
  mini-apps. Replacements, other drivers and rooms are never touched.
- Undoing a removal. As with Composer's Delete, only a project backup restores
  a removed driver.
- Removing drivers from Navigator or anywhere outside the Coordinator's Quick
  Setup page.
- Changing the template's page kit in this repository.

## Decisions

### 1. The Coordinator checks one driver; the page removes it

A new page action, `prepare_removal {id, scope}`, asks the Coordinator whether
one driver may be removed now. The Coordinator:

- checks the scope and the recorded testing confirmation, as `reviewRemoval`
  does;
- builds that driver's current row with the same per-record code
  `reviewRemoval` uses;
- answers `{ id, ready = true }` only when that row reads ready;
- otherwise answers the row's state and message.

The page sends `DELETE /api/v1/items/<id>` only after a ready answer for that
same id. After the last driver, the page runs the existing `review_removal`.
That review confirms each removal on readback (`C4:GetDevices` no longer lists
the driver, so the row reads removed) and finishes the batch when every row is
removed.

To share the code, the row computation in `reviewRemoval` moves into one
function, `removalRows(evidence)`. `reviewRemoval` and `prepare_removal` both
call it, so there is one rule for "ready".

Alternatives considered:

- **The Coordinator removes the device itself.** No DriverWorks call removes a
  device, and the driver has no web API token. Handing the page's token to the
  driver would spread a session secret into driver state and logs.
- **The page removes every ready row from the last review without a
  recheck.** The installer may have changed Programming or connections in
  Composer since that review, and removing a driver that something still uses
  breaks that use silently.

### 2. A narrow page-side adapter for the one write

A suite helper, `removeItem(id)`, in the Quick Setup page script:

- reads `apihost` and `apitoken` from the page URL, as the kit does;
- uses the same origin rule as `Kit.getJson`;
- sends a DELETE only to `/api/v1/items/<integer id>`, with
  `redirect: "error"`;
- resolves success only when the response is OK and its JSON `status` is
  `Deleted`;
- otherwise rejects with the HTTP status or the network error, and never puts
  the token in a message or log.

The template gap is recorded in `documentation/template-reuse.md`. With the
owner's approval, a matching template change can go upstream (for example an
exported guarded write next to `getJson`). This adapter is then replaced by the
kit's call once the template ships it.

Alternatives considered:

- **Edit `src/lib/ui/page.js` to export `api`.** That edits a template copy,
  which the repository rules forbid without the owner's approval and an
  upstream pull request.
- **A generic request helper.** It would allow any method and path. The only
  write this page needs is one item delete.

### 3. Order, confirmation and progress

- **Confirmation.** The button opens a dialog, like the start dialog, that
  lists each driver to remove by name and room. It says the removal can't be
  undone in Composer and that a project backup brings the drivers back.
  **Remove old drivers** confirms; **Cancel** returns to the review.
- **Order.** The drivers are removed one at a time, in the order Check removal
  lists them. Either order is safe: a retired mini-app left after its player is
  removed stays listed with its own check, as it is when the installer deletes
  them in Composer.
- **Progress.** Each row shows "Removing…", then the result. While the run
  lasts, Back, Refresh, Check removal and Remove old drivers are disabled.

### 4. Failures leave the driver and fall back to Composer

- **Coordinator check fails.** The row keeps the check's message, and the run
  continues with the next driver.
- **Control4 refuses.** A non-OK status, an unexpected body, a network error,
  or a timeout of 15 seconds per driver gives the row "Quick Setup couldn't
  remove this driver. Delete it in Composer, then choose Check removal." The
  run continues.
- **Token rejected.** On a 401 or 403 the run stops, because every later
  delete would be refused the same way. The page shows the Composer steps.
- **No automatic retry.** Choosing the button again rechecks and retries.
- **The closing review.** The final `review_removal` is the only judge of
  "removed", so the page never trusts a DELETE answer alone.

### 5. The button needs a session

The button appears only when the page has `apihost` and `apitoken` and at least
one row is ready. A page opened without a controller session, such as a local
preview, shows today's Composer instruction.

### 6. Logging

With Coordinator logging on, the Coordinator logs each `prepare_removal`
verdict (driver id and state). The page sends the outcome of each DELETE (id,
and HTTP status or error kind, never the token) in the next `review_removal`
request as `removalResults`. The Coordinator traces it, so one log shows the
whole run.

## Risks / Trade-offs

- **[Composer's page token may not be allowed to delete]** → The lab probe used
  a local-login token. Proving it with Composer's own token is the first task.
  If Composer's token can't delete, the button never appears in a shipped page
  (decision 5 is extended to a capability check), and the change stops there,
  reported to the owner.
- **[Composer's project tree may not refresh after an API delete]** → The
  owner checks this in Composer Pro during the lab round. If the tree keeps
  showing removed drivers, the result tells the installer to refresh Composer.
  Saving a project from a stale tree could bring a driver back, so this must
  be known before shipping.
- **[A change between the recheck and the delete]** → The window is one page
  round-trip, measured in milliseconds, and the installer is the one making
  changes. The closing review catches anything that still slips through.
- **[Removal is permanent]** → This is the same as Composer's Delete. The
  confirmation dialog says so, and the start of the migration already required
  a project backup.
- **[The adapter duplicates the kit's URL parsing]** → It is about 25 lines,
  kept to one path, and recorded as a template gap with a plan to replace it.
