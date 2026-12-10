# Release readiness

Use this checklist for one immutable release candidate. Record the suite tag,
archive SHA-256 values, Home Assistant version, and companion tag and commit.
Attach evidence to each completed item. Recheck affected items if any artifact
changes.

## Feedback releases

The beta prereleases were the feedback builds. Their evidence stays in the
records below; a stable candidate cites it where its runtime code is unchanged
since the run, naming the build each run used.

- [x] Qualify Coordinator, Light and Switch against the original and prototype
  drivers: clean setup, supported in-place upgrades, explicit Switch migration
  and restoration of the prior project.
  [First-demo qualification](first-demo-packages.md)
- [x] Qualify every other family against its predecessors on a Control4
  controller, and say where each family's evidence comes from.
  [Family evidence](audits/family-evidence.md)
- [x] Verify help and controls in the actual Composer and Navigator panes, with
  the independent usability review and the installer's native observations.
- [x] Record timings for common operations with and without the optional
  companion. [Performance contract](performance-contract.md)

## General availability

- [x] Run the release source and test audit on the candidate. Recheck fixes and
  resolve all Critical, High and Medium findings in scope.
- [x] Show clean installation, restart and reconnect, scene persistence, and a
  suite update and recovery without Composer on a Control4 controller. A run
  counts for the candidate when the candidate's runtime code is unchanged since
  it; record the build each run used.
- [x] Verify the candidate's archives, provenance, install guide and rollback
  instructions, and list the device families the release supports.
- [x] Publish the supported Home Assistant and HA Gesture Bridge version pair.
  Confirm the suite works with HA Gesture Bridge absent, and that an installer
  can identify an unsupported HA Gesture Bridge version.
- [x] Complete the installation, troubleshooting, upgrade and rollback manuals
  and verify the portable setup skill against the published versions.
- [x] Follow the release's Quick Start on a Control4 controller from a project
  with no Home Assistant drivers to one light controlled from Control4, and
  record any step the manual is missing.

### Revision 2026-12-09 qualification

Checked on 2026-12-09 against Home Assistant 2026.12.0 and HA Gesture Bridge
0.1.4. Every run below used the same published prerelease build. Afterwards only
documentation and Home Assistant Connection's code changed; the other 22
packages' code is byte for byte the same, and Home Assistant Connection was
checked again in the 2026-12-10 qualification.

- **Archives:** all 48 release assets match their published SHA-256 digests. All
  23 packages carry one version, Home Assistant Connection carries the other 22
  byte for byte, and the release ZIP holds the same 23 packages and the 24
  manuals.
- **Quick Start and clean installation:** on a Control4 controller, every suite
  device and every suite file in the driver store was removed. Home Assistant
  Connection was installed from the release download and connected; the first
  light was added by Quick Setup and switched from Control4, with its State and
  Available variables following. Quick Setup then added one device of every
  family, and Home Assistant Connection installed each driver file itself. The
  manual had no missing step.
- **Control:** Light, Switch, Fan, Blinds, Thermostat, Lock, Alarm Panel, Media
  Player and Humidifier followed in Home Assistant. Sensor, Binary Sensor and
  Event matched Home Assistant's state. Select's command was accepted by Home
  Assistant; the lab's select entity ignores option changes even from Home
  Assistant. Media Apps added Netflix to its room. Garage Door connected;
  driving it needs a wired relay controller.
- **Restart:** each of the 15 device drivers was replaced by the previous
  prerelease's file and restarted connected.
- **Update and recovery without Composer:** on Production, with no stable
  release, **Update Drivers** changed nothing. After a change to Prerelease, it
  returned the 15 drivers to the checked build in 21 seconds, with no downgrade.
- **Rollback:** importing the previous Home Assistant Connection by hand kept it
  connected and left the drivers it carries alone; **Update Drivers** brought it
  back. The update guide now says to turn off **Automatic Updates** before going
  back, since the next check would reinstall the newer release.
- **Scene persistence:** an Advanced Lighting scene set the light to 35% before
  and after the restarts.
- **Reconnect:** after a Home Assistant restart, Home Assistant Connection and
  all 14 devices were connected within 26 seconds, and control worked.
- **HA Gesture Bridge absent:** with the integration disabled, Quick Setup
  listed devices, added a light, and control worked.
- **Unsupported HA Gesture Bridge:** a reply with another contract version is
  reported as "Update the driver and HA Gesture Bridge to compatible versions"
  in Quick Setup and Device Setup, and the requirements name the tested release.
  The hub and selection tests feed a version-2 reply; a live version-2 Bridge
  was not available.
- **Manuals and setup skill:** the Quick Start, Installation Manual chapters and
  setup skill were checked against these versions; the requirements now name
  them.

### Release audit, 2026-12-09

The release source and test audit ran on 2026-12-09, with each High finding
rechecked in the code. Its findings were resolved as follows:

- **Fixed:** Quick Setup and migration failures now name their cause and the
  installer's next step; every Light has the same **ENTITY_ID** variable, and
  its **State** and **Available** variables follow the light; indicator colors
  set from Programming survive a reconnect; the Coordinator's driver file is a
  thin entry point, with its logic in suite modules; an invalid fan **Speed
  thresholds** value is reported; the Quick Setup benchmark runs again; and a
  test no longer uses a real room name.
- **Kept, with the reason:** the connection's own handler wrapper stays, because
  a handler that fails must close the connection so that it reconnects; only its
  comment was out of date. The repository's lab scripts stay as working code, by
  the owner's decision.
- **Out of scope for this release, with the reason:**
  - A schedule preset keeps the cool setpoint Home Assistant reports, rather
    than applying one Home Assistant doesn't report.
  - Media Player's Automatic mode keeps its Apple TV default, which Apple TV
    players without a remote entity rely on.
  - Blinds keep the documented open and close relays; no fault was observed.
  - Code paths for a Switch revision that never shipped are left for a separate
    cleanup.

### Revision 2026-12-10 qualification

Checked on 2026-12-10 against Home Assistant 2026.12.0 and HA Gesture Bridge
0.1.4, on the published prerelease that carries the thin Coordinator.

- **Archives:** all 48 release assets match their published SHA-256 digests, all
  23 packages carry one version, Home Assistant Connection carries the other 22
  byte for byte, and only Home Assistant Connection's code differs from the
  2026-12-09 build.
- **Update without Composer:** a Control4 controller on the Prerelease channel
  installed the release by itself at its scheduled check, and all 20 devices
  reconnected.
- **Home Assistant Connection:** Quick Setup listed devices; a light switched
  off and on from Control4, with its **State**, **Available** and **ENTITY_ID**
  variables correct; diagnostics, **Retry linked device connections**,
  **Disconnect** and **Connect** worked; a property edit reconnected; and
  **Update Drivers** reinstalled the release, with every device connected again
  within a minute.

### Stable promotion, 2026-12-10

The first stable releases were published on 2026-12-10 from the qualified
package set. Their driver code is byte for byte the code the 2026-12-10
qualification checked; only the version number and documentation changed.

- **Archives:** all 48 assets of each stable release match their published
  SHA-256 digests, all 23 packages carry one version, and Home Assistant
  Connection carries the other 22 byte for byte.
- **Production channel:** a Control4 controller running the qualified prerelease
  was set to **Production**. At a scheduled check it installed the newest stable
  release by itself, with no downgrade. Every suite device then ran the stable
  release, and each one that connects to Home Assistant was connected.

HA Gesture Bridge needs a qualified, published release for general availability,
installed from its repository. Its Marketplace listing is its own publication
step and does not block the suite's general availability: the owner decided this
on 2026-12-06, since HA Gesture Bridge has had extensive lab testing and catalog
review timing is outside the project's control. Until the listing is accepted,
the installation guide says to add HA Gesture Bridge from its repository.

## HA Gesture Bridge publication handoff

These steps list HA Gesture Bridge in the Marketplace; they do not gate the
suite. Track them in a separate HA Gesture Bridge change. The integration keeps
the `ha_gesture_bridge` domain and its own release version. The C4 release
record links to the HA change and its evidence.

1. **Validate the candidate.** Record the exact tag and commit, package digest,
   minimum and tested current Home Assistant versions, and supported catalog,
   preparation and gesture contracts. Run the catalog and Home Assistant
   integration validators required at submission time. Attach their results.
   Review the integration and repository metadata, branding, installation and
   support documentation, and upgrade notes.
1. **Qualify the HA release.** In an isolated lab, install the candidate and
   upgrade from the supported previous version. Exercise device discovery,
   gestures and indicators with the referenced C4 candidate. Publish the tested
   artifact and record its tag and digest.
1. **Confirm catalog acceptance.** Record the accepted listing and the version
   offered there. Track submission, acceptance and installation as separate
   evidence.
   [Home Assistant Marketplace](https://www.home-assistant.io/integrations/marketplace/)
1. **Install from the listing.** Start with a clean Home Assistant instance.
   Find HA Gesture Bridge in Marketplace search, install it from the catalog,
   restart Home Assistant, and verify the loaded version and its pairing with
   the C4 candidate. Record the listing, installed version, Home Assistant
   version, and setup and control outcomes. Keep pilot repository-link runs as
   separate evidence. If the catalog delivers a different version, qualify that
   version or correct the listing before the installation guide points to it.
