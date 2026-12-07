# Pinned Light library correction qualification

Withdrawn on 2026-12-07. The Light library copies are back to template v0.10.8
as delivered, apart from the per-device Extras flag recorded in
`provenance/sources.json`. The command intent and `Light:destroy()` corrections
below are gone, and the record is kept only as history.

Base: Finite Labs template v0.9.111, `5efdae849b32d8739d23e4750c0b6e4d60f754c9`.

Local correction: direct commands carry additive `intent = on/off/level`,
distinguishing a logical On from a numeric request even when levels match.
Software steps, pre-on, stop and color commands retain their existing numeric
contract. API remains 1 because existing adapters can ignore the added field.
The `Light:destroy()` correction recorded below was withdrawn on 2026-12-07: the
library's Lua state ends with the driver, as the template expects.

Changed runtime paths: `src/lib/light.lua`, `src/lib/light/types.lua`,
`src/lib/light/motion.lua`, `src/lib/light/handlers.lua`. Exact hashes and
change descriptions are recorded in `provenance/sources.json`.

Verification performed locally:

- Focused adapter/lifetime regressions: 19 assertions passed, including logical
  On versus explicit full level, duplicate destroy, stale callbacks, walked
  timers, fault-injected cleanup, handler ownership and destruction during send.
- All 20 template Light behavior/component suites passed against these local
  libraries. The original motion golden test initially rejected the added field;
  seven expected commands now include its explicit intent, with all prior
  numeric/timing expectations retained. Motion then passed 267 assertions.
- The delegated target controls, command intent and teardown contract is pinned
  at hash 1652266875 by the adapted template contract test (3 assertions
  passed). The original contract hash is deliberately not represented as
  unchanged.

These are virtual-clock and proxy-shim results. They do not establish physical
timing, Navigator rendering or native Director qualification. The suite's
packaged HA adapter conformance rig belongs to the subsequent control tasks.
