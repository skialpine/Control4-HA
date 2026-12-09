import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import vm from "node:vm";
import elementLookup from "./html-fixture.mjs";

function fixture(options = {}) {
  const page = fs.readFileSync(path.join(import.meta.dirname, "../src/ha/switch-upgrade-ui.js"), "utf8");
  const listeners = {};
  const sent = [];
  const timers = new Map();
  let timerId = 0;

  function element() {
    let text;
    const node = {
      className: "",
      children: [],
      get textContent() { return text; },
      set textContent(value) { text = value; this.children.length = 0; },
      dataset: {},
      classList: {
        toggle(name, on) {
          const names = node.className.split(" ").filter((item) => item && item !== name);
          node.className = (on ? [...names, name] : names).join(" ");
        },
      },
      contains() { return false; },
      querySelectorAll() { return []; },
      closest() { return null; },
      appendChild(child) { this.children.push(child); },
      setAttribute() {},
      focus() { document.activeElement = this; },
      addEventListener(event, callback) { this[event] = callback; },
    };
    return node;
  }
  const get = elementLookup(element, "src/ha/switch-upgrade.html");
  const document = {
    body: element(),
    getElementById: get,
    createElement: element,
    createTextNode(textContent) { return { textContent, children: [] }; },
  };
  const context = {
    document,
    window: { location: { search: options.search || "" } },
    URLSearchParams,
    AbortController,
    Promise,
    fetch: options.fetch,
    Kit: {
      apiHost: options.apiHost,
      sendCommand(_, params) { sent.push(params); },
      listen(event, callback) { listeners[event] = callback; },
    },
    setTimeout(run, delay) {
      timers.set(++timerId, { run, delay });
      return timerId;
    },
    clearTimeout(id) { timers.delete(id); },
  };
  vm.runInNewContext(page, context);

  function reply(data, request = sent.at(-1).request) {
    listeners.HA_SWITCH_UPGRADE_REPLY({ ...data, request });
  }
  function advance(delay) {
    const item = [...timers].find(([, timer]) => timer.delay === delay);
    if (!item) return false;
    timers.delete(item[0]);
    item[1].run();
    return true;
  }
  return { context, document, sent, get, reply, advance, connected: listeners.HA_ADD_CONNECTED,
    progress: listeners.HA_SWITCH_UPGRADE_PROGRESS };
}

test("Quick Setup recovers from unsettled driver versions while Home Assistant is connected", () => {
  const { context, sent, get, reply, advance } = fixture();
  const next = get("migration-next"), refresh = get("migration-refresh"), summary = get("migration-summary");
  context.SwitchUpgradePage.connect();
  reply({ count: 1 });
  reply({ waiting: "driver_versions" });
  assert.match(summary.textContent, /drivers to report matching versions/);
  assert.equal(next.hidden, true);
  assert.equal(refresh.hidden, false);
  for (const delay of [2000, 4000, 8000]) {
    assert.equal(advance(delay), true);
    assert.equal(sent.at(-1).action, "scan");
    reply({ waiting: "driver_versions" });
  }
  assert.equal(advance(8000), false);
  assert.match(summary.textContent, /refresh this list/);
  refresh.onclick();
  assert.equal(sent.at(-1).refresh, true);
  assert.match(summary.textContent, /Checking for older/);
  reply({ rows: [{ id: 1, family: "light", name: "Old Patio Light", room: "Patio", state: "ready" }] });
  assert.equal(next.hidden, false);
  assert.equal(next.disabled, false);
  assert.equal(next.textContent, "Review 1 driver");
});

test("Quick Setup handles Home Assistant connecting before a waiting scan replies", () => {
  const { context, sent, get, reply, connected, advance } = fixture();
  context.SwitchUpgradePage.connect();
  reply({ count: 1 });
  connected();
  reply({ waiting: "home_assistant" });
  assert.deepEqual(sent.map((message) => message.action), ["availability", "scan", "scan"]);
  reply({ waiting: "home_assistant" });
  assert.match(get("migration-summary").textContent, /Waiting for Home Assistant to connect/);
  assert.equal(advance(2000), false);
  connected();
  reply({ rows: [{ id: 1, family: "light", name: "Old Patio Light", room: "Patio", state: "ready" }] });
  assert.equal(get("migration-next").hidden, false);
});

test("Quick Setup checks status when completion arrives before the running reply", () => {
  const { context, sent, get, reply, progress } = fixture();
  const row = { state: "review", id: 62, family: "light", name: "Porch", room: "Outside",
    message: "Prior scene instructions" };
  const saved = { saved: true, token: "scene-move" };
  const upgraded = { ...row, state: "upgraded", message: undefined, oldDriver: "Porch (old driver)" };
  context.SwitchUpgradePage.connect();
  reply({ pending: true });
  reply({ ...saved, rows: [row] });
  get("migration-next").onclick();
  progress({ ...saved, running: false, rows: [upgraded] });
  reply({ ...saved, running: true, rows: [row] });
  assert.equal(get("migration-heading").textContent, "Migrating drivers");
  assert.equal(get("migration-refresh").hidden, false);
  assert.equal(sent.at(-1).action, "status");
  reply({ ...saved, running: false, rows: [upgraded] });
  assert.equal(get("migration-heading").textContent, "Test the new drivers");
  progress({ ...saved, running: true, rows: [row] });
  assert.equal(get("migration-heading").textContent, "Test the new drivers");
});

test("Continue shows live migration progress before the first reply", () => {
  const { context, get, reply, progress } = fixture();
  const row = { state: "prepared", id: 62, family: "light", name: "Porch", room: "Outside" };
  const saved = { saved: true, token: "scene-move", rows: [row] };
  const summary = get("migration-summary");
  context.SwitchUpgradePage.connect();
  reply({ pending: true });
  reply(saved);
  get("migration-next").onclick();
  assert.match(summary.textContent, /Checking the project/);
  progress({ ...saved, running: true, progress: "Waiting for the new driver to report its state…" });
  assert.match(summary.textContent, /Waiting for the new driver/);
  progress({ ...saved, token: "unrelated", running: true, progress: "Ignore this" });
  assert.match(summary.textContent, /Waiting for the new driver/);
  reply({ ...saved, running: true, progress: "Preparing the new driver…" });
  assert.match(summary.textContent, /Waiting for the new driver/);
  progress({ ...saved, running: true, progress: "Applying driver names…" });
  assert.match(summary.textContent, /Applying driver names/);
  progress({ ...saved, running: false, rows: [{ ...row, state: "upgraded", oldDriver: "Old porch" }] });
  assert.equal(get("migration-heading").textContent, "Test the new drivers");
});

test("Quick Setup shows verified completion when the resume reply is lost", () => {
  const { context, get, sent, reply, progress, advance } = fixture();
  const row = { state: "prepared", id: 62, family: "light", name: "Porch", room: "Outside" };
  const saved = { saved: true, token: "scene-move", rows: [row] };
  const running = { ...saved, running: true };
  const finished = { ...saved, running: false, rows: [{ ...row, state: "upgraded", oldDriver: "Old porch" }] };
  context.SwitchUpgradePage.connect();
  reply({ pending: true });
  reply(saved);
  get("migration-next").onclick();
  const originalRequest = sent.at(-1).request;
  progress(running);
  assert.equal(get("migration-heading").textContent, "Migrating drivers");
  progress({ ...finished, token: "another-batch" });
  assert.equal(get("migration-heading").textContent, "Migrating drivers");
  progress(finished);
  assert.equal(get("migration-heading").textContent, "Test the new drivers");
  assert.equal(advance(60000), false);
  assert.equal(advance(18000), false);
  reply(running, originalRequest);
  progress({ ...saved, token: "another-batch" });
  assert.equal(get("migration-heading").textContent, "Test the new drivers");
  assert.deepEqual(sent.map((message) => message.action), ["availability", "status", "resume"]);
});

test("Quick Setup opening during migration retries a missing status response automatically", () => {
  const { context, get, sent, reply, advance } = fixture();
  const row = { state: "upgraded", id: 62, family: "light", name: "Porch", room: "Outside", oldDriver: "Old porch" };
  const finished = { saved: true, token: "scene-move", running: false, rows: [row] };
  context.SwitchUpgradePage.connect();
  reply({ pending: true });
  assert.equal(advance(18000), true);
  assert.deepEqual(sent.map((message) => message.action), ["availability", "status", "status"]);
  reply(finished);
  assert.equal(get("migration-heading").textContent, "Test the new drivers");
  assert.equal(advance(18000), false);
});

test("Quick Setup retries a lost opening check and displays saved results directly", () => {
  const { context, get, sent, reply, advance } = fixture();
  const row = { state: "upgraded", id: 62, family: "light", name: "Porch", room: "Outside", oldDriver: "Old porch" };
  const status = { saved: true, token: "saved-migration", canReviewRemoval: true, rows: [row] };
  context.SwitchUpgradePage.connect();
  assert.equal(sent.at(-1).includeStatus, true);
  assert.equal(advance(5000), true);
  assert.deepEqual(sent.map((message) => message.action), ["availability", "availability"]);
  assert.equal(sent.at(-1).includeStatus, true);
  reply({ pending: true, status });
  assert.equal(get("migration-heading").textContent, "Test the new drivers");
  assert.equal(get("migration-cleanup").textContent, "Confirm testing");
  assert.equal(advance(18000), false);
});

test("Quick Setup retries a refused opening check once before asking for help", () => {
  const { context, get, sent, reply, advance } = fixture();
  context.SwitchUpgradePage.connect();
  reply({ error: "Project read failed" });
  assert.deepEqual(sent.map((message) => message.action), ["availability", "availability"]);
  assert.equal(advance(18000), true);
  assert.match(get("migration-summary").textContent, /Couldn’t check for older Home Assistant drivers/);
  assert.equal(get("migration-refresh").textContent, "Retry migration check");
  assert.equal(advance(18000), false);
});

test("A later migration completion recovers an opening check that already failed", () => {
  const { context, get, sent, reply, progress, advance } = fixture();
  const row = { state: "upgraded", id: 62, family: "light", name: "Porch", room: "Outside", oldDriver: "Old porch" };
  const status = { saved: true, token: "saved-migration", rows: [row] };
  context.SwitchUpgradePage.connect();
  assert.equal(advance(5000), true);
  assert.equal(advance(18000), true);
  assert.match(get("migration-summary").textContent, /Couldn’t check/);
  progress(status);
  progress(status);
  assert.deepEqual(sent.map((message) => message.action), ["availability", "availability", "availability"]);
  reply({ pending: true, status });
  assert.equal(get("migration-heading").textContent, "Test the new drivers");
  assert.equal(advance(5000), false);
});

test("Completion prompts an immediate status read if Quick Setup reopened without the batch token", () => {
  const { context, get, sent, reply, progress, advance } = fixture();
  const row = { state: "upgraded", id: 62, family: "light", name: "Porch", room: "Outside", oldDriver: "Old porch" };
  const finished = { saved: true, token: "scene-move", running: false, rows: [row] };
  context.SwitchUpgradePage.connect();
  reply({ pending: true });
  progress(finished);
  progress(finished);
  assert.deepEqual(sent.map((message) => message.action), ["availability", "status", "status"]);
  reply(finished);
  assert.equal(get("migration-heading").textContent, "Test the new drivers");
  assert.equal(advance(18000), false);
});

test("Review asks which player a room watches when it has several, and says when there is one", () => {
  const { context, document, get, sent, reply } = fixture();
  const launcher = {
    state: "ready", id: 501, family: "media_player", name: "Den Apple TV", room: "Den",
    roomPlayers: [{ id: 511, name: "Den Player" }, { id: 512, name: "Den Streamer" }],
  };
  const single = {
    state: "ready", id: 502, family: "media_player", name: "Loft Apple TV", room: "Loft",
    roomPlayers: [{ id: 521, name: "Loft Player" }],
  };
  const alone = { state: "ready", id: 503, family: "media_player", name: "Study Apple TV", room: "Study", roomPlayers: [] };
  context.window = { confirm: () => true };
  context.SwitchUpgradePage.connect();
  reply({ count: 3 });
  reply({ rows: [launcher, single, alone] });
  get("migration-next").onclick();
  reply({ token: "players", rows: [launcher, single, alone] });
  assert.match(get("migration-summary").textContent, /Review the drivers below\. Choose each Room Player, save a project backup/);
  const [first, second, third] = get("migration-switches").children;
  const roomPlayerLine = (item) => item.children.find((child) => child.className.includes("upgrade-room-player"));
  const field = roomPlayerLine(first);
  const picker = field.children[0];
  assert.deepEqual(picker.children.map((option) => option.textContent),
    ["Choose the player this room watches", "Den Player", "Den Streamer"]);
  assert.equal(picker.value, "");
  assert.equal(roomPlayerLine(second).textContent, "Room Player on HA Media Apps · Loft Player");
  assert.equal(roomPlayerLine(third).textContent,
    "Room Player on HA Media Apps · none. The apps use the new Media Player because Study has no other player connected to a display.");
  get("migration-backup").checked = true;
  get("migration-backup").onchange();
  assert.equal(get("migration-next").disabled, false, "Start stays available to say what is missing");
  get("migration-next").onclick();
  assert.equal(sent.at(-1).action, "review", "Start without a Room Player sends nothing");
  const note = first.children[first.children.indexOf(field) + 1];
  assert.equal(note.textContent, "Choose the Room Player for Den Apple TV, then choose Start migration.");
  assert.equal(document.activeElement, picker, "the missing picker takes focus");
  picker.value = "512";
  picker.onchange();
  assert.equal(note.textContent, "");
  get("migration-next").onclick();
  assert.equal(sent.at(-1).action, "start");
  assert.deepEqual({ ...sent.at(-1).roomPlayers }, { 501: 512 });
});

test("an unanswered start names the refresh button it shows", () => {
  const { context, get, reply, advance } = fixture();
  const row = { state: "ready", id: 62, family: "light", name: "Porch", room: "Outside" };
  context.window = { confirm: () => true };
  context.SwitchUpgradePage.connect();
  reply({ count: 1 });
  reply({ rows: [row] });
  get("migration-switches").children[0].children[0].children[0].onchange({ target: { checked: true } });
  get("migration-next").onclick();
  reply({ token: "unanswered", rows: [row] });
  get("migration-backup").checked = true;
  get("migration-next").onclick();
  advance(60000);
  advance(18000);
  advance(18000);
  assert.match(get("migration-summary").textContent, /then choose Refresh status\./);
  assert.equal(get("migration-refresh").textContent, "Refresh status");
});

test("A lost start reply recovers with status reads for the requested batch only", () => {
  const { context, get, sent, reply, advance } = fixture();
  const row = { state: "ready", id: 62, family: "light", name: "Porch", room: "Outside" };
  context.window = { confirm: () => true };
  context.SwitchUpgradePage.connect();
  reply({ count: 1 });
  reply({ rows: [row] });
  get("migration-switches").children[0].children[0].children[0].onchange({ target: { checked: true } });
  get("migration-next").onclick();
  reply({ token: "scene-move", rows: [row] });
  get("migration-backup").checked = true;
  get("migration-next").onclick();
  assert.equal(advance(60000), true);
  assert.equal(sent.at(-1).token, "scene-move");
  reply({ saved: true, token: "another-batch", rows: [{ ...row, state: "upgraded" }] });
  assert.equal(advance(18000), true);
  reply({ saved: true, token: "scene-move", rows: [{ ...row, state: "upgraded" }] });
  assert.equal(get("migration-heading").textContent, "Test the new drivers");
  assert.deepEqual(sent.map((message) => message.action), ["availability", "scan", "review", "start", "status", "status"]);
});

test("Quick Setup checks quiet running migrations and keeps manual recovery when status stays unavailable", () => {
  const { context, get, sent, reply, advance, progress } = fixture();
  const row = { state: "prepared", id: 62, family: "light", name: "Porch", room: "Outside" };
  const saved = { saved: true, token: "scene-move", rows: [row] };
  context.SwitchUpgradePage.connect();
  reply({ pending: true });
  reply({ ...saved, running: true });
  assert.equal(get("migration-heading").textContent, "Migrating drivers");
  assert.equal(advance(18000), true);
  assert.equal(sent.at(-1).token, "scene-move");
  assert.equal(advance(18000), true);
  assert.equal(advance(18000), true);
  assert.equal(advance(18000), false);
  assert.match(get("migration-summary").textContent, /Couldn’t confirm migration status/);
  assert.equal(get("migration-refresh").textContent, "Refresh status");
  get("migration-refresh").onclick();
  progress({ ...saved, running: false, rows: [{ ...row, state: "upgraded" }] });
  assert.equal(get("migration-heading").textContent, "Test the new drivers");
  assert.equal(advance(18000), false);
});

test("Quick Setup waits for the return instructions to be accepted", () => {
  const { context, document, sent, get, reply } = fixture();
  const next = get("migration-next");
  const backup = get("migration-backup");
  const dialog = get("migration-start-dialog");
  dialog.showModal = () => { dialog.open = true; };
  const row = {
    state: "ready", id: 62, family: "switch", name: "HA Switch", room: "Room",
    connections: [{ role: "Home Assistant connection", target: "HA Coordinator in Room", transfer: true }],
  };
  context.SwitchUpgradePage.connect();
  reply({ count: 1 });
  assert.equal(sent.at(-1).refresh, false);
  reply({ rows: [row] });
  get("migration-refresh").onclick();
  assert.equal(sent.at(-1).action, "scan");
  assert.equal(sent.at(-1).refresh, true);
  reply({ rows: [row] });
  next.onclick();
  reply({ token: "preview", rows: [row] });
  assert.equal(next.disabled, true);
  backup.checked = true;
  backup.onchange();

  next.onclick();
  assert.equal(dialog.open, true);
  assert.match(get("migration-start-message").textContent, /HA Coordinator in Room.*Quick Setup/);
  assert.equal(sent.at(-1).action, "review");
  dialog.returnValue = "back";
  dialog.close();
  assert.equal(document.activeElement, next);
  assert.equal(backup.checked, true);
  assert.equal(sent.at(-1).action, "review");

  next.onclick();
  assert.equal(dialog.returnValue, "");
  dialog.returnValue = "start";
  dialog.close();
  dialog.close();
  const starts = sent.filter((command) => command.action === "start");
  assert.equal(starts.length, 1);
  assert.equal(starts[0].token, "preview");
  assert.equal(starts[0].backup, true);
  assert.match(get("migration-summary").textContent, /Checking the project/);
  reply({ error: "The saved migration could not be checked." });
  assert.match(get("migration-summary").textContent, /could not be checked/);
  assert.equal(get("migration-refresh").textContent, "Refresh status");
  assert.equal(next.hidden, false);
  assert.equal(backup.checked, true);
});

test("Quick Setup offers a separate action to restore an interrupted migration", () => {
  const { context, document, sent, get, reply } = fixture();
  const next = get("migration-next");
  const heading = get("migration-heading");
  const row = { state: "cutover", id: 62, name: "HA Switch", room: "Hall", replacement: "New switch" };
  context.SwitchUpgradePage.connect();
  reply({ pending: true });
  reply({ saved: true, token: "saved-cutover", interruptedCutover: true, rows: [row] });
  assert.equal(heading.textContent, "Migration was interrupted");
  assert.equal(next.textContent, "Restore original connections");
  assert.equal(next.hidden, false);
  assert.equal(sent.at(-1).action, "status");
  get("migration").contains = (element) => element === next;
  next.focus();
  next.onclick();
  assert.equal(sent.at(-1).action, "resume");
  assert.equal(sent.at(-1).token, "saved-cutover");
  reply({ saved: true, token: "saved-cutover", rows: [{ ...row, state: "prepared" }] });
  assert.equal(next.textContent, "Continue migration");
  assert.equal(document.activeElement, heading);
  assert.equal(sent.filter((command) => command.action === "resume").length, 1);
});

test("a Light migration names both sets of settings before approval", () => {
  const { context, get, reply } = fixture();
  const row = { state: "ready", id: 62, family: "light", name: "Patio Light", room: "Patio" };
  context.SwitchUpgradePage.connect();
  reply({ count: 1 });
  reply({ rows: [row] });
  get("migration-next").onclick();
  const settings = { kind: "Color and white temperature", format: "HS", range: "2700-5500" };
  reply({ token: "preview", rows: [{
    ...row,
    reviewedLoad: { name: "Patio bulb", entity: "light.patio" },
    settings: { original: settings, replacement: settings },
  }] });
  function copy(node) {
    return [node.textContent, ...node.children.flatMap(copy)].filter(Boolean);
  }
  const preview = copy(get("migration-switches")).join("\n");
  assert.match(preview, /Original settings · Color and white temperature, HS color, 2700–5500 K/);
  assert.match(preview, /Settings on the new driver · Color and white temperature, HS color, 2700–5500 K/);
  assert.equal(get("migration-next").disabled, true);
});

test("review shows another family's settings by name", () => {
  const { context, get, reply } = fixture();
  const row = { state: "ready", id: 63, family: "blinds", name: "Study Blind", room: "Study" };
  context.SwitchUpgradePage.connect();
  reply({ count: 1 });
  reply({ rows: [row] });
  get("migration-next").onclick();
  reply({ token: "preview", rows: [{
    ...row,
    reviewedLoad: { name: "Study blind", entity: "cover.study" },
    settings: {
      original: { "Blind Type": "Non-Positional", "Control Method": "Tilt" },
      replacement: { "Control method": "Tilt", "Position control": "Open and close only" },
    },
  }] });
  function copy(node) {
    return [node.textContent, ...node.children.flatMap(copy)].filter(Boolean);
  }
  const preview = copy(get("migration-switches")).join("\n");
  assert.match(preview, /Original settings · Blind Type: Non-Positional, Control Method: Tilt/);
  assert.match(preview, /Settings on the new driver · Control method: Tilt, Position control: Open and close only/);
});

test("Quick Setup shows the exact connection to check without unrelated programming steps", () => {
  const { context, document, sent, get, reply } = fixture();
  const heading = get("migration-heading");
  const next = get("migration-next");
  const row = {
    state: "review", id: 62, name: "Fireplace", room: "Patio", noun: "blind", verb: "controls",
    oldDriver: "Fireplace (old driver 62)", replacement: "Fireplace",
    unresolvedConnections: true, programming: "none", details: [],
    connections: [{ role: "Relay", target: "Fireplace timer in Patio", transfer: false }],
    message: "Check the unresolved connections in Composer. The original driver stays connected.",
  };
  context.SwitchUpgradePage.connect();
  reply({ pending: true });
  const sensor = {
    ...row, id: 63, name: "Gate", noun: "sensor", verb: "reports",
    oldDriver: "Gate (old driver 63)", replacement: "Gate", connections: [],
  };
  reply({ saved: true, token: "saved-review", rows: [row, sensor] });
  assert.equal(heading.textContent, "Fix the marked connections");
  function displayed(node) {
    return [node.textContent, ...node.children.flatMap(displayed)].filter(Boolean);
  }
  const copy = displayed(get("migration-switches")).join("\n");
  assert.match(copy, /check the marked links for Fireplace in Patio/);
  assert.match(copy, /Fireplace \(old driver 62\) in Patio still controls the blind\./);
  assert.match(copy, /Gate \(old driver 63\) in Patio still reports the sensor\./);
  assert.match(copy, /Relay → Fireplace timer in Patio · Check in Composer/);
  assert.doesNotMatch(copy, /Move the listed programming|Device Actions/);
  assert.doesNotMatch(copy, /Check the unresolved connections/);
  assert.equal(next.textContent, "Check connections");
  get("migration").contains = (element) => element === next;
  next.focus();
  next.onclick();
  assert.equal(sent.at(-1).action, "resume");
  assert.equal(sent.at(-1).token, "saved-review");
  assert.equal(sent.at(-1).reviewed, undefined);
  reply({ saved: true, token: "saved-review", rows: [{ ...row, state: "upgraded", unresolvedConnections: false }] });
  assert.equal(heading.textContent, "Test the new drivers");
  assert.equal(document.activeElement, heading);
});

test("completed migration explains the exact checks before offering removal", () => {
  const { context, document, sent, get, reply } = fixture();
  const cleanup = get("migration-cleanup");
  const next = get("migration-next");
  const backup = get("migration-backup");
  const panel = get("migration");
  const heading = get("migration-heading");
  const state = { saved: true, canReviewRemoval: true, removalScope: "batch|73:203|75:205", rows: [
    { id: 73, state: "upgraded", family: "light", name: "Scene Light", oldDriver: "Scene Light (old driver)",
      room: "Room", lighting: [{ kind: "scenes", name: "Migration Scene" }] },
    { id: 75, state: "upgraded", family: "switch", name: "Program Switch", oldDriver: "Program Switch (old driver)",
      room: "Room", hadProgramming: true, testEvents: [{ location: "HA Light in Room", event: "Turned On" }] },
  ] };
  function copy(node) {
    return [node.textContent, ...node.children.flatMap(copy)].filter(Boolean);
  }
  context.SwitchUpgradePage.connect();
  reply({ pending: true });
  reply(state);
  assert.equal(cleanup.textContent, "Confirm testing");
  assert.match(get("migration-summary").textContent, /System Design.*Confirm testing/);
  const rows = copy(get("migration-switches")).join("\n");
  assert.match(rows, /Migration Scene.*Activate Scene/);
  assert.match(rows, /Device Events.*Execute/);
  assert.match(rows, /HA Light in Room · Turned On/);
  panel.contains = (element) => element === cleanup || element === get("migration-back");
  cleanup.focus();
  cleanup.onclick();
  assert.equal(document.activeElement, heading);
  assert.equal(heading.textContent, "Confirm testing before removal");
  assert.match(get("migration-confirmation").textContent, /lighting scenes and load groups/);
  assert.equal(next.textContent, "Show old drivers to remove");
  assert.equal(next.disabled, true);
  assert.equal(sent.at(-1).action, "status");
  backup.checked = true;
  backup.onchange();
  assert.equal(next.disabled, false);
  next.onclick();
  assert.equal(sent.at(-1).action, "review_removal");
  assert.equal(sent.at(-1).referencesReviewed, true);
  assert.equal(sent.at(-1).scope, state.removalScope);
  reply({ error: "Choose Refresh status, then continue." });
  assert.equal(get("migration-refresh").textContent, "Refresh status");
  assert.equal(backup.checked, false);
  get("migration-refresh").onclick();
  assert.equal(sent.at(-1).action, "availability");
  reply({ pending: true, status: { ...state, removalScope: "latest|73:203|75:205" } });
  cleanup.onclick();
  assert.equal(next.disabled, true);
  backup.checked = true;
  backup.onchange();
  next.onclick();
  assert.equal(sent.at(-1).scope, "latest|73:203|75:205");
});

test("a mixed result names the same next step in its heading, summary and button", () => {
  const { context, get, reply } = fixture();
  context.SwitchUpgradePage.connect();
  reply({ pending: true });
  const porch = { id: 80, state: "upgraded", family: "switch", name: "Porch", room: "Room",
    oldDriver: "Porch (old driver 80)" };
  reply({ saved: true, token: "mixed", rows: [
    porch,
    { id: 81, state: "review", family: "switch", name: "Gate", room: "Room", unresolvedConnections: true },
  ] });
  assert.equal(get("migration-heading").textContent, "Fix the marked connections");
  assert.match(get("migration-summary").textContent, /choose Check connections/);
  assert.equal(get("migration-next").textContent, "Check connections");
  context.SwitchUpgradePage.connect();
  reply({ pending: true });
  reply({ saved: true, token: "mixed", canReviewRemoval: true, rows: [porch] });
  assert.equal(get("migration-heading").textContent, "Test the new drivers");
  assert.match(get("migration-summary").textContent, /choose Confirm testing to record your checks/);
  assert.equal(get("migration-cleanup").textContent, "Confirm testing");
});

test("the final result says the old drivers are ready to remove", () => {
  const { context, get, reply } = fixture();
  context.SwitchUpgradePage.connect();
  reply({ pending: true });
  reply({ saved: true, canReviewRemoval: true, rows: [
    { id: 83, state: "upgraded", name: "Porch", room: "Room", oldDriver: "Porch (old driver 83)",
      tested: true, referencesReviewed: true },
  ] });
  assert.equal(get("migration-heading").textContent, "Ready to remove the old drivers");
  assert.match(get("migration-summary").textContent, /Choose Show old drivers to remove/);
  assert.equal(get("migration-cleanup").textContent, "Show old drivers to remove");
  assert.equal(get("migration-cleanup").className, "btn-primary");
});

test("mixed migration shows a completed Light's tests when confirmation is available", () => {
  const { context, get, reply } = fixture();
  context.SwitchUpgradePage.connect();
  reply({ pending: true });
  reply({ saved: true, canReviewRemoval: true, rows: [
    { id: 73, state: "upgraded", family: "light", name: "Scene Light", oldDriver: "Old Scene Light",
      room: "Room", lighting: [{ kind: "scenes", name: "Migration Scene" }] },
    { id: 75, state: "review", name: "Switch", room: "Room", unresolvedConnections: true },
  ] });
  function copy(node) {
    return [node.textContent, ...node.children.flatMap(copy)].filter(Boolean);
  }
  assert.equal(get("migration-heading").textContent, "Fix the marked connections");
  assert.match(get("migration-summary").textContent, /Follow the tests below/);
  assert.equal(get("migration-cleanup").hidden, false);
  assert.match(copy(get("migration-switches")).join("\n"), /Migration Scene.*Activate Scene/);
  context.SwitchUpgradePage.connect();
  reply({ pending: true });
  reply({ saved: true, canReviewRemoval: true, rows: [
    { id: 73, state: "upgraded", family: "light", name: "Scene Light", oldDriver: "Old Scene Light",
      room: "Room", tested: true, referencesReviewed: true },
    { id: 75, state: "review", name: "Switch", room: "Room", unresolvedConnections: true },
  ] });
  assert.match(copy(get("migration-switches")).join("\n"), /Testing confirmed/);
});

test("reopening a mixed result shows a specific retry without starting it", () => {
  const { context, document, sent, get, reply } = fixture();
  const heading = get("migration-heading");
  const next = get("migration-next");
  const ready = { id: 73, state: "upgraded", name: "Test Light", oldDriver: "Old Test Light" };
  const blocked = { id: 75, state: "attention", name: "Test Switch" };
  context.SwitchUpgradePage.connect();
  reply({ pending: true });
  reply({ saved: true, token: "mixed", canReviewRemoval: true, rows: [ready, blocked] });
  assert.equal(heading.textContent, "Driver setup needs attention");
  assert.equal(next.textContent, "Retry driver setup");
  assert.match(get("migration-summary").textContent, /Retry driver setup.*test the drivers that are ready/);
  assert.equal(get("migration-cleanup").textContent, "Confirm tests for ready drivers");
  assert.deepEqual(sent.map(({action}) => action), ["availability", "status"]);
  get("migration").contains = (element) => element === next;
  next.focus();
  next.onclick();
  assert.equal(sent.at(-1).action, "resume");
  assert.equal(sent.at(-1).token, "mixed");
  reply({ saved: true, token: "mixed", canReviewRemoval: true, rows: [ready, { ...blocked, state: "upgraded" }] });
  assert.equal(heading.textContent, "Test the new drivers");
  assert.equal(document.activeElement, heading);
  assert.match(get("migration-summary").textContent, /To see other drivers you can migrate, choose Review more drivers/);
  assert.equal(next.textContent, "Review more drivers");
  next.onclick();
  assert.equal(sent.at(-1).action, "scan");
});

test("the result shows each programming step as Lua words it", () => {
  const { context, get, reply } = fixture();
  context.SwitchUpgradePage.connect();
  reply({ pending: true });
  reply({ saved: true, token: "steps", rows: [{
    state: "review", id: 70, family: "light", name: "Den Light", room: "Den", replacement: "Den Light",
    programming: "found", connections: [],
    details: [{ location: "Den Keypad", event: "Pressed", action: "TurnOn", count: 1, instruction: "Step from Lua." }],
  }] });
  function copy(node) {
    return [node.textContent, ...node.children.flatMap(copy)].filter(Boolean);
  }
  const rows = copy(get("migration-switches"));
  assert.ok(rows.includes("Den Keypad · Pressed"));
  assert.ok(rows.includes("Step from Lua."));
});

test("a launcher waiting for apps lists only the Universal Minidrivers still to add", () => {
  const { context, sent, get, reply } = fixture();
  context.SwitchUpgradePage.connect();
  reply({ pending: true });
  const miniApps = [
    { input: 3201, name: "Netflix", app: "Netflix", replacement: "Control4's Netflix Universal Minidriver" },
    { input: 3203, name: "Stremio", app: "Stremio", missing: true,
      replacement: "Control4's Stremio Universal Minidriver" },
  ];
  const waiting = { saved: true, token: "apps", rows: [{
    id: 51, state: "review", family: "media_player", name: "Den Apple TV", room: "Den", replacement: "Den Apple TV",
    miniApps,
  }] };
  reply(waiting);
  function nodes(node) {
    return [node, ...node.children.flatMap(nodes)];
  }
  const all = nodes(get("migration-switches"));
  const text = all.map((node) => node.textContent).filter(Boolean);
  assert.ok(text.includes("Add in Composer, in any room"));
  assert.ok(text.includes("Control4's Stremio Universal Minidriver"));
  assert.ok(!text.some((line) => line.includes("Netflix")), "an app the project already has is not listed");
  assert.ok(!text.some((line) => line.includes("→")), "no old-to-new mapping");
  assert.ok(!text.some((line) => line.includes("Custom App")), "the suite offers no app driver of its own");
  assert.equal(get("migration-heading").textContent, "Add the missing apps");
  assert.equal(get("migration-summary").textContent,
    "Add each Universal Minidriver listed below in Composer, then choose Check Composer changes.");
  assert.equal(all.filter((node) => node.type === "checkbox").length, 0, "there is nothing to choose instead");
  assert.equal(get("migration-next").textContent, "Check Composer changes");
  get("migration-next").onclick();
  assert.equal(sent.at(-1).action, "resume");
  assert.equal(sent.at(-1).customApps, undefined, "Check Composer changes sends no app choice");

  miniApps[1] = { input: 3203, name: "Stremio", app: "Stremio", replacement: "Control4's Stremio Universal Minidriver" };
  reply(waiting);
  const ready = nodes(get("migration-switches")).map((node) => node.textContent).filter(Boolean);
  assert.ok(ready.includes(
    "All 2 of its apps have a Control4 Universal Minidriver, which Quick Setup connects to HA Media Apps in Den."));
  assert.ok(!ready.includes("Add in Composer, in any room"));
  assert.equal(get("migration-next").textContent, "Continue migration");
});

test("an app missing for two players, or on two inputs, is asked for once", () => {
  const { context, get, reply } = fixture();
  context.SwitchUpgradePage.connect();
  reply({ pending: true });
  const stremio = (input, name) => ({ input, name, app: "Stremio", missing: true,
    replacement: "Control4's Stremio Universal Minidriver" });
  reply({ saved: true, token: "apps", rows: [
    { id: 51, state: "review", family: "media_player", name: "Den Apple TV", room: "Den", replacement: "Den Apple TV",
      miniApps: [stremio(3201, "Stremio")] },
    { id: 52, state: "review", family: "media_player", name: "Bar Apple TV", room: "Bar", replacement: "Bar Apple TV",
      miniApps: [stremio(3201, "Stremio"), stremio(3202, "Stremio Kids")] },
  ] });
  function nodes(node) {
    return [node, ...node.children.flatMap(nodes)];
  }
  const text = nodes(get("migration-switches")).map((node) => node.textContent).filter(Boolean);
  assert.equal(text.filter((line) => line === "Control4's Stremio Universal Minidriver").length, 1);
  assert.ok(text.includes("Waiting for the Universal Minidrivers listed above."));
});

test("the result lists the apps to test, by the names rooms show", () => {
  const { context, get, reply, progress } = fixture();
  context.SwitchUpgradePage.connect();
  reply({ pending: true });
  const result = { saved: true, token: "apps", rows: [{
    id: 51, state: "upgraded", family: "media_player", name: "Den Apple TV", room: "Den",
    oldDriver: "Den Apple TV (old driver 51)",
    miniApps: [
      { input: 3201, name: "Netflix (old driver 71)", app: "Netflix", test: "Netflix",
        replacement: "Netflix, connected to App 1 on Den Apps" },
      { input: 3203, name: "Stremio (old driver 73)", app: "Stremio", test: "Stremio",
        replacement: "Stremio, connected to App 3 on Den Apps" },
    ],
  }] };
  reply(result);
  function nodes(node) {
    return [node, ...node.children.flatMap(nodes)];
  }
  const all = nodes(get("migration-switches"));
  const text = all.map((node) => node.textContent).filter(Boolean);
  assert.ok(text.includes("Apps to test"));
  assert.ok(text.includes("Netflix"));
  assert.ok(text.includes("Stremio"));
  assert.ok(!text.some((line) => line.includes("old driver") && line !== "Den Apple TV (old driver 51)"),
    "old mini-app names are left to the removal list");
  assert.equal(all.filter((node) => node.type === "checkbox").length, 0, "nothing to choose once it is set");

  result.rows[0].miniApps[1] = { input: 3203, name: "Stremio (old driver 73)", app: "Stremio", unconnected: true,
    replacement: "Not connected to App 3 on Den Apps" };
  progress(result);
  const problem = nodes(get("migration-switches")).map((node) => node.textContent).filter(Boolean);
  assert.ok(problem.includes("Apps"));
  assert.ok(problem.includes("Stremio: Not connected to App 3 on Den Apps"));
});

test("Check removal lists a mini-app left after its player is deleted, with its own state", () => {
  const { context, sent, get, reply } = fixture();
  context.SwitchUpgradePage.connect();
  reply({ pending: true });
  reply({ saved: true, canReviewRemoval: true, removalScope: "batch|51:61", rows: [
    { id: 51, state: "upgraded", name: "Den Apple TV", room: "Den", oldDriver: "Den Apple TV (old driver 51)",
      tested: true, referencesReviewed: true },
  ] });
  get("migration-cleanup").onclick();
  assert.equal(sent.at(-1).action, "review_removal");
  reply({ rows: [
    { id: 51, name: "Den Apple TV (old driver 51)", room: "Den", state: "removed", message: "Removed from Control4." },
    { id: 3601, name: "Netflix", room: "Den", state: "ready", message: "Ready to remove." },
  ] });
  assert.equal(get("migration-heading").textContent, "Remove old Control4 drivers");
  assert.equal(get("migration-next").textContent, "Check removal");
  function copy(node) {
    return [node.textContent, ...node.children.flatMap(copy)].filter(Boolean);
  }
  const shown = copy(get("migration-switches")).join("\n");
  assert.match(shown, /Netflix[\s\S]*Ready to remove\./);
  assert.match(shown, /Den Apple TV \(old driver 51\)[\s\S]*Removed from Control4\./);
});

test("once every old driver is removed, Done leaves the migration and nothing leads back to it", () => {
  const { context, sent, get, reply } = fixture();
  const back = get("migration-back"), next = get("migration-next");
  context.SwitchUpgradePage.connect();
  reply({ pending: true });
  reply({ saved: true, canReviewRemoval: true, removalScope: "batch|51:61", rows: [
    { id: 51, state: "upgraded", name: "Den Apple TV", room: "Den", oldDriver: "Den Apple TV (old driver 51)",
      tested: true, referencesReviewed: true },
  ] });
  get("migration-cleanup").onclick();
  reply({ done: true, rows: [
    { id: 51, name: "Den Apple TV (old driver 51)", room: "Den", state: "removed", message: "Removed from Control4." },
  ] });
  assert.equal(get("migration-heading").textContent, "Old drivers removed");
  assert.equal(back.hidden, true);
  assert.equal(next.textContent, "Done");
  next.onclick();
  assert.equal(sent.at(-1).action, "availability");
  reply({ count: 1, pending: false });
  assert.equal(sent.at(-1).action, "scan");
  reply({ rows: [{ id: 90, name: "Porch", room: "Porch", state: "blocked", message: "Home Assistant does not offer it." }] });
  assert.equal(get("migration-heading").textContent, "Migrate older drivers");
  assert.equal(back.hidden, true, "the finished migration's results are gone");
});

// A removal review reached through Show old drivers to remove, with the
// controller session Composer opens the page with unless `session` is false.
function removalReview(rows, { session = true, fetch } = {}) {
  const calls = [];
  const fx = fixture(session ? {
    search: "?apihost=controller.test&driverid=820&apitoken=page-session",
    apiHost: "controller.test",
    fetch: (url, init) => {
      calls.push({ url, method: init.method, auth: init.headers.Authorization, redirect: init.redirect });
      return fetch ? fetch(url, init) : Promise.resolve(answer(200, { status: "Deleted" }));
    },
  } : {});
  // The page's close listener is the stub element's `close`, so dialog.close() closes it.
  const dialog = fx.get("migration-remove-dialog");
  dialog.showModal = () => { dialog.open = true; };
  fx.context.SwitchUpgradePage.connect();
  fx.reply({ pending: true });
  fx.reply({ saved: true, canReviewRemoval: true, removalScope: "batch|51:61", rows: [
    { id: 51, state: "upgraded", name: "Den Apple TV", room: "Den", oldDriver: "Den Apple TV (old driver 51)",
      tested: true, referencesReviewed: true },
  ] });
  fx.get("migration-cleanup").onclick();
  fx.reply({ rows });
  return { ...fx, calls, dialog };
}
function answer(status, body) {
  return { ok: status >= 200 && status < 300, status, json: () => body === undefined ? Promise.reject(new Error("not JSON")) : Promise.resolve(body) };
}
const settle = () => new Promise((resolve) => setImmediate(resolve));
// Objects made inside the page's sandbox, as plain test values.
const plain = (value) => JSON.parse(JSON.stringify(value));
const readyRows = () => [
  { id: 51, name: "Den Apple TV (old driver 51)", room: "Den", state: "ready", message: "Ready to remove." },
  { id: 3601, name: "Netflix", room: "Den", state: "ready", message: "Ready to remove." },
  { id: 71, name: "Porch (old driver 71)", room: "Porch", state: "blocked", message: "Move the programming first." },
];

test("Remove old drivers is offered only with a controller session and a driver ready to remove", () => {
  const offered = removalReview(readyRows());
  assert.equal(offered.get("migration-remove").hidden, false);
  assert.match(offered.get("migration-summary").textContent, /Choose Remove old drivers/);
  const noSession = removalReview(readyRows(), { session: false });
  assert.equal(noSession.get("migration-remove").hidden, true);
  assert.match(noSession.get("migration-summary").textContent, /In the Composer project tree/);
  const noneReady = removalReview([readyRows()[2]]);
  assert.equal(noneReady.get("migration-remove").hidden, true);
});

test("the confirmation lists the drivers to remove, and Cancel removes nothing", () => {
  const { get, sent, dialog, calls, document } = removalReview(readyRows());
  const remove = get("migration-remove");
  remove.onclick();
  assert.equal(dialog.open, true);
  assert.deepEqual(plain(get("migration-remove-list").children.map((item) => item.textContent)),
    ["Den Apple TV (old driver 51) in Den", "Netflix in Den"]);
  const html = fs.readFileSync(path.join(import.meta.dirname, "../src/ha/switch-upgrade.html"), "utf8");
  assert.match(html, /id="migration-remove-message">[^<]*only a project backup brings these drivers back/);
  const before = sent.length;
  dialog.returnValue = "cancel";
  dialog.close();
  assert.equal(sent.length, before, "nothing is asked of the Coordinator");
  assert.equal(calls.length, 0, "nothing is removed");
  assert.equal(document.activeElement, remove, "focus returns to the button");
});

test("each driver is checked just before its removal, and Check removal confirms the result", async () => {
  const { get, sent, reply, dialog, calls } = removalReview(readyRows());
  get("migration-remove").onclick();
  dialog.returnValue = "remove";
  dialog.close();
  assert.deepEqual({ action: sent.at(-1).action, id: sent.at(-1).id, scope: sent.at(-1).scope },
    { action: "prepare_removal", id: 51, scope: "batch|51:61" });
  assert.equal(get("migration-heading").textContent, "Removing old drivers");
  assert.equal(get("migration-next").hidden, true, "nothing else can run meanwhile");
  assert.equal(calls.length, 0, "nothing is removed before the check answers");
  reply({ id: 51, ready: true, state: "ready" });
  await settle();
  assert.deepEqual(calls, [{ url: "https://controller.test/api/v1/items/51", method: "DELETE",
    auth: "Bearer page-session", redirect: "error" }]);
  assert.equal(sent.at(-1).action, "prepare_removal");
  assert.equal(sent.at(-1).id, 3601);
  reply({ id: 3601, state: "blocked", message: "Move the programming that uses this driver to Netflix, then choose Check removal." });
  await settle();
  assert.equal(calls.length, 1, "a driver whose check fails is kept");
  assert.equal(sent.at(-1).action, "review_removal");
  assert.deepEqual(plain(sent.at(-1).removalResults), [{ id: 51, outcome: "Deleted" }]);
  assert.equal(sent.at(-1).removalResults.some((entry) => JSON.stringify(entry).includes("page-session")), false);
  reply({ rows: [
    { id: 51, name: "Den Apple TV (old driver 51)", room: "Den", state: "removed", message: "Removed from Control4." },
    { id: 3601, name: "Netflix", room: "Den", state: "blocked", message: "Move the programming that uses this driver to Netflix, then choose Check removal." },
  ] });
  assert.equal(get("migration-heading").textContent, "Remove old Control4 drivers");
  assert.equal(get("migration-next").textContent, "Check removal");
  assert.equal(get("migration-remove").hidden, true);
});

test("when every old driver is removed, the migration finishes with Done", async () => {
  const { get, sent, reply, dialog } = removalReview(readyRows().slice(0, 1));
  get("migration-remove").onclick();
  dialog.returnValue = "remove";
  dialog.close();
  reply({ id: 51, ready: true, state: "ready" });
  await settle();
  assert.equal(sent.at(-1).action, "review_removal");
  reply({ done: true, rows: [
    { id: 51, name: "Den Apple TV (old driver 51)", room: "Den", state: "removed", message: "Removed from Control4." },
  ] });
  assert.equal(get("migration-heading").textContent, "Old drivers removed");
  assert.equal(get("migration-next").textContent, "Done");
});

test("a check that answers for another driver removes nothing", async () => {
  const { get, sent, reply, dialog, calls } = removalReview(readyRows().slice(0, 1));
  get("migration-remove").onclick();
  dialog.returnValue = "remove";
  dialog.close();
  reply({ id: 52, ready: true, state: "ready" });
  await settle();
  assert.equal(calls.length, 0);
  assert.equal(sent.at(-1).action, "review_removal");
});

test("a removal Control4 refuses keeps the driver and says to delete it in Composer", async () => {
  const outcomes = { 51: answer(500, { error: "busy" }), 3601: answer(200) };
  const { get, sent, reply, dialog } = removalReview(readyRows(), {
    fetch: (url) => Promise.resolve(outcomes[url.split("/").at(-1)]),
  });
  get("migration-remove").onclick();
  dialog.returnValue = "remove";
  dialog.close();
  reply({ id: 51, ready: true, state: "ready" });
  await settle();
  assert.equal(sent.at(-1).id, 3601, "the run goes on after a refusal");
  reply({ id: 3601, ready: true, state: "ready" });
  await settle();
  assert.deepEqual(plain(sent.at(-1).removalResults), [{ id: 51, outcome: "HTTP 500" }, { id: 3601, outcome: "HTTP 200" }]);
  reply({ rows: readyRows().slice(0, 2) });
  const shown = get("migration-switches").children.map(function copy(node) {
    return [node.textContent, ...node.children.flatMap(copy)].filter(Boolean).join("\n");
  }).join("\n");
  assert.match(shown, /Quick Setup couldn’t remove this driver\. Delete it in Composer, then choose Check removal\./);
  assert.equal(get("migration-remove").hidden, false, "choosing it again rechecks and retries");
});

test("a session that may not remove devices stops the run and leaves the Composer steps", async () => {
  const { get, sent, reply, dialog, calls } = removalReview(readyRows(), {
    fetch: () => Promise.resolve(answer(403, { error: "forbidden" })),
  });
  get("migration-remove").onclick();
  dialog.returnValue = "remove";
  dialog.close();
  reply({ id: 51, ready: true, state: "ready" });
  await settle();
  assert.equal(calls.length, 1);
  assert.equal(sent.at(-1).action, "review_removal", "no other driver is tried");
  assert.deepEqual(plain(sent.at(-1).removalResults), [{ id: 51, outcome: "HTTP 403" }]);
  reply({ rows: readyRows() });
  assert.equal(get("migration-remove").hidden, true);
  assert.match(get("migration-summary").textContent, /In the Composer project tree/);
});

test("a removal that doesn't answer in 15 seconds is reported as a timeout", async () => {
  const fx = removalReview(readyRows().slice(0, 1), {
    fetch: (_, init) => new Promise((_resolve, reject) => {
      init.signal.addEventListener("abort", () => reject(new Error("aborted")));
    }),
  });
  fx.get("migration-remove").onclick();
  fx.dialog.returnValue = "remove";
  fx.dialog.close();
  fx.reply({ id: 51, ready: true, state: "ready" });
  await settle();
  assert.equal(fx.advance(15000), true);
  await settle();
  assert.deepEqual(plain(fx.sent.at(-1).removalResults), [{ id: 51, outcome: "timeout" }]);
});

test("an id that is not a device id is never sent to the controller", async () => {
  const rows = [{ id: "51; 52", name: "Odd", room: "Den", state: "ready", message: "Ready to remove." }];
  const { get, sent, reply, dialog, calls } = removalReview(rows);
  get("migration-remove").onclick();
  dialog.returnValue = "remove";
  dialog.close();
  reply({ id: "51; 52", ready: true, state: "ready" });
  await settle();
  assert.equal(calls.length, 0);
  assert.deepEqual(plain(sent.at(-1).removalResults), [{ id: "51; 52", outcome: "not sent" }]);
});
