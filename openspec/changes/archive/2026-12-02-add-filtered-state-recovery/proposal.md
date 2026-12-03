# Proposal

## Why

The Coordinator currently opens one Home Assistant trigger subscription and queues one HTTP state read for each selected entity when reconnecting. In paired standalone tests with 128 selections, filtered native WebSocket reduced median recovery after authentication from 449 ms to 104 ms on an older controller and from 557 ms to 71 ms on a newer controller.

## What Changes

- Recover eligible ordinary device state through native Home Assistant WebSocket subscriptions filtered by selected entity IDs, with the same policy whether the Gesture Bridge is installed or absent.
- Keep the existing subscription and exact snapshot path for gesture and other event entities, locks, alarms, garage doors, and endpoints with uncertain eligibility. Preserve Bridge preparation, button gestures, and supported LEDs.
- Preserve readiness, event ordering, and selection ownership. Use bounded exact-entity recovery when the filtered path cannot supply valid state and the existing path can recover it.
- Qualify the packaged implementation on older and newer controllers with mixed selections, realistic payloads, changes during outages, and a separate look at connection setup time.

## Capabilities

### New Capabilities

- `selected-state-recovery` covers reconnection and live state delivery for selected Home Assistant entities across the Coordinator connection and child drivers.

### Modified Capabilities

## Impact

Control4-HA Coordinator transport, Hub state handling, tests, and qualification documentation. The change uses Home Assistant's native WebSocket API and preserves the existing picker, Bridge, driver bindings, and command contracts.
