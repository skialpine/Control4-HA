# Design

## Context

`src/ha/hub.lua` owns the selected-entity table, shared subscriptions, consumer readiness, and recovery lifecycle. `src/ha/connection.lua` implements the authenticated transport and exact REST state reads. The four-slot background snapshot queue currently begins reads after individual subscription confirmations. Existing `ha-connectivity` requirements require exact scoping, shared ownership, current-epoch evidence, and no replay of historical occurrences.

The standalone benchmark used the real Coordinator connection and Hub publication with synthetic consumers and the Bridge absent. Each controller completed eight measured pairs per size at 16, 64, and 128 selections. At 128, 256 state-recovery requests fell to four, and the largest observed JSON payload rose from 388 bytes to about 5.2 KB. Median authentication time remained about 2.8 seconds. Small synthetic payloads and one live change per entity do not qualify the packaged implementation or rapid transitions.

## Goals / Non-Goals

**Goals**

- Restore ordinary state promptly through the existing authenticated Coordinator connection.
- Retain a single state owner per entity, bounded work, and the current child-driver publication contract.
- Measure the state path separately from connection setup, command acceptance, and physical feedback.

**Non-Goals**

- Changes to Bridge discovery, gestures, LEDs, provider adapters, installation proof, or services.
- Changes to device discovery, command routing, reconnect backoff, or the event-sensitive subscription path in this rollout.

## Decisions

1. **Select by endpoint use.** Begin with an explicit allowlist for ordinary light, switch, input boolean, binary sensor, select, fan, humidifier, non-garage cover, and media-player state. Keep ordinary sensors on exact subscriptions because Home Assistant omits their last-reported timestamp from compact state. Qualify climate in this rollout only after preserving unit lookup, conversion, and failure behavior. Any endpoint needed by an event-sensitive or legacy consumer keeps the existing exact subscription, even if it also has an ordinary consumer. A Bridge-enabled wall control can have an ordinary load on the filtered path and a distinct gesture entity on the existing path.
2. **Keep ownership in the Hub.** Use native `subscribe_entities` with explicit deduplicated IDs and a maximum of 32 per request to begin qualification. Bound in-flight groups and parsing work using existing transport and lifecycle facilities. Route packets by request ID and connection epoch. On membership changes, replace only affected groups. Retire released IDs immediately and accept live publication from one source per entity during any overlap. A filtered-only path avoids the duplicate HTTP read for a verified snapshot. The exact subscription and queued HTTP path remains available for scoped recovery.
3. **Reconstruct state before publication.** Validate the initial state for each requested entity, then apply compact changes and attribute removals only to current state for that entity. Handle removals and re-additions explicitly. Preserve timestamps and context used by existing consumers where the API supplies them, along with climate and media projection. Reuse the Hub's existing snapshot, live state, removal, and readiness behavior so a first observation cannot replay an occurrence. Publish pre-confirmation input only after it has both valid snapshot and subscription evidence.
4. **Recover exactly and report failures.** On an unsupported command, a malformed or oversize response, a missing initial state, or a failed subscription that can be recovered, retire the affected filtered ownership before using the existing exact path. Limit fallback to IDs whose filtered state cannot be trusted. Keep permission errors distinct and visible, without automatic broader reads. Clear pending subscriptions, timers, and reconstruction state at reconnect or teardown. Preserve existing explicit refresh and command handling.
5. **Qualify with matched packages.** Compare the baseline and candidate with the same Home Assistant version, selected entities, and logging settings on older and newer controllers. Run identical ordinary recovery sessions with the Bridge installed and absent. Record sample counts, first and last ready p50 and p95, connection versus recovery time, requests, bytes, maximum message size, and sampled Lua heap. Start with the measured sizes and add realistic large attributes, outages, selection churn, and rapid changes. Verify the existing exact path for event-sensitive devices in the same mixed fixture.

## Risks / Trade-offs

- **Larger messages on older hardware** → Measure realistic media and other large payloads, enforce bounded decode and subscription work, and reduce group size or use exact fallback when the tested budget is exceeded.
- **Competing snapshots and deltas** → Validate ownership and revisions before publication. Test acknowledgments and queued callbacks arriving after a rebind, fallback, reconnect, or destruction.
- **Fast transitions and readiness** → Test live transitions and command feedback separately from recovery snapshots. Keep event-sensitive consumers and ambiguous targets on the existing path.
- **Connection timing can hide recovery gains** → Evaluate post-authentication recovery and complete reconnect independently. Maintain parity and require a repeatable recovery benefit on the representative mixed workload before enabling the path by default.

## Migration Plan

Use a local qualification build to compare both paths. The coordinated Control4-HA suite uses filtered recovery automatically for eligible ordinary endpoints. There is no installer setting. Release after parity and performance checks. Existing driver selections carry forward. A rollback uses the previous Coordinator build and its exact subscriptions. The optional Bridge remains independently installable.
