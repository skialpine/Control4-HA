# Proposal

## Why

Finite Labs now supplies a ThermostatV2 library and conformance kit. HA Thermostat and HA Humidifier can share that implementation and keep their existing Control4 controls and Home Assistant behavior.

## What Changes

- Update the OSS Copier template from `v0.9.119` to the latest tagged release, `v0.10.0`. Pin the resolved commit and include the optional `thermostat` module alongside `light` and `ui`.
- Adopt the API 2 capability model for Light and ThermostatV2. Keep static capabilities in `driver.xml` and let the libraries read them from Control4 at runtime.
- Route native thermostat dispatch, capabilities, display, feedback, presets, holds, scheduling and sensor behavior through `lib.thermostat` where its contract covers the suite. Retain Home Assistant discovery, scoped service calls, helper policy and required compatibility mappings in the suite.
- Preserve the Humidifier's humidity-only controls, both drivers' confirmed feedback, and all existing installer and Programming workflows. Update both suite drivers in place using their current package identities.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

None. The native climate requirements in `expand-ha-driver-families` remain the acceptance baseline for this implementation change.

## Impact

The update touches shared template output, provenance, build and packaging, plus the Thermostat and Humidifier adapters and their fixtures. Shared template changes require full-suite qualification. The proposal targets the Control4-HA suite. HA Gesture Bridge and Home Assistant configuration are outside its scope.
