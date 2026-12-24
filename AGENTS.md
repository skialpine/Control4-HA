# Project instructions

Before any work in this repository, read
[the shared instructions](resources/extend/agents.md) in full and follow them.
This file adds what is specific to this repository, and wins where the two
differ. In particular, never merge a pull request without a clean audit of its
final code commit.

# This project

- A ruleset on `main` blocks a merge until every review thread is resolved and
  the `build` check passes. GitHub deletes a merged pull request's head branch.
- Follow `documentation/build.md` for a release.
- Call the Home Assistant Community Store "the Home Assistant marketplace", not
  HACS.
- Keep common HA transport, setup, migration and lifecycle behavior in shared
  `src/ha` modules, and build what the templates lack there or in the drivers.
- For every Finite Labs template update, review the old-to-new diff under
  `example-driver/drivers/example_light` and import applicable fixes into the
  corresponding suite paths. Record the fix, its regression test and any
  inapplicable changes in `documentation/template-reuse.md`.

# Template copies

`provenance/sources.json` records each file copied from the Finite Labs
template. In an audit or review, check only a copy's provenance: it exists, its
hash matches, and its `changes` text follows this rule.

A provenance entry records a copy; it never approves a change to one. Every
copy's `changes` reads `Unmodified copy`, apart from Copier's rendering of the
project's answers and a change the owner approved as pending upstream. Such a
change names its upstream pull request in its `changes` text, and the copy is
taken as delivered once that request merges or closes. Restore any other changed
copy you find.

# Predecessor drivers

Each suite driver offers one feature set: the superset of its BP, legacy and
suite predecessors, available to every installation. Never show, hide, enable or
restrict a feature, setting, connection or Programming item based on which
predecessor a device came from. An updated or migrated device may start with its
predecessor's saved values, which the installer can change like any other
setting. A new installation, an in-place update and a migration must look the
same: the same properties, names, order, connections and Programming items.

Update each original BP driver in place by keeping its file name, model, proxy
type, connection IDs, property names and Programming IDs. Replace a device
through migration only when a functional change cannot be made to the existing
device, such as a different proxy type, and record that reason. Package
independence is not a reason to replace a device; the goal is the smoothest
customer path from the predecessor.

Every predecessor moves to the suite by an in-place update or a guided Quick
Setup migration, never by a by-hand replacement where the installer re-creates
connections or Programming. A predecessor without one is a gap to implement, not
a limit to document.

Match a predecessor's functionality (what triggers a feature, which settings
control it, which commands and parameters it uses), never its user-facing
wording. Write notifications, descriptions and documentation in the project's
own words. Property names that migration must recognize are data and may be
read.

# Latency qualification

Every common user operation must have opt-in, bounded latency instrumentation
and a recorded benchmark before the feedback handoff. Reuse the prior timing
work across the Light/Switch prototype, Coordinator and HA Gesture Bridge. Cover
control, gestures, feedback, selection/discovery, preparation, startup and
recovery; include linked-C4, scene/group and LED operations as implemented.
Separate local processing phases, HA service acceptance, confirmed feedback and
HA-clock gesture acknowledgment. Record sample counts, distributions, clock and
logging settings. Never label acknowledgments as physical response or divide a
round trip into an assumed one-way latency. Diagnostics must not gate control,
change command ordering, create polling or require verbose logging.
