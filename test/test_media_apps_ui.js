const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

// The Apps card with a minimal document: each element is created on first
// use, and keeps the handlers the card adds so a test can fire them. The app
// list reads its checkboxes back from the HTML the card writes.
function card(hooks = {}) {
  const elements = new Map();
  const element = () => {
    const listeners = {};
    return {
      hidden: false,
      textContent: "",
      innerHTML: "",
      disabled: false,
      listeners,
      classList: { toggle() {} },
      addEventListener(type, handler) { listeners[type] = handler; },
      querySelectorAll() { return []; },
      focus() {},
    };
  };
  const rows = () => {
    const list = element();
    let html = "";
    let boxes = [];
    Object.defineProperty(list, "innerHTML", {
      get: () => html,
      set(value) {
        html = value;
        boxes = [...value.matchAll(/<input [^>]*value="([^"]*)"([^>]*)>/g)].map((match) => ({
          value: match[1],
          checked: / checked/.test(match[2]),
          disabled: / disabled/.test(match[2]),
          parentNode: { classList: { toggle() {} } },
        }));
      },
    });
    list.boxes = () => boxes;
    list.querySelectorAll = (selector) => boxes.filter((box) =>
      (!selector.includes(":checked") || box.checked) && (!selector.includes(":not(:disabled)") || !box.disabled));
    return list;
  };
  const context = {
    document: {
      getElementById(id) {
        if (!elements.has(id)) elements.set(id, id === "media-apps-rows" ? rows() : element());
        return elements.get(id);
      },
    },
    setTimeout: hooks.setTimeout || (() => {}),
    clearTimeout() {},
    MEDIA_APP_LOGOS: { netflix: "data:image/png;base64,AA==" },
    Kit: { esc: (value) => String(value), sendCommand: hooks.sendCommand || (() => {}) },
  };
  vm.runInNewContext(
    fs.readFileSync(path.join(__dirname, "../src/ha/media-apps-ui.js"), "utf8") +
      "\nthis.apps = installMediaApps(function () { return 'read'; });",
    context,
  );
  context.apps.refresh();
  const get = (id) => context.document.getElementById(id);
  return {
    apps: context.apps,
    element: get,
    boxes: () => get("media-apps-rows").boxes(),
    fire: (id, type) => get(id).listeners[type](),
  };
}

const offer = [
  { key: "um_netflix.c4z", slug: "netflix", name: "Netflix", added: false },
  { key: "um_tunein.c4z", name: "TuneIn", added: false },
  { key: "custom", slug: "custom", name: "Custom App", added: false },
];

test("The Apps card offers the project's apps by their driver files and says how to add more", () => {
  const { apps, element } = card();
  apps.view({ request: "read", ready: true, room: "Den", custom: "custom", apps: offer });
  const rows = element("media-apps-rows").innerHTML;
  assert.match(rows, /value="um_netflix\.c4z"/, "an app is chosen by its driver file");
  assert.match(rows, /<img class="app-logo" alt="" src="data:image\/png;base64,AA=="><span class="app-name">Netflix/);
  assert.match(rows, /app-logo-text" aria-hidden="true">T<\/span><span class="app-name">TuneIn/, "an app without a tile shows its initial");
  assert.match(rows, /value="custom".*Set its name after adding/);
  assert.equal(
    element("media-apps-detail").textContent,
    "These apps are in the project and open on this player. Choose the ones to add to Den." +
      " Each app becomes a source in the room's Watch menu.",
  );
  const note = element("media-apps-note");
  assert.equal(note.hidden, false);
  assert.equal(
    note.textContent,
    "To add an app that isn't listed, add its Universal Minidriver to Den in Composer, then reopen this tab to add it here.",
  );
});

test("The note waits until the media player is connected", () => {
  const { apps, element } = card();
  apps.view({ request: "read", ready: false, apps: [] });
  assert.equal(element("media-apps-detail").textContent, "Connect the media player to add apps.");
  assert.equal(element("media-apps-note").hidden, true);
});

test("An app already in the room reads as ticked and can't be chosen again", () => {
  const { apps, element } = card();
  apps.view({ request: "read", ready: true, room: "Den", custom: "custom", apps: [{ ...offer[0], added: true }, offer[2]] });
  const rows = element("media-apps-rows").innerHTML;
  assert.match(rows, /value="um_netflix\.c4z" checked disabled>/);
  assert.match(rows, /Netflix<\/span><span class="choice-detail">Added/);
  assert.match(rows, /value="custom">.*Set its name after adding/);
});

test("Opened while another add runs, the card reads the list again until it finishes", () => {
  const timers = [];
  const sent = [];
  const { apps, element } = card({
    setTimeout: (fn, ms) => timers.push({ fn, ms }),
    sendCommand: (command) => sent.push(command),
  });
  apps.view({ request: "read", ready: true, busy: true, room: "Den", custom: "custom", apps: offer });
  assert.equal(element("media-apps-detail").textContent, "Apps are being added. This list updates when that finishes. Each app becomes a source in the room's Watch menu.");
  assert.equal(timers.length, 1);
  assert.equal(timers[0].ms, 3000);
  sent.length = 0;
  timers[0].fn();
  assert.deepEqual(sent, ["HA_MEDIA_APPS_GET"]);
});

test("With only the Custom App offered, the card says no app's Universal Minidriver is in the project yet", () => {
  const { apps, element } = card();
  apps.view({ request: "read", ready: true, room: "Den", custom: "custom", apps: [offer[2]] });
  assert.equal(
    element("media-apps-detail").textContent,
    "The project has no Universal Minidriver for an app this player opens. You can add the Custom App to Den." +
      " Each app becomes a source in the room's Watch menu.",
  );
  assert.equal(element("media-apps-note").hidden, false, "the note says how to add one");
  assert.equal(element("media-apps-all").hidden, true, "Select all has nothing to tick");
});

test("Add apps sends exactly the ticked apps, and Select all leaves out the Custom App", () => {
  const sent = [];
  const { apps, element, boxes, fire } = card({
    sendCommand: (command, params) => sent.push({ command, params: JSON.parse(JSON.stringify(params)) }),
  });
  apps.view({ request: "read", ready: true, room: "Den", custom: "custom", apps: offer });
  boxes()[1].checked = true;
  fire("media-apps-rows", "change");
  assert.equal(element("media-apps-add").textContent, "Add 1 app to Den");
  fire("media-apps-all", "click");
  assert.deepEqual(boxes().map((box) => box.checked), [true, true, false], "Select all leaves out the Custom App");
  assert.equal(element("media-apps-all").textContent, "Clear selection");
  boxes()[2].checked = true;
  fire("media-apps-rows", "change");
  boxes()[0].checked = false;
  fire("media-apps-rows", "change");
  fire("media-apps-add", "click");
  assert.deepEqual(sent.at(-1), {
    command: "HA_MEDIA_APPS_ADD",
    params: { request: "read", apps: ["um_tunein.c4z", "custom"] },
  });
});

test("A result that names what failed stays until the choice changes", () => {
  const { apps, element, boxes, fire } = card();
  const status = element("media-apps-status");
  apps.view({ request: "read", ready: true, room: "Den", custom: "custom", apps: offer });
  boxes()[0].checked = boxes()[1].checked = true;
  fire("media-apps-rows", "change");
  fire("media-apps-add", "click");
  apps.result({ request: "read", message: "Adding apps…", pending: true });
  assert.equal(status.textContent, "Adding apps…");
  const failed = "Added Netflix to Den. It appears in its Watch menu. Not added: TuneIn. Select Add apps to try again.";
  apps.result({ request: "read", error: failed });
  apps.view({ request: "read", ready: true, room: "Den", custom: "custom", apps: [{ ...offer[0], added: true }, offer[1], offer[2]] });
  assert.deepEqual([status.textContent, status.hidden], [failed, false], "the result outlasts the list's refresh");
  assert.equal(element("media-apps-add").textContent, "Add 1 app to Den", "TuneIn stays chosen to try again");
  boxes()[1].checked = false;
  fire("media-apps-rows", "change");
  assert.deepEqual([status.textContent, status.hidden], ["", true], "a new choice clears the old result");
});
