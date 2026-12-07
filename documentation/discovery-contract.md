# Shared discovery contract

`src/ha/catalog.lua` owns one runtime dataset per Coordinator. Its consumers
share the existing private transport, binding validation, lifetime/selection
correlation and template promises. Family drivers never persist their own copy.
Opening instances and reconnecting do not run discovery. An explicit picker
request registers an empty selection when unconfigured and requests operation
`catalog` with an empty arguments object. This is read-only browsing, never
legacy migration or device deployment.

Concurrent first-page requests share one operation. Later openings verify the
stored companion revision; unchanged responses reuse the same dataset rather
than download its rows again. New data publishes atomically only after every
page validates. A failed refresh retains the last complete dataset and returns
its actual error; it does not report old metadata as a successful refresh.
Reconnect invalidates verification and rejects prior-generation callbacks.

A Device Setup webview retains one fully delivered list for the life of the
view. On reopen it offers the view proof issued on the first page. The driver
and Coordinator check the current lifetime and family, and the Coordinator still
verifies catalog freshness. When the proof matches, the Coordinator returns an
unchanged confirmation without choice pages. A changed catalog or connection, a
partial delivery, or a separate names sensor requires a fresh read. Older peers
continue using the paged response.

A configured names sensor must publish `catalog_contract_version` in the `2.x`
series and `catalog_names_version` equal to `1`. Update custom names sensors and
the Gesture Bridge in the same maintenance window as the Coordinator. This
version requirement applies to the optional names sensor. The shared picker and
native catalog use their own contracts.

## Companion and native boundaries

The optional HA Gesture Bridge companion exposes the version 1
`ha_gesture_bridge.get_devices` service. The suite accepts any 1.x contract
version, since minor versions only add to it, and refuses another major version,
in Device Setup and in button delivery alike. Each response includes a SHA-256
revision, page, page count, total and unchanged flag. Subsequent pages must
retain the same revision, counts and eligibility version. Physical
`device_choice` IDs and native group entity IDs are picker metadata. Browsing
never prepares gestures or attaches inputs. The companion owns physical endpoint
relationships and their schema.

Only HA's `not_found` result for the requested companion service permits native
discovery. Permission rejection, an unsupported version, timeout, malformed data
or an inner service failure remains an actionable catalog error. HA
distinguishes these cases in its
[service WebSocket handler](https://github.com/home-assistant/core/blob/2026.11.1/homeassistant/components/websocket_api/commands.py).
No failure causes an all-state or full-registry download.

Native discovery uses the fixed `src/ha/native-catalog.lua` projection through
HA's
[read-only template endpoint](https://contributors.home-assistant.io/core/internals/rest-api/#post-apitemplate).
The projection indexes only `light`, `switch` and `input_boolean` IDs in HA. An
index window contains up to 512 IDs. Each detail request looks up at most 128
validated exact IDs and returns only allowlisted identity, name, area, device
and capability metadata. HA keeps each response below its template output limit.
The Coordinator checks the order and completeness before it publishes a new
snapshot. Live levels, arbitrary attributes and event payloads are omitted. Both
this endpoint and the companion picker require HA administrative permissions.

The native snapshot receives a content hash after stable entity-ID ordering.
When the companion supplies `native_revision`, the Coordinator checks that token
before and after collecting native state and registry metadata. A later forced
refresh can use one unchanged confirmation when both the picker revision and
native token match on the same connection. With an older companion, forced
refresh still collects the supplement. Without a companion, read-only browsing
can reuse the current native snapshot for up to 30 seconds. Explicit refresh and
commissioning writes still require fresh HA checks. These checks run on demand.

When the companion supplies both revision proofs, its exact physical switch
choice can supply the eligibility and registry identity already guaranteed for
the same native switch on the same device. The Coordinator still reads the
native projection and keeps that switch as a possible wrapper target. Lights,
groups, missing projected color modes, mismatched identities, and native-only or
hidden migration rows still receive their own registry checks. The Coordinator
confirms both revisions after supplementation before publishing the result.

## Bounded consumer pages

Initial arguments may supply a known `revision`; cursor requests require that
revision and a following `cursor` greater than one. The Coordinator validates
arguments before any HA operation. A first-page request refreshes/verifies the
shared catalog. Following cursor requests read that verified snapshot without
another HA call. A changed revision rejects the cursor rather than mixing data.

The targeted correlated result has status `catalog` and a `catalog` object:
`source`, `revision`, `total`, `cursor`, `next_cursor` and `entities`.
`next_cursor` is explicit JSON null after the last page. Pages contain at most
50 records and a 16 KiB payload budget; records cannot be silently truncated.
Transfers are limited to 5,000 rows, 256 companion pages and 4 MiB of projected
records. Duplicate IDs, missing pages/records, inconsistent revisions, invalid
shapes and oversized rows fail. Data does not become load state or programming
occurrences, and it never authorizes a target by name.

## Qualification and remaining work

The shared Hub/Consumer tests cover two unconfigured consumers, coalescing,
revision-only reuse, changed revisions, paged reads, permission failures,
confirmed companion absence, filtered failures, duplicates, unsupported
versions, timeouts, release and transport invalidation. The native template was
also exercised against real HA 2026.11.1: its 11 scoped rows included all three
controlled lab loads without live brightness attributes.

The built Coordinator passed companion retrieval and revision confirmation
against the lab.

The packaged native setup run selected the controlled Light and Switch fixtures
by name and confirmed their initial states. The harness simulated only the
companion discovery service's `not_found` reply. The packaged POST template,
exact registry requests, subscriptions and selected REST reads used real HA. The
installed helper stayed in place and the runner sent no fixture commands.

Light and Switch share the same Device Setup tab. See the selection and recovery
steps in [Choose a device](device-setup.md).

## Eligibility and exact aliases

The version 1 helper eligibility projection advertises `eligibility_version: 1`
on every response, including revision confirmations. The helper excludes
disabled, hidden, configuration/diagnostic and C4-exported endpoints before
hashing its device list. The Coordinator validates descriptors and derives
family eligibility from their capabilities. An unchanged confirmation can reuse
the same pool and indices with one request.

For native discovery and companion responses with a missing or unknown
eligibility version, the shared `src/ha/choices.lua` policy reads registry
metadata only for catalog endpoints, in batches of at most 50 exact IDs. Missing
or foreign response IDs fail the scoped read. Device-less helpers stay on the
advanced manual path. Native groups remain independent supported endpoints. The
native projection checks integration and device ownership before returning its
small C4-export flag.

Native discovery can supply a hidden load when its registry entry is enabled,
its state confirms it is working, and it is the only usable representation of
that load. A compatible visible light with a verified wrapper relationship
represents the underlying switch in the picker.

Light offers binary switches/lights, dimmers and remote choices. Switch offers
binary targets and remote choices; dimming-only endpoints remain in Light.
Multiple independent endpoints on one device and equally named entries remain
separate. Only a verified non-inverted switch-as-light registry link can
collapse native aliases, and it never collapses a group or an inverted
relationship. Physical choices from the companion retain their independently
identified source endpoints; a separately linked controlled load never proves
equivalence.

The Coordinator retains one record pool with small family index lists. With an
older helper, each explicit opening rechecks scoped eligibility even if the
descriptors are unchanged. With version 1 eligibility, a registry edit that
changes picker choices changes the upstream revision. The Coordinator keeps that
upstream revision separate from its public revision, which incorporates the
eligibility contract and the family projection. An eligibility version change
requests fresh descriptors even when the upstream hash matches. Browsing uses an
explicit request and creates no consumer cache, polling or preparation side
effects.

The pure policy suite passes 25 checks and its catalog integration passes 32.
The latter covers the versioned projection, unchanged confirmation, mixed
versions, unknown versions, the legacy registry path and the native fallback.
The previously packaged real-HA checks verified family eligibility through the
legacy registry path. The same packaged Coordinator was then tested on HA
2026.11.1 with helper 0.1.2 and 0.1.3. Ten warm opens needed ten registry
requests with 0.1.2 and zero with 0.1.3. Median request-to-list time was 6.87 ms
and 3.21 ms respectively with logging and instrumentation off. These are
DriverWorks shim measurements. The lab report records the raw samples and
package hash.

## Selected state recovery

Discovery supplies choices. After selection, ordinary state recovery uses only
the entity IDs held by the Coordinator's existing membership table. The
Coordinator recovers eligible IDs with HA's authenticated `subscribe_entities`
command. Its routing is independent of the discovery source and whether the
optional Bridge is installed. The transport contract defines eligibility,
readiness, and exact fallback.
