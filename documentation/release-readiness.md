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

- [ ] Run the release source and test audit on the candidate. Recheck fixes and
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

### Candidate v2026120904-rc19

Tag `v2026120904-rc19` at commit `5dbe55fe1a353f4470d7f0a8b8e85590a8211d8e`,
checked on 2026-12-09 against Home Assistant 2026.12.0 and HA Gesture Bridge
0.1.4 (tag `v0.1.4`, commit `686b970b00fa30bb366ac6edf01b43569839bff3`). Every
run below used this build. Documentation changed afterwards; runtime code did
not.

- **Archives:** all 48 release assets match their published SHA-256 digests. All
  23 packages are version 2026120904, Home Assistant Connection carries the
  other 22 byte for byte, and the release ZIP holds the same 23 packages and the
  24 manuals.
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
  candidate's file and restarted connected.
- **Update and recovery without Composer:** on Production, with no stable
  release, **Update Drivers** changed nothing. After a change to Prerelease, it
  returned the 15 drivers to this candidate in 21 seconds, with no downgrade.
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

| Package                      | SHA-256                                                            |
| ---------------------------- | ------------------------------------------------------------------ |
| `Control4-HA.zip`            | `5e9a71ad5271d6b51f636c6e1a4aa2f10fe39cbc4c1cc7cc79926c5fe802843f` |
| `Control4.HA.Event.c4z`      | `d31bbb463d50148e2fdcfccf31a8829ec84a383f2631997d06e24885abc15d62` |
| `Control4.HA.Humidifier.c4z` | `0de915577cd8a0ecd411d81483cb037ca6cd003d72d7b45b897f87d87a7badc7` |
| `Control4.HA.Select.c4z`     | `6f3b701fb960149463aac281f1a47c4e3e70d6bc4ec079508d018d236398d5e0` |
| `Control4.HA.Switch.c4z`     | `71ce71f9065c80ccec5f0b8fc25b2e6bc8e4550998d191281c5401cffb96525a` |
| `HA.Alarm.Panel.c4z`         | `64cf3d3be186406f9cae486f126f5c34504d3212172ac8b2bb82f986a1e1095e` |
| `HA.Binary.Sensor.c4z`       | `439bb6028befcd430f185694e9d6400c4c1e690dfa2a9832d73a6e396854698b` |
| `HA.Blinds.c4z`              | `cd64f25c09f88686c445eb1d9ea79b422d11a126a917e5dac1be2072a6768a54` |
| `HA.Coordinator.c4z`         | `e56914fcede621d1eb771ff50250c6ea591c27dc7976d61621ddc9b921ee9c14` |
| `HA.Fan.1-speed.c4z`         | `2742994d2d93fd19a52acff8dcd5c95d85cd69999727aae49f131f1bf0b6fc89` |
| `HA.Fan.2-speed.c4z`         | `692580283de50c1c62312e61b1ac26e48d20433258097ef5009f9ecfb8a64c8e` |
| `HA.Fan.3-speed.c4z`         | `d7550c9858faa889024a26dff2a13f3ce827eeaa7c5398a881b63b4766f0bc91` |
| `HA.Fan.4-speed.c4z`         | `218417738ba9b7eb51c89bfaf6b4b4d62fe19a744a110d3f5c766dd25b35e138` |
| `HA.Fan.5-speed.c4z`         | `b855f5b43092611c6d5ae8be4f47778bc89a5aff69704e8daeaef5a022c42a31` |
| `HA.Fan.6-speed.c4z`         | `aaab0100892815a9a817b947f3c7b5d9d707a544b431c543f43d0074394146ae` |
| `HA.Fan.9-speed.c4z`         | `cf235f6c946061e0ad7550f8a5ea1d0fe4c8a2bb9d8774af06e0d78788d3640b` |
| `HA.Fan.c4z`                 | `68a5d7a5bfecf402269bf229a2d26a540560a0ad092ee07611adf471737ad42f` |
| `HA.Garage.Door.c4z`         | `4361e2329cab53b60ebe05435277d74bfbdb6e9a484e7dd54479ce4507bb4a28` |
| `HA.Generic.Sensor.c4z`      | `6c61b49955fb62f66c148cd8306159153035b54be1d6b31a3fab4bfdf43b9372` |
| `HA.Light.c4z`               | `c69741dc1f387aad6c1dfc5049de965838bc749622335fd6a464837f1862c4d3` |
| `HA.Lock.c4z`                | `a7b283dcb71ec121c0ee66e3acb4666425ef155107322f9603c423295dda10c0` |
| `HA.Media.Apps.c4z`          | `e67fe4a2f59ba6d6d1cf12096dbdfe83dd9d536d5d290255be02fa26e2b63e32` |
| `HA.Media.Player.c4z`        | `b8ac45c9acc457ba9cd47fbd65b4c572fd8c36e78e931ee4fd8abf7eec56701d` |
| `HA.Thermostat.c4z`          | `9f9ac1f4fc00ea7c6f081c0a5d367cd25ec44017464ff7f1abbb7123b5c6ce42` |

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
