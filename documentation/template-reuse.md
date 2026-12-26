# Prototype cleanup through template libraries

Reference revisions: Light/Switch `86441f1cfdf4ba60f054890444241e4a36d06b8c`,
Coordinator `9102878246e6fe670367d6efc3ed82db2bcc7b5c`. This is a replacement
map for the new suite, not authorization to distribute unlicensed prototype
code.

| Prototype responsibility                                                              | Template implementation to use                                                                      | HA-specific code that remains                                              |
| ------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------- |
| `light/scenes.lua` and scene/ramp handlers in `light/driver.lua`                      | `lib.light.scenes`, `.motion`, `.buttons`, `.settings`, `.oncolor`, `.groups` behind `lib.light`    | Adapter service translation and confirmed HA reports                       |
| Light native capability/brightness/color notification helpers                         | `lib.light.proxy`, `.caps`, `.color`, `.range`                                                      | HA capability mapping and connected-target facts                           |
| Custom event, binding, variable and condition allocation                              | `lib.events`, `lib.bindings`, `lib.values`, `lib.conditionals`                                      | Stable semantic keys and declared gesture identities                       |
| Direct lifecycle callback dispatch in each driver                                     | `drivers-common-public.global.handlers` and `lib.utils`                                             | Retired lifetime/selection checks around HA callbacks                      |
| Raw timer handles and repeated timer bookkeeping                                      | `drivers-common-public.global.timer`; Light-owned timers for lighting                               | HA request timeouts and bounded reconnect policy                           |
| Coordinator `GetFile`, transfer handling and ad hoc request callbacks                 | `lib.http`, `deferred`, `lib.redact`                                                                | Authentication, origin restrictions and HA result correlation              |
| Coordinator `module/websocket.lua` and socket framing                                 | Template-vendored `drivers-common-public.module.websocket`                                          | HA authentication/subscription protocol, membership ownership and recovery |
| Hand-written property updates and advanced visibility in `module/property_screen.lua` | `lib.utils.UpdateProperty`, `lib.ui.tab-properties`, `lib.ui.page`, combobox/color/pickgrid widgets | Family/capability visibility policy and one shared catalog                 |
| `module/connected_light.lua` XML parsing, color conversion and native publishing      | XML helpers, `lib.light.color` / `.range`, `lib.light` native output                                | Paddle-link target resolution and watched target transport adapter         |
| Custom `module/button_link.lua` output/hold work                                      | `lib.light` link/hold behavior and persistent `lib.bindings` for additional declared buttons        | Gesture freshness, sequence/session validation and release on source loss  |
| Coordinator `InstallDrivers` and homegrown deployment sequencing                      | `ha.selected-companions` on the template's binding helpers                                          | Explicit selected-device preview, room/name decisions and rerun records    |
| Per-driver update checks and settings                                                 | `lib.github-updater`, `lib.update-settings`, `lib.driver-filenames`                                 | Temporary release lookup during the repository rename                      |
| Prototype Python build scripts and Base loader/submodule                              | Copier Makefile, preprocessor, dependency discovery, driverpackager and package tools               | Small suite-specific integrity/inventory/release checks                    |
| Prototype `module/json.lua`                                                           | Template `JSON.lua` with its supported strict null/array options                                    | Boundary schema checks; never lose null/object/array distinctions          |

`lib.http` and WebSocket helpers supply transport mechanics, not ownership of HA
selections or authorization to broaden queries. `ha.selected-companions` deploys
and binds through the template's binding helpers but does not establish
programming-transfer support. The updater is used as delivered and needs no
suite tests of its own. A generic cache cannot replace revision checks for the
shared HA catalog.

The Coordinator saves migration state through `lib.persist`. Before it releases
an original's Home Assistant connection, and again before it removes an
original's scene members, migration saves the batch and calls `flush`, which
writes it to Director storage at once. A restart after the scene checkpoint
finds the batch at the scene transfer step and asks for recovery instead of
moving the scenes again. The migration tests cover a restart during the removal.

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

### Page kit: no authenticated write

The template's page kit (`lib.ui.page`) reads the controller session Composer
opens a driver page with, and offers an authenticated read, `Kit.getJson`. It
has no exported write. Quick Setup's **Remove old drivers** needs one write,
`DELETE /api/v1/items/<id>`, so `switch-upgrade-ui.js` carries a narrow adapter,
`removeItem`. It reads the same address parameters, keeps to the controller's
origin, sends only that one request to an integer id, and accepts only a
`Deleted` answer. The template copy is unchanged.

When the template offers a guarded write next to `getJson`, the adapter is
replaced by it. A matching upstream issue is drafted for the owner, not filed:

> **Page kit: an authenticated write next to `Kit.getJson`.** Driver pages that
> change the project through the controller's web API (for example removing a
> device with `DELETE /api/v1/items/<id>`) have to parse `apitoken` themselves,
> because the kit's `api()` helper is not exported. Could the kit export a
> guarded write with the same rules as `getJson` (a relative path on the
> controller's origin, no redirects), rejecting on a non-OK status?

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

The template's WebSocket reads any frames that arrive in the same read as the
upgrade response
([#321](https://github.com/finitelabs/control4-driver-template/pull/321), from
template issue #319 and snap-one/drivers-common-public#20). Over plain HTTP,
Home Assistant sends `auth_required` in that read on almost every connection (28
of 30 on the lab server). Before the fix the challenge waited until Home
Assistant closed the socket, and a Coordinator took minutes to sign in, or never
did.

The lowest-numbered Coordinator checks for updates every 30 minutes when
**Automatic Updates** is on. **Update Drivers** starts the same check at once.
Releases up to v2026121501 ask for updates at Control4-HA, the repository's
earlier name, and follow GitHub's redirect. Never create a repository with that
name: it would end the redirect.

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

Director can keep the package name when Quick Setup adds a Garage Door with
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
   Run `make check`, `make test`, `make build` and `make verify`. Rehearse
   affected native behavior on the approved controller and record the result
   with the tested archive revision.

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
default-on capabilities. Since 2026-12-07 an ordinary On with no Control4 On
mode set takes the template's Default On Brightness, 100% unless changed, rather
than leaving brightness to Home Assistant. Explicit On presets have their own
test.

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
preset level stale until the proxy's follow-up `UPDATE_BRIGHTNESS_PRESET`. The
controller's complete native command sequence includes the follow-up, so since
2026-12-07 the suite takes the template's settings as delivered.

An upgraded Light can expose Default On Brightness without a named On mode. The
template already chooses its saved fallback level in that case. The HA adapter
now passes that level through when the proxy supplied it. An On with no usable
proxy value takes the template's Default On Brightness.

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
  connected lights. Tests cover Default On after restart and ID reuse,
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
`addSelected` flow in `ha.selected-companions` when the installer confirms
creating a device whose file is missing. It keeps the suite's exact room,
binding and selection readbacks. Installed project drivers update through the
template's GitHub updater, which uses the same `InstallDrivers` reload handling.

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

Withdrawn on 2026-12-07. The suite had changed its copy of `lib.light.groups` to
check saved group IDs against Director's device registry and clear a group
deleted without `LEAVE_GROUP`. The copy is now the template's as delivered. A
member keeps the saved membership until the group sends `LEAVE_GROUP`, as in the
template.

### Native brightness and color rate readback

Withdrawn on 2026-12-07. The controller returned a 750 ms default brightness
rate and a separate 0 ms color rate for the lab dimmer. The template's setup
reader applies both fields as shared-rate edits, so the color field overwrites
the brightness default. The suite had changed its copy of `lib.light.settings`
to keep the two apart. The copy now reads the setup as the template does.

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

Some supported Director versions, OS 3.4.3 among them, lack `GetCapabilityById`.
There the reader asks `GetCapability`, which returns the same values from the
driver's own XML. Built Light, Thermostat and Humidifier packages start without
`GetCapabilityById` in the release checks. This change is pending upstream.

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
version and refuses downgrades. The suite uses `lib.github-updater` and the
update functions in `lib.utils` as delivered, with no local changes.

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

### v0.10.9

The v0.10.8 to v0.10.9 diff under `example-driver/drivers/example_light` is
empty. The suite takes the release as delivered and adopts its two build
changes:

- Numbered releases (Copier's `numbered_releases`). Tags are `vYYYYMMDDRR`; a
  plain build stamps the date followed by `99`, and a tag build in CI stamps the
  tag. The suite's own `VERSION` file, `tools/release_version.py` and the tag
  checks are gone.
- The template's build, documentation and release pipeline. The suite's own
  build script, its normalized archives, the separate drivers ZIP, page
  minifying and the setup skill ZIP are gone. `Makefile.local` adds only what
  the template has no step for: the two suite manuals beside the driver PDFs,
  the NOTICE and xml2lua license in every package, the package boot checks and
  luacheck.

The HTTP library's `privateRequest` option is now `privateUrl`. The
Coordinator's connection and installation-scope requests use it, so the URL
stays out of every log line. At 6 - Ultra a request's headers, the access token
included, print in full. The light library tells linked keypads new setup button
colors, compares the shown color with the rest of the shown state, and no longer
reads the color rate default from the setup. The logging library now logs a Lua
error in a callback, a timer, or an unhandled promise rejection at the Error
level. The vendored promise library reports a rejection that settles before the
chain adopts it, as the scene migration test's synchronous timers make it, so
that test checks only its trace lines for scene names. Upstream merged many of
its own tests into fewer files; the suite takes them as delivered.

### v0.10.10

The v0.10.9 to v0.10.10 diff under `example-driver/drivers/example_light` is
empty. `make test` now runs a repo's `test/*.test.mjs` page tests with
`node --test`, so the suite's setup page tests take that name and the
`Makefile.local` target that ran them is gone.

### v0.10.10 to main at 5bc1ee3

The suite takes upstream `main` at `5bc1ee3`, after its three pending pull
requests merged, and keeps the fourth pending. The diff under
`example-driver/drivers/example_light` is empty.

- [#312](https://github.com/finitelabs/control4-driver-template/pull/312)
  merged: the properties card draws named properties in a page's own sections.
  The suite takes `page.js`, `style.css` and `tab-properties.lua` as delivered;
  the setup page already wraps each section in `data-property-section`.
- [#313](https://github.com/finitelabs/control4-driver-template/pull/313)
  merged: a Fahrenheit thermostat's values reach the proxy in its own unit, to
  two decimals rather than the display's resolution.
- [#315](https://github.com/finitelabs/control4-driver-template/pull/315)
  merged: a thermostat whose device doesn't run the schedule applies no
  scheduled preset, and its Until Next hold is released. The climate adapter
  already sets `device.schedule` from Scheduling Enabled.
- [#314](https://github.com/finitelabs/control4-driver-template/pull/314) was
  still pending, and its copies carried the opt-ins its review asked for.

### v0.10.11

The diff from `5bc1ee3` (rewritten upstream as `e0bbd91`, the same tree) to
v0.10.11 under `example-driver/drivers/example_light` is empty. The suite takes
every copy as delivered; none is pending upstream.

- [#314](https://github.com/finitelabs/control4-driver-template/pull/314)
  merged: a humidity-only proxy, the device's humidity step and its own humidity
  modes. Review renamed the dial option to `misreportHumidityAsTemperature`. The
  Humidifier's profile sets it and `customHumidityModes`, and the Thermostat's
  sets `customHumidityModes`, so each keeps the device's own humidity modes and
  the Humidifier keeps humidity on the dial.
- [#321](https://github.com/finitelabs/control4-driver-template/pull/321)
  merged: the WebSocket reads a server's first frame when it arrives with the
  upgrade response, the change the suite's copy carried.
- [#317](https://github.com/finitelabs/control4-driver-template/pull/317) adds
  `make next-tag`, which `documentation/build.md` now gives for the next release
  tag.
- [#320](https://github.com/finitelabs/control4-driver-template/pull/320)
  changes `lib.diagnostics`, which the open-source build doesn't render.

### v0.10.18 to the embedded driver update

The
[Finite Labs PR #355](https://github.com/finitelabs/control4-driver-template/tree/bed92602b7a1400f6073f89398bf2f9d817e8ed7)
merge includes the package loader fix in PR #354. The diff under
`example-driver/drivers/example_light` is empty. The thermostat example is
covered below. The package boot tests load JSON for the shim and then clear it
so an archive must supply its own copy.

The Coordinator calls `lib.embedded` during late initialization, including on
systems without a driver filename API. The template checks active child versions
once per host package. Quick Setup and migration prepare selected files through
the same library. Shared connections still require the exact add receipt. The
Coordinator startup, commissioning and embedded driver tests cover active
children, failed writes and a stale store before the first add.

### v0.10.17 to v0.10.18

The suite takes
[v0.10.18](https://github.com/finitelabs/control4-driver-template/tree/e893703902d9e391c56c2071540a2498f3a26dde)
as delivered. The diff under `example-driver/drivers/example_light` is empty. No
example changes need to move into the HA adapter.

The Light library keeps the selected color while dimming. The suite runs the
updated `test/light_conformance.lua` cases through its Light adapter and takes
the matching `test/test_light_api_contract.lua` from the same revision. The
companion, room visibility and update settings tests cover the other library
changes. The build uses the template's driver names for document titles. The Fan
variants share the `HA Fan` title through the template's `pdf` setting. Without
it each speed gets a different HTML title and the package comparison in
`tools/check_packages.py` fails.

### v0.10.15 to v0.10.17

The suite takes v0.10.15, v0.10.16 and v0.10.17 as delivered; no copy is pending
upstream. The example-driver changes are documentation only.

- [#338](https://github.com/finitelabs/control4-driver-template/pull/338): the
  vendored WebSocket reports an error in a driver's message, established,
  offline and closed callbacks to `ON_HANDLER_ERROR`, which logs it at Error as
  the other dispatchers do. HA Extend Connector's message handler gets this as
  is; `test_ha_connection.lua` checks a failing handler is logged and the
  connection stays up, and the case fails on v0.10.14. The same pull request:
  - Adds `thermostat:bound()`, which forgets the last device's readings and
    setpoints at a bind. The suite doesn't call it: choosing another entity
    already ends the thermostat's windows through `lost()`, and the new entity's
    first report tells the proxy its whole state, so a probe of HA Thermostat
    showed the same notifications with and without it.
  - Stops a thermostat answering a sensor output's read while offline. HA
    Thermostat has a remote sensor input and no sensor output, so nothing
    changes here.
  - Reworks the blind library, which the suite didn't use then.
  - Lists every template-managed file in CONTRIBUTING.
- [#336](https://github.com/finitelabs/control4-driver-template/pull/336):
  `TableMerge` returns a shallow merge of two tables. Commissioning's failure
  detail and Manage Lock's echo of a user change use it in place of their own
  copy loops.
- [#335](https://github.com/finitelabs/control4-driver-template/pull/335): a log
  message with no arguments is no longer formatted, so a `%` in it can't raise.
  No suite log call has one.
- [#334](https://github.com/finitelabs/control4-driver-template/pull/334): the
  test shim gains DriverWorks servers and records `C4:FireEvent`. The suite
  opens no server and fires its events by ID, so its tests don't need either.
- [#337](https://github.com/finitelabs/control4-driver-template/pull/337)
  re-vendors crypto and noiseprotocol, which the suite doesn't carry.
- [#333](https://github.com/finitelabs/control4-driver-template/pull/333): the
  WebSocket can open its connection to an address other than the URL host. The
  suite doesn't use it, since HA Host is already the address the Coordinator
  connects to.
- [#332](https://github.com/finitelabs/control4-driver-template/pull/332)
  changes only the example documentation. The suite's Log Mode entry already
  says logging turns off after three hours, and only HA Extend Connector has
  Automatic Updates.

### v0.10.14

The suite takes v0.10.14 as delivered; no copy is pending upstream. It changes
nothing under `example-driver`.

- [#331](https://github.com/finitelabs/control4-driver-template/pull/331): two
  whites are alike within a 10 K step plus half a mired, so a light that takes
  mireds and reports the Kelvin it rounded to isn't news. Many Home Assistant
  integrations work in mireds, so an HA Light set to 6500 K can report 6493 K.
  `test_ha_light_adapter.lua` covers it through the HA adapter, and the case
  fails on v0.10.13. The allowance grows with the Kelvin, from about 15 K at
  3000 K to about 31 K at 6500 K, so HA moving 3000 K to 2970 K is still told,
  as the v0.10.13 case checks.

### v0.10.13

The suite takes v0.10.12 and v0.10.13 as delivered; no copy is pending upstream.
The diff from v0.10.11 under `example-driver/drivers/example_light` changes only
its DriverCentral documentation (license updates, Support Code, support
contact), which the open-source build doesn't render.

- [#330](https://github.com/finitelabs/control4-driver-template/pull/330): two
  whites are alike only when they also read as one color temperature in the
  controller's 10 K steps, in `Color.alike` and the Ledger. An HA Light whose
  white HA moves a few Kelvin now tells the proxy. `test_ha_light_adapter.lua`
  covers it through the HA adapter (HA moving 3000 K to 2970 K), and the case
  fails on v0.10.11. The adapter already sent a white command a few Kelvin from
  the one shown, so that half of the fix changes nothing here. A light without
  transitions now takes a white with no known start at the end of the click rate
  rather than at once, so the White link test waits past the rate.
- [#327](https://github.com/finitelabs/control4-driver-template/pull/327): the
  Build workflow uploads artifacts only after a finished build, passes no build
  secrets to a Dependabot pull request and checks the StyLua download against
  its sha256. The Build and Release workflows pin their third-party actions to
  commit SHAs. The suite's workflows are all template copies, so no suite
  workflow needs the same change.
- [#325](https://github.com/finitelabs/control4-driver-template/pull/325) and
  [#328](https://github.com/finitelabs/control4-driver-template/pull/328) change
  only the template's example documentation.

### Applying the rule by driver

Light uses `example_light` as its Light V2 reference. Keep native membership,
presets, settings and reads in the Light library. A connected target needs the
resolved commands and confirmed feedback for the load it owns.

The Light library sets the proxy's and the links' `ReceivedFromProxy` handlers
and offers no hook ahead of them. In connected mode the target owns its On
presets and level, so the Light adapter wraps those handlers: it takes button
echoes, effects and the connected-mode proxy and link commands first, and passes
every other command to the library's handler unchanged. A pre-dispatch hook in
the library would replace the wrapper.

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

The generic example's live **Log Mode** and **Log Level** changes and three-hour
expiration run in the shared foundation. The drivers offer the template logger's
levels as delivered, Ultra and its packet dumps included. The template logger
reports Coordinator connection changes. Light and Switch use its **Debug** level
for bounded button-event diagnostics. Light also reports linked Control4
commands and feedback at this level. **Log Mode** replaces the old **Debug
Print** and **Debug Mode** settings. The one-time diagnostics actions can be run
from **Actions**.

The Light example uses the library's refresh hook and reports a matching
snapshot as final. The Home Assistant adapter uses the same hook with the
template's `feedback.refresh = true`, since a read is one exact-load request.
The ledger asks for a read when feedback is missing at a change's deadline or
contradicts a command in flight. The adapter uses the Coordinator's existing
exact-load read and correlates the result to the current command.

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

The template's thermostat library owns the native proxy, its feedback, presets,
the preset schedule and the remote sensor. The Climate adapter takes each
library command in `send` and requests it from Home Assistant: a preset arrives
as one command with its fields, a hold as the device's own hold mode, and a
request Home Assistant declines goes back through `thermostat:refused`. The
commands of earlier Navigator extras are the driver's own command handlers.
Saved presets and the remote sensor choice from earlier revisions move once to
the library's own keys.

Four changes to the library copies remain, pending upstream: the humidity-only
proxy the Humidifier driver needs, a device's own humidity modes and humidity
step, readings and setpoints in the device's own unit and resolution, and a
display scale that follows the project until the proxy reports one.

## Extend library adoption preview

The separate extension answers select lighting, relay and contact support. Both
templates have separate answers. The extension uses a working tree pending its
first release. Do not distribute this preview as a pinned release.

The HA light keeps service calls, effects, presets, color mapping, gesture
identity and migration. The extension shares linked command selection and
confirmed brightness conversion. The relay library supplies native binding
notifications and the momentary output behavior used by the garage driver.
Switch, cover, lock and sensor adapters retain their own action mappings and
polarity. Existing events and saved Programming retain their IDs.

The shared lighting adapter owns the Light refresh callback. The HA transport
retains the evidence check, service reply ordering, linked-device refresh and
exact recovery read. HA registers its own operation names with the shared timing
collector. Both consumers run the same switch power, light level and relay
observation scenarios. The template also carries the setup request correlation
and timing distribution tests. The Finite Labs base continues to own the proxy,
timers, web tab transport and settings.

The Extend template shares the marketplace catalog envelope, revision
confirmation, bounds and digest validation. HA retains eligibility checks,
native supplements and its existing entity format. No marketplace update is
required. Destination room choices and tracking a selected addition by its exact
receipt also live in the Extend template. HA retains its binding and migration
decisions.

Quick Setup shares its table, search, room matching, selection, bulk room
assignment, validation, keyboard focus and review layout through the Extend
picker. The HA Coordinator still owns discovery, family choices, review plans,
migration and execution. The base template supplies the web page transport,
controls and theme.

### Reviewed source replacement

The Finite Labs v0.10.18 example light keeps Light V2 dispatch, settings and
groups in the base library. Its bindings, events, persistence and UI page
helpers stay unchanged. The shared Extend picker owns review and cancellation.
HA supplies authoritative missing-entity evidence and uses the existing
Coordinator transfer and selection path. DriverWorks API and Fundamentals
distinguish a UI request from a saved configuration. Use the saved selection and
fresh feedback to verify recovery. The XML, Light V2 and relay references place
connections and Programming on the local driver.

| Starting state                      | Installer action                                          | Expected observation                                                      |
| ----------------------------------- | --------------------------------------------------------- | ------------------------------------------------------------------------- |
| Quick Setup with a pending addition | Search, assign a room, review a missing source and cancel | The draft retains its name and room. No device is added.                  |
| Installed light or switch           | Open Device Setup and Properties                          | The saved source, current status and next action agree.                   |
| Configured dimmer                   | Reopen the native editor after repair                     | Brightness settings and scene membership remain.                          |
| Existing linked controls            | Operate from Navigator and Actions after feedback returns | The replacement receives the intended command and reports state.          |
| Saved Programming                   | Trigger a double tap after repair                         | The existing event fires once and keeps its identifier.                   |
| Lost connection                     | Refresh the list, then reconnect                          | A disconnect alone offers no replacement. Fresh state restores operation. |

The pre-adoption gesture, light, switch, connected light, migration settings,
lighting migration and commissioning fixtures passed 1,137 assertions. Nine
Quick Setup tests passed. These are simulated results. Native editing, scene
membership, physical actions and installer observations remain open.

#### Joint repair results

The earlier repair run combined Finite Labs v0.10.18 with the then-current
Extend source. Both consumers built from separate base and extension outputs.
The same adapter suites passed 1,163 assertions after adoption and all nine
Quick Setup tests passed.

An independent reviewer checked both packaged pages at 355 × 430 and 690 × 430.
The first review found that a preselected replacement could be accepted without
choosing it. Both pages now require a choice. The reviewer confirmed the revised
flow at both sizes.

- Quick Setup demonstrated keyboard review and cancellation. Both pages kept a
  pending name and a different destination room. Cancel returned focus to the
  opener without a write. A conflict focused Cancel. After retry, focus moved to
  the confirmation and the assigned source disappeared from available choices.
- HA Light and Switch rejected changed or occupied sources. An unconfirmed write
  left the old selection inactive. Retry and reopen preserved the driver, button
  settings and bindings. Late feedback from the old selection was ignored.
  Gesture fixtures checked replay separately.
- Extend imported devices rejected conflicting assignments and retained the
  local driver through simulated persistence failure, retry and reload. Neither
  consumer recreated the device. A package update preserved existing Programming
  on a controller. Reassignment with live Programming still needs observation.
- Connection recovery passed simulated checks. A filtered list, incomplete
  inventory or disconnected source was insufficient evidence of removal.
- Device Setup and Properties agreement, native dimmer editing and scenes,
  Navigator and linked actions, and a physical double tap after reassignment
  still await installer verification.

A disposable copy of the pre-adoption HA revision had only the base answers.
After applying and reversing the adoption, all 779 original paths matched,
including the base answers. The extension answers and generated outputs were
absent again. This verifies source rollback. It does not test a downgrade of a
running project.

#### Joint adoption build

With the merged embedded driver API, a fresh render matched all 43 Extend
outputs, including the separate answers file. The full suite passed
`make check`, `make test`, `make build` and `make verify`. Verification covered
all 23 packages and the Coordinator's embedded copies. The built Light kept
presets, click and hold rates and linked keypad colors across simulated reload.
Reversing this revision of the adoption restored the same 779 original paths and
file contents. Native controls and live Programming after reassignment remain
pending as listed above.

## Extend Template v0.0.2

The Coordinator uses `extend.credentials` for PEM input, encrypted storage and
working file restoration. The HA adapter keeps the existing storage keys and
filenames. Restoration and cleanup failures stop connection setup. The
configuration test verifies that failed restoration leaves a different CA path
unused and that Connect to Home Assistant retries restoration and key removal.
The certificate test covers saved values and file restoration. The Finite Labs
pin and light example are unchanged.

## Extend Template v0.0.3

The shared button subscription can report each physical Press and Release. The
HA gesture adapter continues to consume classified events from the marketplace
extension. The generated button tests cover both subscription modes and verify
that repeated edges do not duplicate events. The Finite Labs pin and example
light are unchanged.

## Finite Labs v0.10.23

The example light did not change from `bed9260` to v0.10.23. The suite uses the
base startup and packaging checks. Archived driver tests use the same XML
defaults and capabilities, with explicit OS versions for compatibility checks.
The selected vendor modules exclude crypto and noiseprotocol. Neither OSS build
publishes a DriverCentral listing.

The base companion fix recognizes a device Director connected while adding it.
Quick Setup uses shared Coordinator bindings and the exact add receipt. The
commissioning test exercises automatic connection to this Coordinator and a
different one. Both paths show a fresh Light in the selected room and refresh
Navigator once. Resuming a previously selected Light preserves its visibility.
Native Navigator display still needs installer verification.

## Finite Labs v0.10.25

The example light is unchanged from v0.10.23. The base light library handles
holds during fades, repeated ramps and synchronized group toggles. The upstream
light behavior and group tests cover these fixes. The updated companion binding
checks apply to dedicated bindings. Quick Setup keeps its existing shared
binding and device selection path.

HA Climate uses the base thermostat library for status after updates, remote
sensor selection and scheduled presets. The upstream thermostat, preset and
weekly schedule tests cover these changes. Native display and physical button
behavior still need verification.

### Full upgrade review from v0.10.17 through v0.10.25

The light example is unchanged across all 26 upstream changes. The thermostat
example adds the action and connections described below. Each group uses the
template implementation with these project-specific choices.

| Upstream PRs                      | Adoption and checks                                                                                                                                                                                                                                                                                        |
| --------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 339, 341, 342, 344, 346           | New selected devices use ShowInRoom and RefreshNavs. Selected companion and commissioning tests cover fresh adds, automatic binding and resume. Only Coordinators declare update settings, so added children have no settings to inherit.                                                                  |
| 347, 349, 353, 358, 366           | The installer picks a source, room and name. Exact receipts on shared bindings replace automatic per-binding creation, spare matching by name, and renaming missing devices. Repair preserves local names. An already correct binding needs no second bind.                                                |
| 348, 355                          | Late initialization updates active packages. Confirmed Quick Setup, migration and Media Apps additions use embedded preparation. External Universal Minidrivers stay installer supplied. Archive and startup tests verify all packaged files.                                                              |
| 340, 352, 354, 356, 357, 359, 360 | Shared Fan PDF title, shim APIs, module discovery and XML-based startup checks ship as rendered. The changelog uses the new headings. No commercial listing, crypto or noiseprotocol module is selected.                                                                                                   |
| 343, 362, 363                     | The native light library owns color retention, group Toggle, ramp and release behavior. Light conformance and upstream group and motion tests cover those changes.                                                                                                                                         |
| 350, 351                          | HA Thermostat already declares both classes on connection 7000. Only the explicit room action uses KeepOnlyInThisRoom. The package check exercises dispatch and the upstream room tests cover connection handling. HA Humidifier only declares temperature control and must not supply a room temperature. |
| 364, 365, 362                     | The thermostat library owns remote sensor selection, repeated scheduled presets and HVAC state restoration. Thermostat conformance and the upstream sensor and schedule tests cover them.                                                                                                                  |

Native verification remains open for Navigator visibility and the thermostat
action. Check other rooms before and after a fresh add. Run the action only on
an unassigned test thermostat and check both room connections in Composer.

## Extend Template v0.0.4

The extension now tests against Finite Labs v0.10.25. Copier changed only the
extension version in the answers file. The generated modules, tests and Finite
Labs base are unchanged. The example light has no changes to import.

## Extend Template v0.0.10

HA Light uses the new `extend.settle` when it controls a connected Control4
light. After a controller restart Director shows every wireless light as off
until the light has rejoined. HA Light treated that as the light's state. It now
shows no state and sends no command until the light reports a change or has
stayed online for 30 seconds. `extend.settle` was checked on a physical OS 3.3.0
controller in another project. HA Light's use of it has only simulated tests.
The button link, keypad light and message splitting modules are installed but
unused. The Finite Labs pin and example light are unchanged.

## Finite Labs v0.10.30

The example light is unchanged from v0.10.25, so there is nothing to import. The
update needs no change in suite code.

| Upstream PRs | Adoption and checks                                                                                                                                     |
| ------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 375          | HA Light's keypad button links send their LED state as a command, which Control4 keypads accept. The light conformance run covers it.                   |
| 372          | Commands from an Advanced Lighting Scene step carry the step's key. HA Light doesn't use it. `test_light_api_contract.lua` takes the new contract hash. |
| 373          | HA Thermostat tells its preset again after an update and limits small remote sensor changes. The upstream thermostat and sensor tests cover both.       |
| 374          | `Embedded:install` returns its result. The Coordinator doesn't use it; the library still logs a failure. `MakeURL` keeps `=` in a query value.          |
| 367, 369     | Extra documents and SVG icons are available and unused. `icon_source` stays `sketch`.                                                                   |
| 368, 370     | No crypto, noiseprotocol or protobuf module is selected. The guide now says a thermostat gets the room connection at the next reboot after an update.   |

A physical keypad LED and a preset after an update still need checking on a
controller.

The project's own manual builder is gone. The Quick Start is one of the
template's `EXTRA_DOCS`, every other document is a driver's guide, and text that
guides share is an `#embed`. The README is HA Extend Connector's guide followed
by the changelog, which the template's DriverCentral build also reads.

## Blind library

The Copier answers add `blind`, so HA Blinds uses the template's `lib.blind` for
its proxy. `ha.blind-native` is the adapter. It gives the library what Home
Assistant reports, sends the commands the library asks for and keeps the suite's
checks and refusals in front of it. The suite's own movement and capability
notifications are gone. HA Garage Door has no proxy, so it doesn't load the
library.

Three choices are specific to Home Assistant:

- Home Assistant sends every new state, so the state the driver holds answers
  the library's reads.
- A cover that has said it is opening or closing is taken to say so whenever it
  moves. For one that never has, a report outside our own travel shows the blind
  at rest there.
- The library tells the proxy only of a blind with no stop, so `driver.xml`
  declares the stop. The adapter also tells it at the first state after the
  driver loads, and when the selected cover or the axis shown changes. An
  earlier revision left the proxy without a stop when the driver was updated.

`test_ha_blind_native.lua` runs the adapter against the template's model of the
blind proxy.

## One file per update

The Coordinator updates through `extend.updates`, which asks for its own file
only. `lib.embedded` updates the other drivers when the new Coordinator loads,
so a release need not list them. Releases before this change ask for the file of
every installed driver and refuse an update that lacks one.

## Extend Template v0.0.17

HA Relay uses `extend.experience` without an app button or Button Links. The
rules for agents that this project shares with the template and
Control4-Extend-C4 now come from the template, as `resources/extend/agents.md`.

The release also has the list runner, page requests, naming and update helpers
that started in this project (`extend.batch`, `ask.js`, `extend.project`,
`extend.updates` and `extend.paddles`). This project still runs its own versions
of all but `extend.updates` and moves to the shared ones in a later change.

## Extend Template v0.0.18

The release adds `extend.paddle_links`, which lets a dimmer or switch with no
load of its own control other lights. HA Light keeps its own Top, Toggle and
Bottom Control Links, which also follow the linked light's color and drive the
app's controls, so this project doesn't use the module.

## Extend Template v0.0.20

The Coordinator uses `extend.updates` instead of its own copy. The release also
adds `resources/extend/connector-only.mk`, which this project will include once
a stable release updates from one file. This project doesn't use
`extend.keypad_lights`, which can now show a state on an older dimmer's buttons.

## Lock library

The Copier answers add `lock`, so HA Lock uses the template's `lib.lock` for its
proxy, relay, commands, battery, Programming and Manage Lock. `ha.lock-adapter`
is the adapter. It decodes the Home Assistant entity and gives the library its
users, user changes and History from Lock Code Manager. `ha.lock-manage` and
`ha.lock-sources` are gone.

**No template release has the library yet.** It comes from
[pull request 345](https://github.com/finitelabs/control4-driver-template/pull/345)
at `59374f3`, which is v0.10.30 plus the library, so `_commit` in
`.copier-answers.yml` names that commit. Every copy is as delivered. Take the
library from the first release that has it, and check what changed since
`59374f3`. Use `copier recopy` for that step: `copier update` also needs the old
commit, which the template may not keep.

`ha.lock-rules` holds what the Lock and the Coordinator agree on. It is apart
from `ha.contract`, which every driver loads, so the other drivers don't carry
the library and the Coordinator stays under its size limit.

Five choices are specific to this suite:

- A change in Home Assistant that nothing names fires **Locked Manually** or
  **Unlocked Manually**. The library waits up to 1 s for a code use first, which
  Home Assistant reports just after the change.
- `lock:rebound()` runs when a different entity is bound, through the endpoint
  definition's `bound` hook, so nothing of the last lock shows on the new one.
- `lock:stop()` runs first when the driver goes away, through the endpoint
  definition's `stopping` hook, so an update is not told to the Lock as a loss.
- The users read carries a note with what **User Codes** says: who manages the
  users, which locks share them and who waits for the lock.
- Programming from before the library keeps working: `Lock jammed`,
  `Lock is jammed` and `Battery Level` stay beside the library's own, and its
  `Code used` is saved under ID 1003, which `driver.xml` declares, before
  `lock:start()` makes it. `lib.events` has no public way to take a declared
  event's ID, so the adapter calls its private `_saveEvents`.

`test_ha_lock.lua` checks the adapter, and the template's conformance kit runs
the driver over `test/lock_rigs.lua`.
