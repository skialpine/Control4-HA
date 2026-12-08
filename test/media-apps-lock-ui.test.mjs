import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import vm from "node:vm";
import elementLookup from "./html-fixture.mjs";

test("Change device is locked while a Media Player's apps are being added", () => {
  const document = {
    getElementById: elementLookup(() => ({
      dataset: {},
      parentElement: { hidden: false },
      contains() { return false; },
      querySelector() { return null; },
      addEventListener() {},
      focus() { document.activeElement = this; },
    }), "src/ha/setup.html"),
  };
  let options, busyChanged, adding = false;
  vm.runInNewContext(fs.readFileSync(path.join(import.meta.dirname, "../src/ha/setup.js"), "utf8"), {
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
