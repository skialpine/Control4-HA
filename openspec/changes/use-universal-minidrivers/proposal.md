# Proposal

## Why

The suite ships twelve streaming app drivers (Netflix, HBO Max, Disney+, Plex,
Prime Video, YouTube, Apple TV, Paramount+, Hulu, Peacock, ESPN, Apple Music).
Each is a copy of what Control4 already publishes as a Universal Minidriver
(UM). Control4's driver database has a UM for every one of the twelve, and
hundreds more. It updates them, gives them their own icons, and dealers already
know them.

HA Media Apps already accepts UMs, and on Android TV it now opens them by their
Android TV package. Shipping our own copies adds twelve packages to every
release and keeps a logo pipeline running. It also leaves installers to choose
between our "Netflix" and Control4's "Netflix". The suite never shipped, so no
installed project depends on the twelve drivers.

## What Changes

- **BREAKING (unreleased only)**: The suite stops carrying the twelve app
  drivers and the Custom App. It carries no app driver of its own: every app is
  Control4's UM for it, which the installer adds in Composer when the project
  has none.
- HA Media Apps connects UMs to its free App inputs automatically. It does this
  when Device Setup chooses an app, and when an installer adds a UM to HA Media
  Apps' room in Composer and HA Media Apps is the room's only mini-app switcher.
  When it leaves a UM unconnected, it says which one and why.
- Media Player's Device Setup offers the mini-apps already in the project that
  can open on this player. That means every UM in the project, not only the
  catalog's apps, such as a TV's Netflix UM in another room. A note under the
  list says how to get more: add the app's UM to the room in Composer, then add
  it in Device Setup (HA Media Apps connects it on its own when it is the room's
  only mini-app switcher). For each app chosen, Device Setup:
  - connects a UM of that app already in the room whose output is free;
  - otherwise adds a copy of that UM to the room and connects it. This works the
    same way for additional rooms.
- Device Setup doesn't offer the legacy suite's mini-apps, which the migration
  replaces, or a TV maker's own app drivers, which can't connect to HA Media
  Apps. It also doesn't offer a UM this player can't open: on an Apple TV, a UM
  that is not in the catalog and that Home Assistant doesn't list.
- A UM already connected to another switcher in the same room, such as a TV's
  apps, is never shared. HA Media Apps gets its own copy, so the room never has
  two paths to the same app.
- The app catalog stays in Media Player. It maps each app's name and other names
  to its Apple TV bundle ID and Android TV package, and now to its UM file. A UM
  has no Apple TV ID, so on an Apple TV the catalog is what opens it when Home
  Assistant doesn't list the app. A name an app has only on one platform, such
  as TV for the Apple TV app on an Apple TV, matches only on that platform.
- Release packaging, the Coordinator's carried packages, package identity
  checks, the app driver manuals and the app driver icons are removed for the
  twelve apps and the Custom App. The README, the installation manual and the
  Media Player and HA Media Apps documentation describe UMs instead.
- The guided migration replaces each legacy mini-app instead of keeping it. A
  legacy mini-app works only while the legacy suite's other drivers are in the
  project, so it would stop working once the migration removes them. On the
  same-numbered HA Media Apps input, each gets Control4's UM for the same app,
  found by app name among the project's UMs (Control4 publishes more than 300).
  An app with no UM in the project is the installer's one Composer step: the
  migration names it, by the catalog's name when the catalog knows it, and the
  room, and connects the copy once it is added. The legacy mini-apps then join
  the drivers to remove, and the legacy player is not listed for removal while
  any of its mini-apps lacks a replacement.
- Faults found while qualifying this change are fixed in the guided migration:
  it installs and adds every new driver before moving the first original, sets
  Room Player when it replaces a player that only opens apps, and names the
  replacing Media Player as rooms showed the player.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `native-media`:
  - Modified: "Media Apps for the apps a player has" now uses Control4's UMs
    instead of a driver per service, and the suite carries no app driver. Device
    Setup connects, copies or asks for each chosen app.
  - Modified: "Opening a Media App" opens a UM through the catalog on Apple TV
    and by its own package on Android TV.
  - Added: "HA Media Apps connects mini-apps automatically" and "Each room has
    its own mini-app path".
- `migration-assistance`:
  - Modified: "Every legacy driver has an upgrade or migration path" replaces a
    legacy player's mini-apps with UMs instead of moving them.
  - The two `native-media` requirements it modifies, and this one, come from the
    in-progress `expand-ha-driver-families` change. That change must be archived
    first, so these deltas modify them in the main spec.

## Impact

- Drivers: every `drivers/app-*`, `drivers/app-custom` included, is removed, and
  so is its module `src/ha/media-app.lua`. HA Media Apps (`drivers/media-apps`)
  gains automatic connection. Media Player's Device Setup page
  (`drivers/media-player/www/html/index.html`, `src/ha/media-apps-ui.js`)
  changes its app list and results; this needs a UI review.
- Shared modules: `src/ha/media-apps-setup.lua`,
  `src/ha/media-app-packages.lua`, `src/ha/media-app-catalog.lua`,
  `src/ha/media-apps.lua`, `src/ha/media-launch.lua`,
  `src/ha/installed-suite.lua`, `src/ha/release-install.lua`, `src/ha/hub.lua`,
  `src/ha/consumer.lua`, `src/ha/switch-upgrade.lua`,
  `src/ha/migration-companion.lua`, `src/ha/legacy-migration.lua`,
  `src/ha/legacy-driver-profile.lua`.
- Tools and data: `tools/media_apps.py`, `tools/check_packages.py`,
  `tools/package_identities.py`, `resources/media-apps/` (apps.json gains each
  app's UM file; the twelve icon sets go).
- Tests: `test/test_ha_media_apps.lua`, `test/ha_fixtures.lua`,
  `test/test_ha_additional_migration.lua`, the package and identity tests, and
  the Device Setup UI test.
- Docs: `README.md`, `documentation/manuals/installation-manual.md`, the Media
  Player and HA Media Apps driver documentation, and `CHANGELOG.md`.
- Test projects: the three copies of the suite's app drivers in a test project
  are replaced during testing. No other project runs them.
