# Proposal

## Why

Removing the old drivers is the last manual step of a migration. After **Check
removal**, Quick Setup marks each old driver "Ready to remove in Composer". The
installer then finds each one in the project tree, deletes it, and chooses
**Check removal** again. A legacy Apple TV or Android TV player also leaves its
renamed mini-apps to delete one by one. The owner wants the migration automated
as far as the platform allows (2026-12-08: "I would love a remove old drivers
button").

DriverWorks has no call that removes a device, so this step was left manual. The
controller's web API can remove one: on the lab controller, `DELETE
/api/v1/items/<device id>` answered `{"status":"Deleted"}` and removed the
device with its proxies. Composer opens a driver's setup page with a session
token for that API, so the Quick Setup page can make the call.

## What Changes

- **Check removal** offers **Remove old drivers** when at least one old driver
  is ready. It removes only the old drivers Quick Setup just verified as ready,
  the player's retired mini-apps included.
- Before removing anything, the page shows the drivers it will remove and says
  that removal can't be undone in Composer: only a project backup brings them
  back. Nothing is removed until the installer confirms.
- The drivers are removed one at a time. Just before each removal, the
  Coordinator rechecks that driver the way **Check removal** does. A driver
  that no longer passes is kept, and its row says why.
- After each removal, the Coordinator confirms that Control4 no longer has the
  driver. When every old driver is gone, the migration finishes as it does
  today, and **Done** leaves it.
- If Control4 refuses a removal, for example because the page's session is not
  allowed to remove devices, the row says so. The page falls back to today's
  steps: delete the driver in Composer, then choose **Check removal**.
- A driver whose check fails is never removed, and the page never removes a
  driver the Coordinator didn't just confirm.
- The Coordinator's Documentation tab, the device setup guide and the installer
  manuals describe the button. They keep the Composer steps as the fallback.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `migration-assistance`:
  - The replacement-passes-testing scenario no longer leaves removal to the
    installer.
  - A new requirement covers removing the verified old drivers on request: the
    recheck before each removal, the confirmation, the readback, and the
    fallback when the controller refuses.

## Impact

- **Code:**
  - `src/ha/migration.lua` adds a removal-check action for one driver, which
    reuses the review logic of `reviewRemoval`.
  - `src/ha/migration-cutover.lua` and `src/ha/migration-mini-apps.lua` keep
    their per-driver review rules, called for one driver at a time.
  - `src/ha/switch-upgrade-page.lua` adds the action to the page protocol.
  - `src/ha/switch-upgrade-ui.js`, `src/ha/switch-upgrade.html` and
    `commission-ui.css` add the button, the confirmation and the per-row
    progress.
- **Platform:**
  - The page calls the controller's web API (`DELETE /api/v1/items/<id>`) with
    the session token Composer passes to the page.
  - The template's page kit (`src/lib/ui/page.js`) offers only authenticated
    reads (`Kit.getJson`), so the suite adds a narrow page-side adapter for this
    one call. The template copy is left unchanged.
  - The template gap is recorded, and a matching template change can go
    upstream with the owner's approval.
- **Unknowns, proven before the button ships:**
  - whether the token Composer gives a page may remove a device;
  - whether Composer's project tree drops a device removed through the web API
    without a manual refresh.
- **Docs:** CHANGELOG, the Coordinator's Documentation tab, the device setup
  guide and both installer manuals.
- **Unchanged:** a removal is permanent, as Composer's own Delete is. Undoing
  it still means restoring a project backup.
