# Design

## Context

Both drivers enter through `ha.device-driver` and share `ha.endpoint-adapter` and `ha.thermostat-proxy`. The Climate adapter owns HA translation, range write serialization and much of the native presentation. `ha.climate-comfort` owns presets, holds, Extras and explicit helper handling. `ha.humidity-control` combines native presentation with HA-specific limits and service behavior.

Finite Labs' API 2 reads static capabilities from the proxy's committed `driver.xml` at first use. The driver constructs its library instance at chunk load with only the settings the XML cannot represent. It still declares each selected device before reporting current state. Adopt that model for Light and both ThermostatV2 drivers. [Template contract](https://github.com/finitelabs/control4-driver-template/blob/v0.10.0/template/src/lib/thermostat/types.lua) · [Template PR 278](https://github.com/finitelabs/control4-driver-template/pull/278)

Supported Director versions can lack `GetCapabilityById`. On one such controller,
both climate drivers stopped during startup after an update. Bundle a lookup
table generated from the same static XML declarations and use it when the method
is absent. Keep the native capability query on controllers that expose it.
Exercise packaged Light, Thermostat and Humidifier with the query disabled.

## Goals / Non-Goals

**Goals**

- Make the library the sole owner of supported native proxy behavior while retaining the suite's HA contracts and the installer workflows in the existing native climate spec.
- Keep the template update independently reviewable and verify the final artifacts through the same build, deployment and update paths customers use.

**Non-Goals**

- New climate controls, changes to supported OS versions, a new HA transport, or adopting other optional proxy libraries as part of this migration.

## Decisions

### Pin the tagged template and review local changes before regenerating

Use Copier with `light ui thermostat`, preserving OSS distribution, cloud diagnostics disabled and the Coordinator's embedded driver inventory. The new pin is `v0.10.0` at `340e597f455ad9b9dfd51f7dbc73534b02a0e41b`. The intermediate v0.9.132 baseline qualified the WebSocket, updater and packaging changes. Apply the upstream Light example's API 2 changes by carrying the former compiled Light capabilities into the committed driver XML. Retain the suite's bound-control behavior, logical power intent, disposal and timing hooks. Compare the old and new capability blocks directly and rerun the template's XML-backed Light conformance and suite packaging checks. [Tagged source](https://github.com/finitelabs/control4-driver-template/tree/v0.10.0)

### Use one library instance and one native owner per driver

Construct the library at chunk load with an API 2 profile for non-XML settings and an adapter that binds to the existing HA lifecycle. Connect `start`, `declare`, `report`, `lost` and reset to real readiness, entity selection, capability changes and teardown. Declare the static capabilities in each driver XML and verify the loaded profile in conformance. Use the library's command and reporting interfaces for temperatures, modes, native scale, holds, presets, sensors and Extras. Retain existing settings names and Programming IDs, HA-derived variables and events, and the explicit mappings to HA helpers. Convert between HA's unit and the library's raw Celsius at the adapter boundary. Keep HA numeric range and resolution validation, including user limits and humidity step, wherever the profile cannot express it. Preserve native proxy/room and sensor bindings. Retire the shared proxy shim and duplicate native handlers after qualifying their replacements.

The Humidifier exposes humidity controls. The template currently requires a setpoint model and emits `has_temperature=true` even on the inspected upstream main. Validate a true humidity-only profile through the library, committed XML and native controls. Prefer an upstream contract extension, or use a narrowly scoped, documented patch with conformance coverage. Preserve the HA-reported humidify/dehumidify role, power, mode choices and legal humidity range/step. Use the same HA humidity translation for Thermostat's linked humidifier. On the suite Humidifier, mirror confirmed humidity into the opening Navigator dial and label it % Humidity. The proxy also exposes the mirrored number through its temperature variables. Keep temperature controls disabled and the humidity variable authoritative.

### Upstream proposal for humidity-only drivers

Proposed PR title: **Support humidity-only ThermostatV2 profiles**.

A Humidifier or Dehumidifier needs the native humidity surface without a fake
thermostat setpoint. The v0.10.0 reader rejects a driver XML with all HVAC setpoint flags
false, and dynamic capabilities still advertise temperature. Preserve the existing defaults and add an explicit humidity-only
profile. The committed XML and runtime capabilities should suppress temperature,
scale and HVAC setpoint controls while retaining connection status, current
humidity, supported modes and humidity setpoints. Temperature requests and
reports should have no effect for this profile. Cover humidify-only and
dehumidify-only fixtures, and verify that existing thermostat profiles retain
their capabilities and behavior. Keep confirmed feedback, HA service behavior
and scheduling policy out of this upstream change.
[Upstream capability implementation](https://github.com/finitelabs/control4-driver-template/blob/v0.10.0/template/src/lib/thermostat/caps.lua)

### Preserve confirmed feedback and command scope

The upstream ledger presents a sent value immediately by default. Preserve the suite's current confirmed-only presentation and Programming through a supported library option if qualification demonstrates one, or add a narrow opt-in contract extension and conformance case. Verify that a zero feedback window, if considered, actually suppresses premature output. Keep retry disabled for HA writes unless existing semantics already require it. A successful HA service reply acknowledges the request. An authoritative HA report supplies the value. Treat intermediate and settled reports distinctly. Correlate refusal and pending writes to the active connection, current selection and relevant helper role. Discard stale callbacks after reconnect, deselection or helper replacement.

Send a dual setpoint as one complete HA range, preserve the confirmed opposite bound on a single-side edit, and serialize rapid edits across service acknowledgments. Preserve service order for a native schedule/preset and any subsequent mode or helper commands. Keep only the HA-specific combination and lifetime handling needed for those semantics. A library's range normalization must preserve the suite's refusal of invalid or inverted targets without a service call.

### Carry persisted comfort behavior forward

Use the library's preset and schedule path for native schedules and its hold model wherever it expresses the existing policy. Preserve the library-independent HA comfort selection/mode mapping and verified clear-hold and humidity targets. Compare the old saved preset format, event references and timed/permanent hold state with the library's restore contract. Use one idempotent compatibility mapping for any proven storage gap, keeping the old data available for rollback before replacing ownership. Cover existing precision properties, `FORCED_STATE`, the remote temperature input and fallback, and running with a missing helper. Keep HA controls usable when only an optional helper is lost.

A tagged-library probe also reproduced a timed-hold incompatibility. The
library-owned hold menu has Off, Until Next and Permanent. With device-owned
holds, a scheduled preset still applied during a simulated two-hour hold.
Preserving the suite's current behavior requires an explicit scheduler
extension or a documented boundary that leaves the hold and schedule policy
with the HA adapter while the library owns their native presentation. Review
that decision before migrating the existing comfort workflow.
[Upstream scheduler](https://github.com/finitelabs/control4-driver-template/blob/v0.10.0/template/src/lib/thermostat/events.lua)

## Risks / Trade-offs

- Shared update changes startup or package behavior across the suite → qualify the template baseline before thermostat wiring and run an end-to-end suite build and verification again after it.
- The library differs from current user-visible behavior → verify the smallest compatibility extension through normal native entry points. Any unresolved feature gap blocks release for the affected drivers.
- A package grows beyond the limit an installed updater can handle → record standalone and embedded archive sizes, enforce the applicable OSS build budget, and retain the current 4 MiB transition ceiling for older updaters.
- Confirmation appears slower on an older controller → compare baseline and candidate using the same fixtures and bounded instrumentation. Distinguish local dispatch, service acceptance and confirmed feedback. Investigate repeatable regressions before handoff.

## Migration Plan

1. Build both candidate drivers and verify package identity, binding and Programming inventories against the current suite. Check the exact standalone and embedded archives and retain the baseline packages.
2. Rehearse a fresh install and an in-place update of existing test instances with saved native settings, linked helpers and Programming. Check reload, restart, reconnect and removal while asynchronous work is pending. Leave the separate predecessor migration workflow unchanged.
3. Provide exact packages and test steps to the installer for native Composer and Navigator verification. Use isolated test instances and a backed-up test project. Keep existing production driver instances out of qualification.
4. Rehearse rollback with a project backup and baseline packages. Verify saved settings, schedules, bindings and HA feedback after restoration. Promote through the normal suite release process only once the template and both drivers pass qualification.
