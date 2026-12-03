# Proposal

## Why

The device picker discards its displayed list on close and reads every page on reopen even when the Coordinator verifies the same revision. The Bridge-backed cold path also requests native registry metadata for choices already covered by the Bridge.

## What Changes

- Reuse a complete list within the open Device Setup view after an unchanged confirmation from the Coordinator.
- Narrow native registry enrichment on the Bridge-backed path where the Coordinator can prove the omitted rows add no choices or metadata. Preserve the full path when that proof is incomplete.
- Retain bounded template discovery for setups without the Bridge. Use controller benchmarks to qualify changes to the shipped picker.

## Capabilities

### New Capabilities

- `picker-catalog-delivery` covers revision-confirmed reuse of already delivered pages and safe narrowing of companion catalog enrichment. The in-flight `device-setup` capability continues to own picker behavior and selection rules.

### Modified Capabilities

## Impact

Shared Device Setup JavaScript, the setup command and response contract, Coordinator catalog delivery and selection policy, and packaged hardware qualification. The Bridge's legacy catalog transition is tracked as `improve-device-picker-performance` in HA Gesture Bridge.
