# Tasks

## 1. Scope and own filtered subscriptions

- [x] 1.1 Add explicit eligibility in the shared Coordinator. Test native-only and Bridge-enabled loads, shared targets, uncertain or legacy ownership, and the exact path for gesture entities, doorbells, locks, alarms, and garage doors.
- [x] 1.2 Use the authenticated connection to subscribe to bounded groups of explicit IDs. Test deduplication, the initial 32-ID limit, request correlation, and the absence of broad state or registry requests.
- [x] 1.3 Reconcile affected groups on selection changes and teardown. Test last-owner release, rebind, late acknowledgment, reload, and reconnect. Verify one publication owner per entity and no leaked subscriptions. Document the routing rules in the Coordinator discovery and recovery contract.

## 2. Deliver current state and preserve exact recovery

- [x] 2.1 Normalize initial states, deltas, removed attributes, entity removals, and re-additions through existing Hub publication. Test missing initial data, invalid rows, unknown IDs, correct availability, and no duplicate or replayed Programming transitions.
- [x] 2.2 Preserve ordinary state projection and command correlation. Verify thermostat units before enabling filtered climate recovery, media metadata and artwork, switch confirmation, and standard commands and feedback with the Bridge absent.
- [x] 2.3 Add scoped fallback with the existing snapshot queue and retry budgets. Test unsupported WebSocket commands, permission rejection, timeouts, malformed or oversize messages, and stale replies after fallback. Verify healthy filtered endpoints issue no redundant HTTP reads.
- [x] 2.4 Add opt-in bounded timing through the existing diagnostics. Test that diagnostics do not change subscription routing or command order, and document authentication, request, first-ready, last-ready, and error boundaries.

## 3. Qualify the packaged Coordinator

- [x] 3.1 Run matched baseline and candidate packages on older and newer Control4 controllers using isolated Home Assistant. Compare 16, 64, and 128 selected IDs in mixed-family fixtures with the Bridge absent and installed. Record sample counts, p50 and p95, total reconnect time, request counts, payload bytes, largest message, and sampled Lua heap.
- [x] 3.2 Repeat with realistic large attributes, outage-time changes, rapid state transitions, and selection churn. Verify fresh first state, exactly-once live feedback, preserved event-sensitive subscriptions, and no state or event replay at reconnect. Record the supported workload bounds and any remaining qualification gaps.
- [x] 3.3 Verify the candidate shows a repeatable recovery gain and preserves command and event behavior before releasing it for eligible endpoints. Run the full suite and package checks, document the acceptance evidence and rollback path, and verify the prior Coordinator package still restores the same saved selections.

### Qualification evidence

The controller benchmark uses an isolated standalone package built from the
Coordinator's transport and Hub modules. The same package exercises both
routes against synthetic mixed-family states. It covered 16, 64, and 128
selections with eight measured pairs per size without the Bridge and four
with it. The Bridge-installed fixture loads the integration and registers its
services. Live updates use synthetic event entities. The final routing keeps
Sensor drivers on exact recovery to preserve their last-reported Programming
value. The controller timings reflect the earlier routing.

The controller outage pass ran two pairs per controller at 128 selections
with the Bridge loaded. Each trial rebound eight targets, changed state
while disconnected, and recovered 128 fresh snapshots without replay.
Live feedback stayed ordered and events retained exact subscriptions. The
largest filtered WebSocket frame was about 38 KB.

Filtered recovery is automatic for eligible endpoints in the standard
Coordinator package. The suite and package checks passed. A simulated rollback
restored the same 64 selections using exact subscriptions. A hardware smoke
test with the staged package observed the default filtered subscription and
retained a temporary Light's saved selection when rebound to the exact
baseline package. A second hardware run confirmed an isolated Light command,
three live Event reports, and an in-place rollback of the temporary
Coordinator without a Director restart. The Coordinator kept its device ID,
and both child drivers recovered their saved selections through exact
subscriptions.

The demo-lab run verified a command and confirmed Switch feedback, a
Gesture Bridge double-tap that triggered Control4 Programming, and a
reconnect snapshot that did not replay an offline gesture. A subsequent live
double-tap triggered Programming again. The Event test archive declared the
existing press ID in XML for Programming setup and used identical runtime
Lua. The demo load was restored and the temporary devices were removed.
