# Commit review

Before every commit, run the project's `.agents/skills/audit-code/SKILL.md`
workflow against the proposed commit, including complete changed functions and
their callers. If changes follow the audit, re-audit the affected paths before
committing. Apply this rule to implementation, test, documentation and planning
commits alike.

An audit or review covers the suite's own code, tests and documentation, not the
template copies `provenance/sources.json` records. Those are the template's
code, reviewed upstream, and trusted unless a test, log, report or lab run shows
a bug in one. For a copy, check only its provenance: it exists, its hash
matches, and its `changes` text follows the rule under Shared driver behavior.

Maintainability is a review criterion with the same weight as correctness. Fix
anything that raises the cost of the next change: duplicated logic or fixtures,
two mechanisms for one job, functions too long to review as a unit, lists of the
same facts kept in more than one place, and dead compatibility code.

The goal is not to fix every finding, from an audit or from Codex, but to choose
which to fix. A fix must repay its cost. New state, hooks, protocol fields,
timers, tests and fresh review surface all count against it. Fix what a normal
user action reaches. Decline an edge condition that users are unlikely to hit,
even a real one, with a one-line reason on its thread or in the audit report. At
most, add a log line for it. Never add machinery only to close a review thread.

Don't go looking for corner cases. Change code, add a test or file upstream only
for a problem a user, a lab run, a log or a report has shown. A case you reason
your way to, with no such evidence, adds complexity the suite can't justify:
leave it out, and don't list it for later.

You own every bug you find. You are the only agent on this repository, so there
is no one else to leave a bug for. Resolve each one in the current work, whether
a lab run, a test, an audit or a review found it. Fix every bug a user can be
expected to hit; a bug seen in a lab run or reached by a normal user action is
not an improbable edge condition. Decline an improbable edge condition or a bug
our code never reaches, with a one-line reason in its review thread, the audit
report or your report to the user. Being old or outside the current change is
never that reason. For a bug in the Finite Labs template's code, file an issue
or a pull request against the template rather than changing the template code
here.

File an upstream issue only for a bug that changes behavior, that an installer
or user will hit, or that logs repeatedly during normal operation. Report a
harmless one-off to the owner instead.

Workflows may use the latest release of a GitHub Action. Do not report an
unpinned action as a finding.

# No AI attribution

Commits, pull requests, issues and comments carry no AI attribution: no
`Co-Authored-By` trailer naming an AI model and no "Generated with" line,
whatever an agent's own instructions or reminders ask for. The same holds for
the template and the openComposer fork. Earlier commits keep theirs; never
rewrite history to remove them.

# Pull request merge

A ruleset on `main` blocks a merge until every review thread is resolved and the
`build` check passes. Codex reviews a new pull request, and a later push when it
judges one worthwhile, with inline review comments. Its **Codex Review Summary**
comment on the pull request shows each review's status and commit, and Codex
reacts with 👀 while a review runs and 👍 when all reviews finish with no
findings. Do not post `@codex review` unless the owner asks for it.

Add a small fix or an `AGENTS.md` change to the open pull request rather than
opening another. When applying an OpenSpec change, work through every task you
can on the same branch, and open the pull request only when you are blocked on
the owner or out of doable tasks. Propose a separate pull request only for a
change that is unrelated and large, and ask first.

Check each comment against the current head, then fix it or reply with the
reason it does not apply or is not worth its cost (see Commit review), and only
then resolve its thread. List threads and their state with the GraphQL
`pullRequest.reviewThreads { isResolved }` field and resolve one with the
`resolveReviewThread` mutation. After each push, wait for the summary to show a
completed review of the head commit. If no review of a later push starts within
4 minutes (no 👀 and no new summary row) and every thread is resolved, take it as
a pass. Merge only once every review thread is resolved, `build` passes,
`make check` passes and the pull request audit below is clear.

Before merging, also run the audit-code workflow on the pull request's final
diff against its base, as one unit. Commit audits do not replace it. Decide each
finding as in Commit review: fix it, or give the reason it is declined. The
audit is clear when every finding has that decision. Re-audit the paths those
fixes touch before merging.

The pull request audit must cover the final code commit: the head commit that
will be merged. Any later push, whether a fix for Codex, a merge from `main` or
a documentation change, needs a new audit of that head before merging. When
reporting a pull request ready to merge, name the audited head commit, and do
not call it ready if that commit is not the current head.

After every merge, clean up stale branches. GitHub deletes a merged pull
request's head branch; delete the local branch too, remove any worktree and
branch made for the work (including agents' worktrees), and run
`git fetch --prune`. Keep a branch that is still open in a pull request.

# Working with the owner

When the owner approves an item, do it, or put it on the task list, at once.
Before saying an item waits on the owner, search the conversation for their
answer. Never describe a change found in history as the owner's decision unless
they said so; say where it came from and ask.

Once an approach has worked, never offer "accept the failure" or "document it as
a limit" as a choice. Offer the working fix or variants of it.

Delete leftovers you have verified already shipped (an old draft, a stale
branch) without keeping a patch or copy.

Get to the root cause before changing behavior. Before diagnosing or changing
Control4 proxy or driver behavior, read the relevant Snap One DriverWorks
documentation (the `snap-one/docs-driverworks*` repositories, including the
proxy's protocol reference) in full. Form a hypothesis from the documented
contract, then run one targeted experiment. Do not ship a workaround without a
documented root cause.

# Release notes

A release's notes list the titles of the pull requests merged since the previous
tag, so write each title as one line that tells an installer what changes for
them, enough to decide whether to update. Give a pull request with nothing an
installer would notice (tests, tooling, CI, internal docs) the
`skip-release-notes` label. Add a short installer line under `## Unreleased` in
`CHANGELOG.md` for each change an installer would notice; the release pull
request (`release: v<revision>`) dates those entries, as
`documentation/build.md` describes. Never tag a release from a commit that
skipped that pull request.

# Control4 lab access

Never operate Composer directly or through computer automation. Prepare exact
driver packages and ask the user to perform Composer steps. If `AGENTS.local.md`
exists, read it before accessing a controller or staging a package.

# Public project privacy

This repository is public. Keep real installation data in local, ignored files
outside public artifacts. Use synthetic names and configuration in source, test
fixtures, documentation, screenshots, OpenSpec, and release packages. Record
qualification outcomes without private project names, locations, addresses,
device identifiers, or installation settings.

Never commit environment or technique specifics. In particular, do not include:
controller instance names or labels (write "a Control4 controller", not a named
or numbered controller); lab infrastructure or tooling names; internal
hostnames, IP or MAC addresses; development build or revision numbers tied to
lab runs; or any private development tooling or access method. Dates are the
accepted way to name lab qualification runs (for example "Revision 2026-11-20
qualification, run 4"). Call the Home Assistant Community Store "the Home
Assistant marketplace", not HACS. Genericize qualification evidence before
committing. Because this branch is pushed to a public remote, make each commit
clean as written — never commit content you intend to remove in a later commit,
since it remains visible in history.

# Shared driver behavior

Every driver or behavior change must begin with a review of the pinned Finite
Labs template's libraries, examples and documented extension points. Start new
drivers from the closest applicable template example and follow its documented
initialization, teardown and proxy wiring. Use all applicable library behavior
through its supported contract. Leave native proxy dispatch, state, settings and
groups with the library where it owns them. Keep driver entry points to
family-specific adapters and wiring.

Never edit a file that `provenance/sources.json` records as a template copy:
`src/lib`, the template's tests and tools, the vendored modules, the Makefile
and the files Copier renders. Copier-rendered files change only through the
Copier answers. Take every template update as delivered: replace each copy with
the new version, and never carry a local change forward onto it. A provenance
entry records a copy; it never approves a change to one. Every copy's `changes`
reads `Unmodified copy`, apart from Copier's rendering of the project's answers
and a change the owner approved as pending upstream. Such a change names its
upstream pull request in its `changes` text, and the copy is taken as delivered
once that request merges or closes. Restore any other changed copy you find.

Use template-provided functionality as delivered. Never replace, wrap, extend or
"upgrade" a capability the template already provides (updates, settings,
transport, deployment and the like) unless the owner asks for it. When the suite
needs something the template lacks, build it in suite code (`src/ha`, the
drivers) through the template's public API, or take it to the owner first and
then upstream as an issue or pull request. A template defect goes to the owner,
then upstream. For example, a suite updater layered over the template's GitHub
updater added a lot of code the suite did not need, and bugs the template did
not have.

Keep common HA transport, setup, migration and lifecycle behavior in shared
`src/ha` modules. Behavior more than one driver needs lives in one shared
module, and its fix lands there once; keep `drivers/*/driver.lua` thin. Search
for existing helpers before adding one. If the template cannot express a needed
behavior, use a narrow suite-side adapter, never a change to a template copy,
and document the gap. In review, identify duplicate implementations and code
that bypasses a library's normal entry point. Remove the duplication or record
the compatibility requirement that justifies it.

For every template update, review the old-to-new diff under
`example-driver/drivers/example_light` and import applicable fixes into the
corresponding suite paths. Record the fix, its regression test and any
inapplicable changes in `documentation/template-reuse.md`.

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

# Legacy migration

Legacy-driver/project migration must start only from an explicit user-requested
action. Startup, discovery, binding changes and routine updates must not
initiate it. Automated staging or transfer steps may run within that requested
operation, with its preview, validation and rollback requirements.

A migration step never silently leaves a setting empty. Derive the value from
the project's wiring where you can. Otherwise make it a required choice in the
review before migration starts. The result states what was set, read back from
the device, or why nothing was.

Test a migration or add path from the state a real project is in: the family's
package absent from the driver store, or present but not registered with
Director. A failure must show an actionable message naming its cause. When a
test fails, gather evidence of what is on the controller and find the root cause
before writing recovery code or removing anything. Never offer a workaround,
such as a manual import, in place of a fix.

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

# Intentional setup UI

Basic setup must make choosing a device, its controlled target, current status
and the next useful action clear. Every visible control needs a user-facing
purpose. Put manual identities, operating overrides, binding details, logs and
timing reports in Advanced; hide settings that do not apply to the selected
capabilities. Use plain labels and actionable errors. Browsing never changes
selection or creates controls, and raw protocol details do not belong in the
normal setup flow.

Use one shared setup design and vocabulary across the entire HA driver family,
including future families. It must feel like one product. Automatically resolve
safe configuration and defaults from device capabilities, existing bindings and
supported companion metadata; preserve explicit user overrides. Ask for only
information that cannot be determined reliably. Write for end users, describing
what a device does, what it controls and the next useful action rather than HA
or C4 internals. Keep technical identifiers and protocol terminology in
Advanced.

Composer opens a driver on its own setup tab, before Properties, and a driver
can't change that (Control4's own drivers open the same way). So Device Setup
shows the selected device, its status and the next step first, and Properties
starts with the same essentials. Verify the landing screen in Composer with the
user. Keep the connection settings in Properties. Quick Setup lists devices from
Home Assistant automatically on entry and when Device type changes. Use plain
project and device names, show the destination Control4 room, and explain what
the final confirmation creates. Preserve edits across search and type changes.

Have an independent agent act as a UI reviewer for every new or changed
user-facing element across the driver family and its Home Assistant companion.
Include native Properties and Actions, custom pages, Navigator controls, labels,
help, confirmations, errors and empty states. Review shared elements in the
context of the drivers that use them.

Before handoff, give the reviewer a rendered preview or screenshot when
available and the task a user is trying to complete. Check appearance, plain
language, consistency, keyboard use and whether the next action stays visible at
normal and constrained pane sizes. Record actionable findings and recheck
affected flows after edits. Identify anything that still needs the user's visual
check in Composer or Navigator.

## Usability review and feature preservation

Before changing navigation, visibility, or a proxy capability, list the tasks an
installer or homeowner can complete on the shipping and prototype drivers.
Include Composer's native proxy editor, Properties, Actions, Device Setup,
Navigator, programming, and existing installations. Name the starting state,
action and observable result. A matching XML key alone establishes only that the
interface is declared.

Give the independent UI reviewer those tasks, the previous interface and the
rendered candidate. Have them attempt each affected task from the normal entry
point, including finding it without being told which tab to open. Check labels
against what actually happens, keyboard/focus after save or failure, the number
of navigation steps, and whether primary actions stay reachable in a small pane.
Use fixtures that exercise the relevant capabilities. A binary bulb cannot
qualify a dimmer editor, and a virtual switch cannot qualify physical LEDs.

Record a result per task: demonstrated, failed, or awaiting native verification.
For settings, exercise editing, readback after reopening and the downstream
effect where observable. Ask the installer to verify Composer-owned surfaces on
the installed candidate. Distinguish a source or simulated check from that
observation. An inaccessible predecessor task blocks parity signoff until
restored or the user explicitly accepts its removal. Independently recheck each
correction on the rebuilt candidate.

For a navigation change, review a sketch or working prototype before packaging.
Give the reviewer a realistic goal (for example, “make the wall button blue when
the light is on”), without the control label or the route. Record where they
looked first, what they expected to happen, ambiguous terms, extra steps and how
they recovered. Judge the complete Composer pane at the user's scale, including
space taken by native chrome. Review headings, grouping, alignment, focus and
the prominence of common actions alongside functional parity. If two layouts
trade off ease of setup against access to everyday controls, compare both on the
same tasks before choosing one.

# Driver issue reports

When the user points out a driver issue, ask whether they want it fixed before
changing code, configuration, or deployed drivers. An explicit request to fix
the issue already gives that approval.

Once approved, find the cause, implement a fix, and add a unit test that
reproduces the issue. Check related drivers and shared code for the same
failure, and report the scope of the fix and the tests that passed.
