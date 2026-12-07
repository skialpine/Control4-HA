const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");
const elementLookup = require("./html-fixture");

// A Light's Device Setup state as the driver sends it: test/test_ha_device_setup.lua
// fails when the driver's message no longer matches this file.
const driverState = JSON.parse(fs.readFileSync(path.join(__dirname, "fixtures/setup-state-indicator.json"), "utf8"));

function setupPage() {
  const sent = [];
  let nextPage;
  const document = {
    getElementById: elementLookup(() => ({
        dataset: {},
        parentElement: { hidden: false },
        contains() { return false; },
        querySelector() { return null; },
        events: {},
        addEventListener(name, fn) { this.events[name] = fn; },
        getBoundingClientRect() { return { bottom: 0 }; },
        setAttribute() {},
        scrollIntoView() {},
        querySelectorAll() { return []; },
        focus() { document.activeElement = this; },
    }), "src/ha/setup.html", "src/ha/migration.html"),
  };
  let options;
  vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../src/ha/setup.js"), "utf8"), {
    document,
    window: { innerHeight: 768, addEventListener() {} },
    clearTimeout(timer) { if (nextPage === timer) nextPage = undefined; },
    setTimeout(fn, delay) { if (delay === 0) nextPage = fn; return fn; },
    Kit: {
      esc(value) { return value; },
      initPropertiesCard() {},
      connectDriver(config) { options = config; },
      sendCommand(command, params) { sent.push({ command, params }); },
    },
  });
  // The driver's state with its one indicator's settings replaced by `indicator`.
  function push(indicator, state = {}) {
    const { indicators: [row], ...sent } = driverState;
    options.handlers.HA_SETUP_STATE({
      ...sent,
      indicators: [{ id: row.id, label: row.label, ...indicator }],
      ...state,
    });
  }
  return { document, push, rows: document.getElementById("indicator-rows"),
    handler(name, data) { options.handlers[name](data); }, sent,
    connect() { options.onConnect(); },
    advancePage() { const fn = nextPage; nextPage = undefined; fn(); } };

}

test("the driver's indicator state shows its colors, brightness steps and behaviors", () => {
  const { document, handler, rows } = setupPage();
  handler("HA_SETUP_STATE", driverState);
  assert.equal(document.getElementById("indicators").hidden, false);
  assert.match(rows.innerHTML, /data-id="top"><strong>Top indicator</);
  assert.match(rows.innerHTML, /value="FF0000">Red<\/option><option value="00FF00">Green/);
  assert.match(rows.innerHTML, /value="25" selected>25%<\/option><option value="75">75%/);
  assert.doesNotMatch(rows.innerHTML, /<button[^>]+>Apply/);
  assert.match(rows.innerHTML, /value="always_on">Always on<\/option><option value="always_off" selected>Always off/);
  assert.match(rows.innerHTML, /value="follow_bound">Follow the linked light/);
});

test("one linked indicator shows hardware behavior or active linked tracking in the same selector", () => {
  const { document, push, rows } = setupPage();
  const indicator = { behaviors: ["always_on", "always_off"], behavior: "always_off" };
  const state = { indicator_policy: "single" };
  push(indicator, state);
  assert.match(rows.innerHTML, /value="always_off" selected>Always off/);
  assert.match(rows.innerHTML, /value="follow_bound">Follow the linked light/);
  assert.equal(document.getElementById("indicator-settings").hidden, true);
  assert.equal(document.getElementById("indicator-source").hidden, true);

  push(indicator, { ...state, indicator_following: true });
  assert.match(rows.innerHTML, /value="follow_bound" selected>Follow the linked light/);
  assert.match(rows.innerHTML, /value="use_device_setting">Keep current LED setting/);
  assert.equal(document.getElementById("indicator-source").hidden, false);
});

test("a discrete brightness refresh moves focus from the removed Apply button to its replacement", () => {
  const { document, push, rows } = setupPage();
  const channel = { brightness_supported: true, brightness: 50 };
  push(channel);
  assert.match(rows.innerHTML, /<button[^>]+>Apply/);

  const item = { dataset: { id: driverState.indicators[0].id } };
  const apply = { type: "submit", closest() { return oldForm; } };
  const oldForm = {
    dataset: { field: "brightness" },
    elements: { value: { value: "50", defaultValue: "50" } },
    closest() { return item; },
  };
  const select = { focus() { document.activeElement = this; } };
  const replacement = {
    dataset: oldForm.dataset,
    elements: { value: select },
    closest() { return item; },
    querySelector() { return null; },
  };
  document.activeElement = apply;
  rows.contains = (element) => element === apply;
  rows.querySelectorAll = () => [replacement];
  push({ ...channel, levels: [25, 50, 100] });
  assert.match(rows.innerHTML, /value="50" selected>50%/);
  assert.doesNotMatch(rows.innerHTML, /<button[^>]+>Apply/);
  assert.equal(document.activeElement, select);
});

const digest = "a".repeat(64);
const choice = { id: "light.hall", name: "Hall lamp", entity_ids: ["light.old_hall"] };

test("reopen verifies then searches and selects an unchanged list without a page", () => {
  const page = setupPage();
  const el = page.document.getElementById;
  page.push({}, { can_browse: true });
  el("browse").events.click();
  const first = page.sent.at(-1);
  page.handler("HA_SETUP_PAGE", { request: first.params.request, cursor: 1, total: 2, next_cursor: 2,
    revision: digest, view: digest, choices: [choice], helper: true });
  page.advancePage();
  const continuation = page.sent.at(-1).params;
  assert.equal(continuation.cursor, 2);
  page.handler("HA_SETUP_PAGE", { request: continuation.request, cursor: 2, total: 2,
    revision: digest, choices: [{ id: "light.kitchen", name: "Kitchen lamp" }], helper: true });
  el("close-picker").events.click();
  el("browse").events.click();
  const second = page.sent.at(-1);
  assert.equal(second.params.known_view, digest);
  assert.doesNotMatch(el("choice-rows").innerHTML, /Hall lamp/);
  page.handler("HA_SETUP_PAGE", { request: first.params.request, unchanged: true,
    revision: digest, view: digest, total: 2, helper: true });
  assert.doesNotMatch(el("choice-rows").innerHTML, /Hall lamp/);
  page.handler("HA_SETUP_PAGE", { request: second.params.request, unchanged: true,
    revision: digest, view: digest, total: 2, helper: true });
  assert.equal(page.sent.at(-1), second);
  assert.match(el("choice-rows").innerHTML, /Kitchen lamp/);
  el("search").value = "light.old_hall";
  el("search").events.input();
  assert.match(el("choice-rows").innerHTML, /Hall lamp/);
  el("choice-rows").events.change({ target: { name: "device", value: choice.id } });
  el("apply").events.click();
  assert.equal(page.sent.at(-1).command, "HA_SETUP_CHOOSE");
  assert.equal(page.sent.at(-1).params.revision, digest);
});

test("a names override applied on a later page prevents reuse", () => {
  const page = setupPage();
  const el = page.document.getElementById;
  page.push({}, { can_browse: true });
  el("browse").events.click();
  page.handler("HA_SETUP_PAGE", { request: page.sent.at(-1).params.request, cursor: 1, total: 2,
    next_cursor: 2, revision: digest, view: digest, choices: [choice] });
  page.advancePage();
  page.handler("HA_SETUP_PAGE", { request: page.sent.at(-1).params.request, cursor: 2, total: 2,
    revision: digest, choices: [{ id: "light.kitchen", name: "Custom name" }], reuse_blocked: true });
  el("close-picker").events.click();
  el("browse").events.click();
  assert.equal(page.sent.at(-1).params.known_view, undefined);
});

test("incomplete, changed and rejected deliveries do not reuse obsolete choices", () => {
  const page = setupPage();
  const el = page.document.getElementById;
  const open = () => { el("browse").events.click(); return page.sent.at(-1).params; };
  const answer = (request, rest) => page.handler("HA_SETUP_PAGE", {
    request: request.request, cursor: 1, revision: digest, view: digest, total: 1, choices: [choice], ...rest,
  });
  page.push({}, { can_browse: true });
  answer(open(), { total: 2, next_cursor: 2 });
  el("close-picker").events.click();
  const complete = open();
  assert.equal(complete.known_view, undefined);
  answer(complete);
  el("close-picker").events.click();
  const changed = open();
  assert.equal(changed.known_view, digest);
  answer(changed, { revision: "b".repeat(64), view: "b".repeat(64),
    choices: [{ id: "light.new", name: "New lamp" }] });
  assert.match(el("choice-rows").innerHTML, /New lamp/);
  el("close-picker").events.click();
  const denied = open();
  assert.equal(denied.known_view, "b".repeat(64));
  page.handler("HA_SETUP_PAGE", { request: denied.request, error: "Permission denied" });
  assert.doesNotMatch(el("choice-rows").innerHTML, /New lamp/);
  el("close-picker").events.click();
  assert.equal(open().known_view, undefined);
});

test("the unchanged results use first-page scrolling and reconnect restores focus", () => {
  const page = setupPage();
  const el = page.document.getElementById;
  const open = () => { el("browse").events.click(); return page.sent.at(-1).params; };
  page.push({}, { can_browse: true });
  const first = open();
  page.handler("HA_SETUP_PAGE", { request: first.request, cursor: 1,
    revision: digest, view: digest, total: 1, choices: [choice], helper: false });
  el("close-picker").events.click();
  const again = open();
  let scrolled = 0;
  el("picker").scrollIntoView = () => { scrolled++; };
  el("apply").getBoundingClientRect = () => ({ bottom: 900 });
  page.handler("HA_SETUP_PAGE", { request: again.request, unchanged: true,
    revision: digest, view: digest, total: 1, helper: false });
  assert.equal(scrolled, 1);
  el("picker").contains = (element) => element === el("search");
  page.connect();
  assert.equal(el("picker").hidden, true);
  assert.equal(page.document.activeElement, el("device-detail"));
});
