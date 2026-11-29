const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");
const elementLookup = require("./html-fixture");

test("Change device is locked while a Media Player's apps are being added", () => {
  const document = {
    getElementById: elementLookup(() => ({
      dataset: {},
      parentElement: { hidden: false },
      contains() { return false; },
      querySelector() { return null; },
      addEventListener() {},
      focus() { document.activeElement = this; },
    }), "src/ha/setup.html", "src/ha/migration.html"),
  };
  let options, busyChanged, adding = false;
  vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../src/ha/setup.js"), "utf8"), {
    document,
    window: { addEventListener() {} },
    clearTimeout() {},
    setTimeout() {},
    installMediaApps(_, changed) {
      busyChanged = changed;
      return { busy: () => adding, refresh() {}, view() {}, result() {} };
    },
    Kit: {
      esc(value) { return value; },
      initPropertiesCard() {},
      connectDriver(config) { options = config; },
    },
  });
  const browse = document.getElementById("browse");
  options.handlers.HA_SETUP_STATE({ status: "Device connected", selected_id: "media_player.den", can_browse: true });
  assert.equal(browse.disabled, false);

  adding = true;
  busyChanged();
  assert.equal(browse.disabled, true, "the device cannot change while apps are added");

  adding = false;
  busyChanged();
  assert.equal(browse.disabled, false, "the device can change again once the add finishes");
});
