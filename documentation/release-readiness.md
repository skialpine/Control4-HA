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
- [ ] Show clean installation, restart and reconnect, scene persistence, and a
  suite update and recovery without Composer on a Control4 controller. A run
  counts for the candidate when the candidate's runtime code is unchanged since
  it; record the build each run used.
- [ ] Verify the candidate's archives, provenance, install guide and rollback
  instructions, and list the device families the release supports.
- [ ] Publish the supported Home Assistant and HA Gesture Bridge version pair.
  Confirm the suite works with HA Gesture Bridge absent, and that an installer
  can identify an unsupported HA Gesture Bridge version.
- [ ] Complete the installation, troubleshooting, upgrade and rollback manuals
  and verify the portable setup skill against the published versions.
- [ ] Follow the release's Quick Start on a Control4 controller from a project
  with no Home Assistant drivers to one light controlled from Control4, and
  record any step the manual is missing.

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
