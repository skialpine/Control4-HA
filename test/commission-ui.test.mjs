import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import vm from "node:vm";
import elementLookup from "./html-fixture.mjs";

function quickSetup() {
  const source = ["extend/picker.js", "ha/commission-ui.js"].map(file =>
    fs.readFileSync(path.join(import.meta.dirname, "../src", file), "utf8")).join("\n");
  const sent = [];
  const document = {
    hidden: false,
    addEventListener(event, handler) { this[event] = handler; },
    getElementById: elementLookup(() => ({
        value: "",
        parentNode: { classList: { toggle() {} } },
        contains() { return false; },
        querySelectorAll() { return []; },
        setAttribute() {},
        focus() { document.activeElement = this; },
        addEventListener(event, handler) { this[event] = handler; },
    }), "drivers/coordinator/www/html/index.html", "src/extend/picker.html"),
  };
  let options;
  vm.runInNewContext(source, {
    document,
    window: { addEventListener() {} },
    requestAnimationFrame() {},
    TextEncoder,
    Option: class {},
    setTimeout(callback, delay) { if (delay === 0) callback(); },
    clearTimeout() {},
    SwitchUpgradePage: { connect() {} },
    Kit: {
      esc(value) { return value; },
      sendCommand(command, params) { sent.push({ command, params }); },
      connectDriver(config) { options = config; },
    },
  });
  options.onConnect();
  function reply(online, request = sent.at(-1).params.request, state = {}) {
    options.handlers.HA_ADD_STATE({
      request,
      can_browse: online,
      rooms: [{ id: 19, name: "Room" }],
      setups: [{ id: "lighting", name: "Lighting" }],
      ...state,
    });
  }
  return {
    sent, document, reply,
    page(data) {
      options.handlers.HA_ADD_PAGE({ request: sent.at(-1).params.request, ...data });
    },
    connected: options.handlers.HA_ADD_CONNECTED,
    disconnected: options.handlers.HA_ADD_DISCONNECTED,
    answer(command, data) {
      options.handlers[command]({ request: sent.at(-1).params.request, ...data });
    },
  };
}

test("Quick Setup finds an independent load by exact entity ID without changing its visible name", () => {
  const { document, page, reply } = quickSetup();
  reply(true);
  page({
    revision: "test-catalog",
    cursor: 1,
    total: 2,
    choices: [
      { id: "device:fixture", entity_ids: ["light.some_id"], name: "Entry lighting", area: "Hall", family: "light", families: ["light"] },
      { id: "light.another_id", name: "Table lamp", area: "Hall", family: "light", families: ["light"] },
    ],
  });
  const search = document.getElementById("search");
  const rows = document.getElementById("choice-rows");
  search.value = " LIGHT.SOME_ID ";
  search.input();
  assert.match(rows.innerHTML, /Entry lighting/);
  assert.doesNotMatch(rows.innerHTML, /Table lamp|light\.some_id/);
  search.value = "light.some";
  search.input();
  assert.doesNotMatch(rows.innerHTML, /Entry lighting/);
});

test("an authenticated connection opens the device list without manual retry", () => {
  const { sent, document, reply, connected } = quickSetup();
  const retry = document.getElementById("reload-state");
  reply(false);
  assert.equal(retry.hidden, false);
  retry.focus();
  connected();
  assert.equal(sent.at(-1).command, "HA_ADD_GET");
  reply(true);
  assert.equal(sent.at(-1).command, "HA_ADD_BROWSE");
  assert.equal(retry.hidden, true);
  assert.equal(document.activeElement, document.getElementById("search"));
  connected();
  assert.equal(sent.length, 3);
});

test("an online signal takes precedence over an in-flight offline response", () => {
  const { sent, document, reply, connected } = quickSetup();
  const stale = sent[0].params.request;
  connected();
  reply(false, stale);
  assert.equal(sent.length, 2);
  reply(true);
  assert.equal(sent.at(-1).command, "HA_ADD_BROWSE");
  assert.equal(document.getElementById("connection").textContent, "Connected");
});

test("returning to a disconnected tab checks state once if it missed the push", () => {
  const { sent, document, reply } = quickSetup();
  const stale = sent[0].params.request;
  document.hidden = true;
  document.visibilitychange();
  assert.equal(sent.length, 1);
  document.hidden = false;
  document.visibilitychange();
  reply(false, stale);
  assert.equal(sent.length, 2);
  reply(true);
  assert.equal(sent.at(-1).command, "HA_ADD_BROWSE");
});

test("an open picker stops showing Connected on loss and resumes browsing on reconnect", () => {
  const { sent, document, reply, connected, disconnected } = quickSetup();
  reply(true);
  disconnected();
  assert.equal(document.getElementById("connection").textContent, "Checking connection…");
  assert.equal(sent.at(-1).command, "HA_ADD_GET");
  reply(false);
  assert.equal(document.getElementById("reload-state").hidden, false);
  connected();
  reply(true);
  assert.equal(document.getElementById("connection").textContent, "Connected");
  assert.equal(sent.at(-1).command, "HA_ADD_BROWSE");
});

// A change event from a row control, as the browser delivers it to the row container.
function rowEvent(id, field, props = {}) {
  return {
    target: {
      dataset: { field },
      closest() { return { dataset: { choice: id } }; },
      setAttribute() {},
      ...props,
    },
  };
}

function lastPreview(sent) {
  return sent.filter((message) => message.command === "HA_ADD_PREVIEW").at(-1);
}

const KITCHEN_ROOMS = [
  { id: 21, name: "Kitchen" },
  { id: 22, name: "Office" },
  { id: 23, name: "Office" },
];

function roomPage(page, choices, revision = "rooms-catalog") {
  page({ revision, cursor: 1, total: choices.length, choices });
}

test("Quick Setup places a device in the one room named after its area and asks when none or several match", () => {
  const { document, sent, page, reply } = quickSetup();
  reply(true, undefined, { rooms: KITCHEN_ROOMS });
  roomPage(page, [
    { id: "light.island", name: "Island", area: " kitchen ", family: "light", families: ["light"] },
    { id: "light.porch", name: "Porch", area: "Porch", family: "light", families: ["light"] },
    { id: "light.desk", name: "Desk", area: "Office", family: "light", families: ["light"] },
  ]);
  const rows = document.getElementById("choice-rows");
  const review = document.getElementById("review");
  // The unique match ignores case and spaces; the other two have no room until one is chosen.
  rows.change(rowEvent("light.island", "checked", { checked: true }));
  assert.equal(review.disabled, false);
  rows.change(rowEvent("light.porch", "checked", { checked: true }));
  assert.equal(review.disabled, true);
  assert.equal(document.getElementById("review-blocker").textContent, "Choose a room for Porch");
  rows.change(rowEvent("light.desk", "checked", { checked: true }));
  assert.equal(document.getElementById("review-blocker").textContent, "Choose a room for Porch · 2 to fix");
  // Two rooms share a name, so each is shown with its room number to tell them apart.
  assert.match(rows.innerHTML, /Office \(room 22\)/);
  assert.match(rows.innerHTML, /Office \(room 23\)/);
  // The installer's choices are what the review sends, including over the matched room.
  rows.change(rowEvent("light.porch", "room_id", { value: "22" }));
  rows.change(rowEvent("light.desk", "room_id", { value: "23" }));
  rows.change(rowEvent("light.island", "room_id", { value: "23" }));
  assert.equal(review.disabled, false);
  review.click();
  assert.deepEqual(Array.from(lastPreview(sent).params.choices, (choice) => [choice.choice_id, choice.room_id]), [
    ["light.island", 23],
    ["light.porch", 22],
    ["light.desk", 23],
  ]);
});

test("a room choice that is cleared blocks the review again", () => {
  const { document, page, reply } = quickSetup();
  reply(true, undefined, { rooms: KITCHEN_ROOMS });
  roomPage(page, [{ id: "light.island", name: "Island", area: "Kitchen", family: "event", families: ["event"] }]);
  const rows = document.getElementById("choice-rows");
  rows.change(rowEvent("light.island", "checked", { checked: true }));
  assert.equal(document.getElementById("review").disabled, false);
  rows.change(rowEvent("light.island", "room_id", { value: "" }));
  assert.equal(document.getElementById("review").disabled, true);
  assert.equal(document.getElementById("review-blocker").textContent, "Choose a room for Island");
});

test("selections are kept per device type and reviewed together", () => {
  const { document, sent, page, reply } = quickSetup();
  reply(true, undefined, {
    rooms: KITCHEN_ROOMS,
    setups: [{ id: "lighting", name: "Lighting" }, { id: "fan", name: "Fans" }],
  });
  roomPage(page, [{ id: "light.island", name: "Island", area: "Kitchen", family: "light", families: ["light"] }], "lights-1");
  const rows = document.getElementById("choice-rows");
  rows.change(rowEvent("light.island", "checked", { checked: true }));
  const kind = document.getElementById("setup-kind");
  kind.value = "fan";
  kind.change();
  roomPage(page, [{ id: "fan.ceiling", name: "Ceiling", area: "Kitchen", family: "fan", families: ["fan"] }], "fans-1");
  rows.change(rowEvent("fan.ceiling", "checked", { checked: true }));
  assert.equal(document.getElementById("selected-count").textContent, "2 selected");
  document.getElementById("review").click();
  const preview = lastPreview(sent).params;
  // Each choice keeps the list it came from; the first list's revision is the batch's.
  assert.equal(preview.revision, "lights-1");
  assert.deepEqual(Array.from(preview.choices, (choice) => [choice.choice_id, choice.room_id, choice.revision]), [
    ["light.island", 21, undefined],
    ["fan.ceiling", 21, "fans-1"],
  ]);
});

test("refreshing Lights preserves an unchanged switch and checks its current revision", () => {
  const { document, sent, page, reply } = quickSetup();
  reply(true, undefined, { rooms: KITCHEN_ROOMS, setups: [
    { id: "lighting", name: "Lights and switches" }, { id: "light", name: "Lights" },
  ] });
  const outlet = { id: "outlet", name: "Outlet", area: "Kitchen", family: "switch", families: ["switch"] };
  const lamp = { id: "lamp", name: "Lamp", area: "Kitchen", family: "light", families: ["light", "switch"] };
  roomPage(page, [outlet], "first");
  const rows = document.getElementById("choice-rows");
  rows.change(rowEvent("outlet", "checked", { checked: true }));
  rows.input(rowEvent("outlet", "name", { value: "Desk outlet" }));
  const kind = document.getElementById("setup-kind");
  kind.value = "light";
  kind.change();
  roomPage(page, [outlet], "first");
  document.getElementById("browse").click({ currentTarget: { getAttribute() { return "false"; } } });
  assert.equal(sent.at(-1).params.setup, "lighting");
  page({ cursor: 1, next_cursor: 2, revision: "next", total: 2, choices: [lamp] });
  assert.equal(document.getElementById("review").disabled, true);
  assert.equal(sent.at(-1).params.cursor, 2);
  page({ cursor: 2, revision: "next", total: 2, choices: [outlet] });
  assert.match(rows.innerHTML, /Lamp/);
  assert.doesNotMatch(rows.innerHTML, /Outlet/);
  document.getElementById("review").click();
  const preview = lastPreview(sent).params;
  assert.equal(preview.revision, "next");
  assert.equal(preview.choices[0].name, "Desk outlet");
});

test("the review and its results show each reason in the Coordinator's words", () => {
  const { document, sent, page, reply, answer } = quickSetup();
  reply(true, undefined, { rooms: KITCHEN_ROOMS });
  roomPage(page, [{ id: "event.doorbell", name: "Doorbell", area: "Kitchen", family: "event", families: ["event"] }]);
  document.getElementById("choice-rows").change(rowEvent("event.doorbell", "checked", { checked: true }));
  const item = { choice_id: "event.doorbell", name: "Doorbell", family: "event", room_name: "Kitchen" };
  document.getElementById("review").click();
  answer("HA_ADD_PREVIEWED", {
    id: "plan-1",
    items: [{ ...item, decision: "review", reason: "legacy_event_match", reason_text: "Review the older event driver." }],
  });
  const review = document.getElementById("preview-rows").innerHTML;
  assert.match(review, /<p>Review the older event driver\.<\/p>/);
  assert.doesNotMatch(review, /undefined/);
  document.getElementById("edit").click();
  document.getElementById("review").click();
  answer("HA_ADD_PREVIEWED", { id: "plan-2", items: [{ ...item, decision: "add" }] });
  document.getElementById("apply").click();
  assert.equal(sent.at(-1).command, "HA_ADD_APPLY");
  answer("HA_ADD_RESULT", {
    complete: false,
    items: [{ choice_id: item.choice_id, status: "needs_attention", reason: "target_changed", reason_text: "Review it again." }],
  });
  assert.match(document.getElementById("result-rows").innerHTML, /<p>Needs attention<\/p><p>Review it again\.<\/p>/);
});

test("disconnect during source repair returns control to Cancel", { timeout: 2000 }, async () => {
  const { document, page, reply, disconnected, sent } = quickSetup();
  const el = document.getElementById;
  el("repair-device").selectedIndex = 0;
  el("repair-device").replaceChildren = el("repair-source").replaceChildren = () => {};
  el("repair-source").add = el("repair-dialog").showModal = () => {};
  reply(true);
  page({
    revision: "fixture", cursor: 1, total: 1,
    missing: [{ device: 12, old: "old", name: "Desk", room: "Study", family: "light" }],
    choices: [{ id: "lamp", name: "Lamp", family: "light", families: ["light"] }],
  });
  el("repair-open").onclick();
  el("repair-source").value = "lamp";
  el("repair-source").onchange();
  const saving = el("repair-confirm").onclick();
  assert.equal(sent.at(-1).command, "HA_REPAIR");
  assert.equal(el("repair-cancel").disabled, true);
  disconnected();
  await saving;
  assert.equal(el("repair-cancel").disabled, false);
  assert.equal(document.activeElement, el("repair-cancel"));
  assert.match(el("repair-error").textContent, /Refresh/);
});

test("a relay belongs to the switches, in the missing sources and when its list changes", () => {
  const { document, sent, page, reply, answer } = quickSetup();
  reply(true, undefined, { rooms: KITCHEN_ROOMS, setups: [
    { id: "lighting", name: "Lights and switches" }, { id: "switch", name: "Switches" },
  ] });
  const kind = document.getElementById("setup-kind");
  const gate = { id: "gate", name: "Gate", area: "Kitchen", family: "switch", families: ["light", "switch", "relay"] };
  kind.value = "switch";
  kind.change();
  page({
    revision: "first", cursor: 1, total: 1, choices: [gate],
    missing: [{ device: 12, old: "old", name: "Pump", room: "Study", family: "relay" }],
  });
  assert.equal(document.getElementById("repair-open").hidden, false);
  const rows = document.getElementById("choice-rows");
  rows.change(rowEvent("gate", "checked", { checked: true }));
  rows.change(rowEvent("gate", "family", { value: "relay" }));
  document.getElementById("review").click();
  assert.equal(lastPreview(sent).params.choices[0].family, "relay");
  answer("HA_ADD_PREVIEWED", { error: "The device list changed.", changed_family: "relay" });
  assert.equal(kind.value, "lighting");
  assert.equal(sent.at(-1).params.setup, "lighting");
  assert.match(document.getElementById("addition-status").textContent, /^The switch list changed/);
});
