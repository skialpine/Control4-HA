# Prototype cleanup through template libraries

Reference revisions: Light/Switch `86441f1cfdf4ba60f054890444241e4a36d06b8c`,
Coordinator `9102878246e6fe670367d6efc3ed82db2bcc7b5c`. This is a replacement
map for the new suite, not authorization to distribute unlicensed prototype
code.

| Prototype responsibility                                                              | Template implementation to use                                                                      | HA-specific code that remains                                                |
| ------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------- |
| `light/scenes.lua` and scene/ramp handlers in `light/driver.lua`                      | `lib.light.scenes`, `.motion`, `.buttons`, `.settings`, `.oncolor`, `.groups` behind `lib.light`    | Adapter service translation and confirmed HA reports                         |
| Light native capability/brightness/color notification helpers                         | `lib.light.proxy`, `.caps`, `.color`, `.range`                                                      | HA capability mapping and connected-target facts                             |
| Custom event, binding, variable and condition allocation                              | `lib.events`, `lib.bindings`, `lib.values`, `lib.conditionals`                                      | Stable semantic keys and declared gesture identities                         |
| Direct lifecycle callback dispatch in each driver                                     | `drivers-common-public.global.handlers` and `lib.utils`                                             | Retired lifetime/selection checks around HA callbacks                        |
| Raw timer handles and repeated timer bookkeeping                                      | `drivers-common-public.global.timer`; Light-owned timers for lighting                               | HA request timeouts and bounded reconnect policy                             |
| Coordinator `GetFile`, transfer handling and ad hoc request callbacks                 | `lib.http`, `deferred`, `lib.redact`                                                                | Authentication, origin restrictions and HA result correlation                |
| Coordinator `module/websocket.lua` and socket framing                                 | Template-vendored `drivers-common-public.module.websocket`                                          | HA authentication/subscription protocol, membership ownership and recovery   |
| Hand-written property updates and advanced visibility in `module/property_screen.lua` | `lib.utils.UpdateProperty`, `lib.ui.tab-properties`, `lib.ui.page`, combobox/color/pickgrid widgets | Family/capability visibility policy and one shared catalog                   |
| `module/connected_light.lua` XML parsing, color conversion and native publishing      | XML helpers, `lib.light.color` / `.range`, `lib.light` native output                                | Explicit App Control Link resolution and watched target transport adapter    |
| Custom `module/button_link.lua` output/hold work                                      | `lib.light` link/hold behavior and persistent `lib.bindings` for additional declared buttons        | Gesture freshness, sequence/session validation and release on source loss    |
| Coordinator `InstallDrivers` and homegrown deployment sequencing                      | `lib.companions`                                                                                    | Explicit selected-device preview, room/name decisions and rerun records      |
| Per-driver update checks and settings                                                 | `lib.github-updater`, `lib.update-settings`, `lib.driver-filenames`                                 | One Coordinator operation, complete-manifest checks and recovery bookkeeping |
| Prototype Python build scripts and Base loader/submodule                              | Copier Makefile, preprocessor, dependency discovery, driverpackager and package tools               | Small suite-specific integrity/inventory/release checks                      |
| Prototype `module/json.lua`                                                           | Template `JSON.lua` with its supported strict null/array options                                    | Boundary schema checks; never lose null/object/array distinctions            |

`lib.http` and WebSocket helpers supply transport mechanics, not ownership of HA
selections or authorization to broaden queries. `lib.companions` deploys and
binds but does not establish programming-transfer support. The updater provides
download/reload mechanisms; suite manifests and lifecycle recovery still need
their own tests. A generic cache cannot replace revision checks for the shared
HA catalog.

The Coordinator saves migration state through `lib.persist`. Its cache can
return a pending write, and `flush` dispatches pending values without confirming
that Director stored them. The gateway cutover checkpoint includes the scene
attempt so the same durable batch can verify the approved plan later. Before
removing original scene members, migration verifies that plan and a separate
removal intent in Director storage. The migration fixture covers a readback
still showing the gateway checkpoint, an unavailable intent, a changed saved
plan, and a restart during removal. A decoded checkpoint can lose the JSON
object markers on empty scene and group maps. The proof canonicalizes those
empty maps and still compares the remaining checkpoint data exactly.

### Stored-data migrations

The template's `lib.persist` runs one-time data migrations declared in a
driver's `src/migrations.lua`: each entry maps a storage key to a function that
converts the stored value to the new format on the first read after the driver
starts. The suite has none yet, because none of its stored formats has changed
since the first beta: later releases only added keys. The one earlier
conversion, for the migration checkpoint's renamed settings field, was removed
before the first beta. Predecessor data from BP and legacy drivers lives in
Properties, Variables and `PersistData`, outside this library, so it remains the
job of the retained identity startup code.

Use a persist migration for every change to a suite storage format, instead of
converting in the code that reads the key. The pinned template includes
[template PR 258](https://github.com/finitelabs/control4-driver-template/pull/258),
so a migration that finds the value already in the new format leaves it
unwritten. Each migration runs at every driver start, so it must accept data
already in the new format.

### Template features the suite does not use

A review of the pinned template (v0.10.7) records why the suite leaves these
features out:

- **Persist migrations**, described above: none is needed yet.
- **Dynamic conditionals** (`lib.conditionals`). Every state a condition would
  test, such as a selected option, the last event type, a reading or
  availability, is already a driver variable, and Composer Programming tests
  variables directly. Declaring them again as conditionals would add persisted
  IDs to keep for no new condition.
- **Redaction** (`lib.redact`) of Home Assistant messages. Their content is
  entity state, which is never logged, so trace logging names a message's type
  and id only.
- **The combobox** (`Kit.combobox`) for the device picker. Device Setup's picker
  shows each device's area, description and Home Assistant control, matches an
  exact entity ID, pages a long list and confirms with **Apply**. The combobox
  picks on a click from one-line labels, so it would drop those details.
- **`Kit.call`** for the migration pages. It takes the next push of the answer
  command, while the migration pages match each answer to its own request ID and
  token, so a late answer to a request that timed out, or a status push, is
  never taken for the current one. They also retry a read once and give a
  migration start longer to answer.
- **Demo mode** for the pages. Each page would need a demo answer for every
  driver reply, a second copy kept by hand. Pages are reviewed against a driver
  on a controller instead.
- **Dynamic events through `lib.events` for every gesture.** Event and Select
  options and new gestures use `lib.events`. A gesture that keeps an original
  Light's event ID declares and fires that ID itself. A retired tap gesture's
  event is deleted from Composer while its stored record keeps the ID reserved,
  so old Programming never meets a reused ID. A gesture fires its stored ID
  directly rather than looking it up on each press.
- **The variable browser** (`lib.ui.devices`, `variables.js`), **collapsing
  groups**, **split buttons**, **picture grids** and **the color picker**. No
  suite page inserts variable tokens, folds groups, offers a second action on a
  button or picks a picture. Indicator colors come from the fixed set the device
  supports, so they are a list rather than a free color.
- **DriverCentral licensing and the Support Code** (`lib.drivercentral`,
  `lib.support-code`). The suite builds only the open-source distribution.
- **Shared update settings** (`lib.update-settings`). Only the Coordinator
  offers update settings, so there is no other item to keep in step.

The suite uses the rest: bindings, companions, events, logging, persist, values,
utilities, the LRU cache (retired gesture sessions), HTTP and WebSocket, the
GitHub updater and its driver file list, the light and thermostat libraries with
their proxy capability reader, and the page kit with page parameters and the
properties tab.

Values write-behind and the clean-build check are in use. Device drivers write
variable values to controller storage at most once a minute and flush them when
the driver stops, and CI runs `make verify-clean` after the suite build.

The HA connection waits for the template WebSocket deletion callback before
reusing a probed URL. Virtual-clock tests cover automatic and manual port
selection while exercising the template's socket cache.

The GitHub updater extension stages archives and waits for Director to accept
each child reload. The Coordinator checks the resulting revision by calling each
child's live UIRequest handler through the template helper. The running
Coordinator verifies its own revision after reload. The template's OSS GitHub
updater leaves scheduling to the calling driver. The Coordinator's Actions check
runs on request, and Automatic Updates controls scheduled runs.

Use the template test shim, virtual clocks, Light conformance kit and existing
library tests. Translate prototype behavioral tests into adapter/contract tests
without carrying forward a second scene engine, property framework, transport
stack or Base compatibility layer.

The Light library owns its motion and report deadlines. The Switch uses the
template's one-shot timer and native UI Button notifications because it has no
Light motion engine. Both adapters use the shared HA load command module for
service outcomes and exact selected-state reads. Device Setup uses the same
scoped read for either family's recovery action.

The pinned Composer Kit uses each option value as its display text. The shared
property renderer accepts optional `choice_labels` to display the resolved
target's name while preserving the value used by the property's normal save
handler. Light and Switch use this for Button behavior.

Director can keep the package name when `lib.companions` adds a Garage Door with
relay and contact bindings. Quick Setup uses the template `RenameDevice` helper
on the exact new instance if it still shows that name, then verifies the name
and the room through its normal project readback.

The pinned Light library currently needs two local corrections before the
adapters can rely on it: explicit logical power intent on commands and permanent
destruction. Record their changed files and hashes in the provenance inventory;
keep their API changes additive and independently tested for a later template
update. Do not replace an available library simply because it needs a narrow
fix.

## Template updates

1. Read the current commit from `provenance/template-lock.json` and select the
   new upstream tag and commit. Review the full old-to-new diff, including
   `example-driver/drivers/example_light` on every update. The example lives
   outside the files Copier renders into this project.
1. Render or update from the selected tag using the current
   `.copier-answers.yml` options. Review the merge against the previous template
   base. Preserve the suite's package, proxy and binding IDs and its saved
   programming and settings.
1. Import each applicable example-driver fix into the matching suite adapter or
   shared library and carry over its regression coverage. Keep native proxy
   settings, groups, scenes and keypad behavior in `lib.light`. Implement the HA
   transport and connected Control4 target through the adapter. Record the
   upstream commit, the destination and tests for each fix and the reason for
   any skip. Record an empty example diff when there is none.
1. Update the generated Copier answers, the template lock and provenance hashes.
   Run `make check`, `make test`, `make suite-build`, `make suite-verify` and
   `make suite-verify-first-demo`. Rehearse affected native behavior on the
   approved controller and record the result with the tested archive revision.

From a checkout of the upstream template, use the exact old and new revisions:

```sh
git diff OLD_REVISION NEW_REVISION -- example-driver/drivers/example_light
git log OLD_REVISION..NEW_REVISION -- example-driver/drivers/example_light
```

### v0.9.111 to v0.9.112

The example directory diff is empty. The upstream library update leaves unset
keypad colors absent and retains colors supplied by the proxy or saved settings.
Its conformance change was imported. The suite's connected adapter now delegates
only target control after the library handles settings, membership, group
synchronization and reads. The connected Light test covers keypad color
persistence, both group routes, ramp distance and avoiding a command echo to the
same group.
[Upstream keypad fix](https://github.com/finitelabs/control4-driver-template/pull/238)

### Example Light variable restoration

Upstream PR #240 adds `values:restoreValues()` to the example Light's
`OnDriverInit` so the `Connected` variable keeps its programming ID across a
Director restart. The suite already performs that restore in
`ha.foundation.init` during `OnDriverInit`, before the Light proxy writes
`Connected` in late initialization. The foundation restart test now checks the
original variable ID with and without the newer Director rename API.
[Upstream example fix](https://github.com/finitelabs/control4-driver-template/pull/240)

### Group driver member-count hook

Upstream PR #239 adds `Group:onChange(fn)` for drivers that own a group through
`lib.light.group`. The callback receives the online and total member counts. HA
Light participates through the kit's member-side `lib.light.groups` and can also
use an existing Control4 group as a connected target. Neither role reads the
group owner's internal membership tables. The separate Light Group project owns
its member handling and already publishes a change callback with on-count and
synchronization status.
[Upstream group hook](https://github.com/finitelabs/control4-driver-template/pull/239/files)

### Advanced Lighting Scene IDs

The pinned library accepts scene ID zero. The suite's added range guard excluded
it, so the controller could save its first scene but the Light ignored its
activation. Retain the template's zero-based ID contract when validating
incoming IDs. The Light adapter regression test saves and activates ID zero
after a cold read.

### Native Brightness On Mode

The pinned `example_light` and Light Group profiles both enable `defaultOn` and
`onModes`. The suite originally enabled only `onModes`. The the controller
Composer screen showed a Default On Brightness spinner where Light Group showed
Preset and Previous Level choices. Revision 2026-11-18 adds the template's
`defaultOn` profile option. The package verifier requires the native On mode and
default-on capabilities. The adapter test confirms that an ordinary HA On with
remembered brightness and an unset Control4 mode still leaves brightness to Home
Assistant. Explicit On presets have their own test.

The controller reported both brightness mode flags enabled and supplied a
Previous On preset for a fresh test copy of the same driver. Its existing
BP-upgraded Light reported both flags disabled. A later experiment sent the
flags through `DYNAMIC_CAPABILITIES_CHANGED`, and the existing proxy continued
to report them disabled. Revision 2026-11-18 removes that notification change
and retains the template profile. Applying it in Composer also left both flags
disabled on the existing proxy. Director later reported both flags enabled after
a controller reboot, and Composer showed both controls on the existing Light.

Both published driver sources use the template's same brightness notification
path. They also use the same two inputs for preset edits. A single
`SET_PRESET_LEVEL` packet updated the Default On fallback and left the active
preset level stale until the proxy's follow-up `UPDATE_BRIGHTNESS_PRESET`. Keep
those values in sync in the shared settings library. The regression exercises
both edit commands, ordinary On and the preservation of a different On mode. The
controller's complete native command sequence already includes the follow-up.

An upgraded Light can expose Default On Brightness without a named On mode. The
template already chooses its saved fallback level in that case. The HA adapter
now passes that level through when the proxy supplied it. An On with no usable
proxy value still leaves the remembered level to Home Assistant.

The stock `example_light` on OS 3.4.3 reported a target of 65535 while fading to
its 55% Default On preset. The upstream fix in `0f02a91` sends the numeric
brightness target during the fade and sends the preset ID once the light
settles. This replaces the suite's built-in-only workaround. The suite imports
the measured proxy behavior in `test/light_proxy_fake.lua` and tests Off,
Default On, Previous Level and a custom preset through the HA adapter. Before
the backport, the fake proxy held 37% throughout the requested fade to 64% for
the custom preset. With the fix it showed 64% and reported preset 42 on landing.

[Upstream fix #242](https://github.com/finitelabs/control4-driver-template/pull/242)

### v0.9.112 to v0.9.114

Tag v0.9.114 includes the fade fix and its proxy fixture updates. The rendered
group library also adds `Group:onChange` from PR #239. HA Light uses the member
side of the library, so it needs no subscription to the group owner's callback.
The only example diff is PR #240's variable restore in `OnDriverInit`. The suite
foundation already does that work, and its restart test covers stable variable
IDs. The upstream lighting suite exercises the new callback, proxy fixture and
fade behavior.

The suite's Light settings regression found that a removed brightness preset
could still supply the active On level when Director includes `LEVEL` on the
removal. The suite clears that selected ID and ignores the removal's level.
Re-selecting the same mode preserves the level reported by the proxy, while a
new mode with an uncached preset cannot inherit a different preset's level. The
packaged two-VM test exercises addition, editing, removal, stale stored values,
and rate persistence. Recheck these behaviors when adopting the next template
pin.
[Upstream issue #244](https://github.com/finitelabs/control4-driver-template/issues/244)

### v0.9.114 to v0.9.116

The `example-driver/drivers/example_light` diff is empty. Both intervening
changes arrive through the template libraries and tests.

- PR #245 keeps the live brightness preset removal fix and adds cleanup when
  startup setup names a preset that is absent. It also checks the preset origin
  before resolving a stored device color. The suite uses that same lookup for
  App Control Links. Tests cover Default On after restart and ID reuse,
  coordinate-only and preset color routing, and Color Agent ID collisions in
  direct and linked modes.
- PR #243 declares the restore phase for bindings, events and values and tests
  each driver's startup in a fresh Lua VM. The shared foundation restores
  bindings early alongside values. Light and Switch restore their saved
  programming events in late initialization. Device Setup still retires the old
  extra tap events, and prototype Light events use IDs outside the library's
  cleanup range.

Revision 2026-11-19 passed source checks and the packaged suite, including the
two-VM Light settings readback. The independent review exercised a saved
double-tap event during startup before Home Assistant connects on both driver
fixtures and confirmed the retired fourth-tap row stayed hidden. Native Composer
checks for preset removal, Color Agent selection and the Programming list remain
pending.

[PR #243](https://github.com/finitelabs/control4-driver-template/pull/243) ·
[PR #245](https://github.com/finitelabs/control4-driver-template/pull/245)

### v0.9.116 to v0.9.117

The `example-driver/drivers/example_light` diff is empty. PR #246 adds
`Group:dissolve()` to the group-owner library. The owner calls it when its
driver is deleted so each member receives `LIGHT_GROUP_LEAVE`. The regression
checks that every member receives one notice and that later commands reach no
member.

The render updates `src/lib/light/group.lua`. HA Light uses the member-side
`lib.light.groups`, and its connected adapter can target an existing Control4
group. The suite has no group-owner driver to wire to `Group:dissolve()`. The
existing connected Light and conformance tests cover receiving
`LIGHT_GROUP_LEAVE` and resuming individual control. The pinned template's
lighting tests also exercise its new group deletion regression.

[Upstream group deletion fix](https://github.com/finitelabs/control4-driver-template/pull/246)

### v0.9.117 to v0.9.119

The `example-driver/drivers/example_light` diff is empty. The Coordinator uses
the updated WebSocket library, which echoes the ping payload in its pong. The
upstream `test_websocket.lua` cases cover empty, split and interleaved pings and
retain the HA upgrade and teardown regressions.

Quick Setup uses the template's `InstallDrivers` before the existing
`addSelected` flow when the installer confirms creating a device whose file is
missing. It keeps the suite's exact room, binding and selection readbacks.
Installed project drivers continue through the Coordinator's release checks and
saved update plan. The template installer and the release plan share the same
Director reload request and acknowledgment handling.

The template's embedded-driver setting takes source folder names, while the
packaging recipe assumes those names are also the published archive names. The
recipe resolves them from each `driver.c4zproj`. The build checks that the
Coordinator carries the same archive bytes as the standalone releases. The
commissioning simulator checks confirmation, existing files and retry after the
bundle or write is unavailable.

The exact 2026-11-25 Coordinator passed package inspection. Two builds with the
same inputs produced identical inventory, manifests and bundles. The independent
Quick Setup browser review demonstrated recovery at 480 × 530 and 960 × 720,
including selection, room, name and keyboard focus retained for retry.
Coordinator-only installation in Composer awaits clean-project qualification on
The controller.

The packaged driver installed the 177,712-byte Fan archive into the simulator's
in-memory driver store in 64 samples. With logging off, the host CPU clock
reported p50 0.024 ms, p95 0.064 ms and max 0.141 ms. The existing-file path had
p50 0.002 ms, p95 0.003 ms and max 0.003 ms over 64 samples. These timings cover
the package check and copy in the simulator.

[PR #247](https://github.com/finitelabs/control4-driver-template/pull/247) ·
[PR #248](https://github.com/finitelabs/control4-driver-template/pull/248)

### Member cleanup after a missed leave

The shared `lib.light.groups` checks saved group IDs against Director's device
registry when routing commands or sending new feedback. It skips missing groups
and clears their saved membership after two lookups at least one second apart. A
lookup that cannot see the member itself keeps saved memberships and any prior
observation that a group was missing. It leaves previously unobserved
memberships eligible for routing. The connected Light regression covers built-in
Load Groups and Light Group, including an incomplete lookup after a group goes
missing, a group that reappears and an overlapping group that remains active.

### Native brightness and color rate readback

The controller returned a 750 ms default brightness rate and a separate 0 ms
color rate for the lab dimmer. The template's setup reader applied both fields
as shared-rate edits, so the color field overwrote the brightness default. The
suite now restores both reported fields independently and uses the available
rate for both defaults when the reply has only one. The existing command
handlers still apply explicit shared-rate edits. The adapter regression
exercises a brightness ramp with no supplied rate and checks the resulting
0.75-second Home Assistant transition.

### v0.9.127 (selective)

The pin stays at v0.9.119. From v0.9.127 the suite took only the `check-size`
command in `tools/package.py` and its tests in `tools/test_package.py`.
`make suite-verify` runs it on every release archive. A released GitHub updater
downloads with a plain transfer that fails past 4 MiB, the limit the template
raised from 3.5 MiB, and the Coordinator carries the other drivers' archives, so
the check had to come before the full upgrade.

The rest of v0.9.127 waits for the full template upgrade (task 6.8), which
follows the Binary Sensor and Generic Sensor predecessor rehearsal and the
baseline regression tests. It brings the WebSocket v18 update, which must be
merged with the suite's authentication and reconnect fixes, the persist
migration no-op fix, the blind proxy library and a dynamic binding fix. That
upgrade reviews the `example-driver/drivers/example_light` diff and updates the
pin and provenance.

### v0.9.132

The Copier pin includes `light ui thermostat`. The diff of
`example-driver/drivers/example_light` from v0.9.119 is empty. The suite retains
its WebSocket upgrade and close regression tests against the v18 fork, including
a coalesced authentication frame and a close that cannot retire a replacement's
callbacks. The full build checks the Light preset and keypad behavior and
verifies the Coordinator's embedded archives. The package size check retains the
4 MiB ceiling for installed updaters.

The intermediate build kept the existing thermostat adapters while the suite
qualified the common tooling and transport changes.

### v0.10.0

The suite adopts API 2 for Light. The complete static capability block from its
v0.9.132 package now lives in the source `driver.xml`, matching the upstream
Light example update. The adapter keeps its original bindings and dynamic color
and temperature ranges. The tests read static capabilities from the same XML as
the packaged driver. They exercise native dimming, presets, keypad links, group
commands, and the suite's light teardown and command timing hooks. The template
now bundles the runtime capability reader and no longer generates capability
blocks during the build.
[Finite Labs PR 278](https://github.com/finitelabs/control4-driver-template/pull/278)

On supported Director versions that lack `GetCapabilityById`, the reader uses
the same declarations embedded from the package's XML at build time. Built
Light, Thermostat and Humidifier packages start with the capability query
disabled in the release checks. The XML remains the single source for static
capabilities.

Thermostat and Humidifier now declare their static capabilities in `driver.xml`
and use one API 2 library instance per driver. This is the template's own
thermostat library; the suite no longer uses or carries code from the Finite
Labs ESPHome thermostat driver. The suite patch recognizes a humidity-only XML
profile, keeps humidity mode lists and steps from the selected HA entity, and
publishes only confirmed device readings. The library owns binding dispatch,
native state, Extras, preset storage, scheduling and remote sensor handling. The
HA adapter retains exact range write serialization and installer settings,
including timed holds and scoped helper calls. Its option and preset field data
retain HA names and limits.

Thermostat retains its declared current-temperature range of −50 to 150 °C. The
API 2 library reads those bounds for both dynamic capabilities and current
reading validation. The comfort test verifies that a 110 °C reading still
reaches the proxy.

The library uses the existing saved preset and remote sensor formats through
adapter storage hooks. Edits remain available after rollback. Saving an edit to
an active preset keeps the current setpoint until an explicit apply or scheduled
event. The schedule checks the adapter's hold policy before applying a preset. A
regression test applies a saved preset after a two-hour hold and checks that the
skipped event never replays. The conformance rigs load both drivers and send
simulated Coordinator messages through the normal binding. The humidity rigs
exercise humidity feedback with temperature controls hidden.

### v0.10.2

The diff of `example-driver/drivers/example_light` from v0.10.0 is empty, so
there is no example fix to import. The update applies without conflicts to the
suite's changes. A Light's device fade can now declare a shortest fade time
(`fade.minMs`), and commands never ask the device for less. The suite's Light
sets no shortest time, so its commands are unchanged; the pinned Light API
contract test now pins the new text. The thermostat conformance tests now check
that the proxy offers only the device's own fan and humidity modes, and both
Thermostat rigs pass.

### v0.10.7

The v0.10.2 to v0.10.7 diff under `example-driver/drivers/example_light` changes
only license notices. The suite keeps its authorship notices and now names the
AGPL-3.0 in its driver XML. The upstream package and preprocessor tests cover
the license file and notice checks. Suite verification checks the final
archives, including Fan aliases, and compares embedded copies with standalone
packages.

The extra license copies put the Coordinator over the installed updater's 4 MiB
limit. The build now uses the existing HTML minifier on generated Composer
guides as well as setup pages. The packaged Coordinator is 4,162,388 bytes with
every embedded license present.

Copier now selects the OSS distribution directly. The suite keeps its
reproducible build and GitHub workflow, and drops the unused DriverCentral
listing and shared artwork. The generated Media App XML comes from the same
project generator as before.

The binding library now preserves IDs and connections across a retire and
restore cycle. Its tests include a matching Director shim. The suite has no
caller of the retirement API. The generic updater selects the greatest eligible
version and refuses downgrades, with the suite's per-file eligibility and
bounded release-list and archive hooks retained. The release-order and suite
release tests cover those paths. The Coordinator retains its own paginated,
manifest-verified release selection.

The suite keeps its existing WebSocket fork. The upstream keepalive fix
addresses custom timing and socket reuse, while the sole suite caller uses
default timings and constructs a fresh socket on reconnect. The template's other
distribution and render fixtures are tested upstream.

### v0.10.8

The v0.10.7 to v0.10.8 diff under `example-driver/drivers/example_light` is
empty. The companion library's helper that shows a proxy in one room's
Navigators moved to the shared utilities as `ShowOnlyInRoom`, so a driver module
outside companions can use it. The suite's own exact-selected bind called the
old local helper; it now calls the shared one, which does the same thing. The
Director test shim gains big-endian pack and unpack, `C4:Encode`, `C4:Decode`
and `C4:GetGeoSettings`, which no suite code calls. The upstream test for the
helper comes with the update.

### Release list paging

The release check reads GitHub's release list three releases at a time, so a
page stays well under its 512 KiB read limit as releases grow. The template's
`GitHubUpdater:listReleases` takes no page size, so the check sends the same
request through `lib.http` with the updater's transfer settings. Adding a page
size to `listReleases` upstream would let the check use it again.

### Applying the rule by driver

Light uses `example_light` as its Light V2 reference. Keep native membership,
presets, settings and reads in the Light library. A connected target needs the
resolved commands and confirmed feedback for the load it owns.

The template includes a generic example and `example_light`. Switch uses the
shared lifecycle, Device Setup, HA command handling and the template's value and
event libraries. Its adapter supplies native on/off, relay and experience-button
behavior. Coordinator uses the template's network, HTTP, logging, companion and
GitHub helpers. Its HA protocol and release-family selection remain suite
responsibilities. Review the generic example for shared lifecycle and logging
behavior on all drivers.

The template HTTP helper operates on individual requests. The HA Coordinator
limits background snapshot submissions before calling the HTTP helper because
the queue belongs to the active HA connection and can use live subscription
feedback. HTTP completion and error handling use the template's deferred
callbacks. The Hub test exercises the queue, feedback and reconnect behavior.

For calls to a Home Assistant switch, the Coordinator sequences requests for the
same entity before passing them to the template WebSocket transport. It uses the
template's one-shot timers for the queue deadline. The Hub tests exercise
feedback arriving before the service reply, independent devices, selection
changes and timeout handling.

The suite uses the pinned GitHub updater's file writer and Director reload
request. The local extension exposes those already-used operations so the
Coordinator can hand over the manifest-verified archive bytes and resume from
its saved batch. The template's existing update path still downloads through the
same library and sends companions before its own reload. Tests cover its alias,
write readback and reload order alongside the suite's recovery tests.

The generic example's live **Log Mode** and **Log Level** changes and three-hour
expiration run in the shared foundation. The logger's level cap extension allows
**Trace** for the Coordinator while keeping the template's Ultra packet dumps
disabled. The template logger reports Coordinator connection changes. Light and
Switch use its **Debug** level for bounded button-event diagnostics. Light also
reports linked Control4 commands and feedback at this level. **Log Mode**
replaces the old **Debug Print** and **Debug Mode** settings. The one-time
diagnostics actions can be run from **Actions**.

The Light example uses the library's refresh hook and reports a matching
snapshot as final. The Home Assistant adapter uses the same hook, with the local
`feedback.refresh = "deadline"` extension because normal HA reports are pushed.
The ledger waits until the expected transition has landed before requesting a
read. The adapter uses the Coordinator's existing exact-load read and correlates
the result to the current command.

## Additional Home Assistant families

The pinned generic example supplies handler initialization, property tabs,
values, events and teardown. The family entry points use the existing Device
Setup and Coordinator binding path. The shared endpoint adapter owns
registration cleanup, invalidation and confirmed state publication. Switch uses
that same registration cleanup. The template's Light library continues to own
its proxy, state, settings and groups through its documented interfaces.

The pin has no dedicated adapter library for the new native proxies. Each new
driver translates its Home Assistant capabilities, supported commands and
reported state in its own adapter. The setup and command modules retain the
selection and service ownership checks. All native endpoint catalog scopes use
the standard Home Assistant API without depending on an extension.

## Thermostat and Humidifier

ThermostatV2 owns the native proxy, confirmed feedback, and the preset schedule
timer. The timer follows the current device scheduling capability. A rejected
preset does not replay when the installer edits it.

The HA adapters use two narrow command extensions. `setpointInput` supplies a
temperature already validated against the selected entity's limits and optional
step, so the proxy can keep its display step without rounding exact requests.
`forwardHumidityMode` lets both drivers preserve legacy mode aliases and report
refusals through the shared HA humidity handler while Navigator shows the
current choices. The climate and humidity suites exercise both paths.
