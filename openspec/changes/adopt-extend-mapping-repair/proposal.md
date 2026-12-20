# Proposal

## Why

When an original Home Assistant device disappears, the installer needs to reconnect its existing Control4 driver without rebuilding Programming. Quick Setup can already resume an unfinished addition, but that operation cannot safely replace a saved source.

## What Changes

- Adopt the shared Extend picker and mapping repair contract through a separately verified template revision.
- Show missing selections independently of the live catalog. Allow an installer to review and confirm a compatible replacement while preserving the local device, pending edits and other assignments.
- Keep current gesture identities, bindings, settings and linked targets through adoption. Exercise Light and Switch as the first compatibility fixtures.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `device-setup` gains reviewed reassignment of missing sources in Quick Setup.

## Impact

The Coordinator, shared HA selection modules, installer guidance and compatibility tests change together. The Extend template owns common behavior. The Control4 project adapter adopts it independently under `bridge-control4-projects`. The Home Assistant marketplace event format stays unchanged.
