// The base test target discovers test/*.test.mjs. Each Lua fixture gets
// its own driver environment, just as it does in the template render matrix.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import test from "node:test";
import { createContext, runInContext, Script } from "node:vm";

// Check the installed base after either template changes. Copier renders
// the extension alone in temporary directories during an update.
if (!existsSync("src/lib/ui/page.lua")) {
  throw new Error("Enable ui in the Finite Labs base template and update the project with Copier.");
}
if (existsSync("src/extend/lighting.lua") && !existsSync("src/lib/light/range.lua")) {
  throw new Error("Enable light in the Finite Labs base template for Extend buttons and lighting.");
}

for (const file of readdirSync("test/extend").sort()) {
  if (!/^test_.*\.lua$/.test(file)) continue;
  test("Extend " + file, () => {
    execFileSync("luajit", ["test/extend/" + file], {
      env: { ...process.env, LUA_PATH: "test/?.lua;src/?.lua;vendor/?.lua;;" },
    });
  });
}

// Parsing finds what a page would refuse to load.
for (const file of readdirSync("src/extend").sort()) {
  if (!file.endsWith(".js")) continue;
  test("Extend " + file, () => {
    new Script(readFileSync("src/extend/" + file, "utf8"), { filename: file });
  });
}

// The page scripts, with timers that run only when a test fires them.
function page() {
  const timers = [];
  const elements = {};
  const context = createContext({
    clearTimeout: (timer) => timers.includes(timer) && timers.splice(timers.indexOf(timer), 1),
    document: { getElementById: (id) => (elements[id] ??= { textContent: "" }) },
    setTimeout: (run, ms) => {
      const timer = { run, ms };
      timers.push(timer);
      return timer;
    },
  });
  for (const file of ["ask.js", "batch.js"]) runInContext(readFileSync("src/extend/" + file, "utf8"), context);
  const settle = () => new Promise((resolve) => setImmediate(resolve));
  return { context, elements, timers, settle, fire: () => (timers.shift().run(), settle()) };
}

// A link like the base page kit's: any push of the name ends a call.
function link() {
  const listeners = [];
  const sent = [];
  let waiting = [];
  return {
    sent,
    listen: (name, take) => listeners.push([name, take]),
    call: (command, params) => (sent.push(params), new Promise((resolve) => waiting.push(resolve))),
    push(name, data) {
      for (const [wanted, take] of listeners) if (wanted === name) take(data);
      waiting.splice(0).forEach((resolve) => resolve(data));
    },
  };
}

test("A read is repeated under one request ID, and a change is sent once", async () => {
  for (const read of [true, false]) {
    const { context } = page();
    const requests = [];
    const silent = { listen() {}, call: async (_, params) => (requests.push(params.request), null) };
    await assert.rejects(context.createAsk()(silent, "GET", {}, "STATE", { read }), /No reply/);
    assert.equal(requests.length, read ? 4 : 1);
    assert.equal(new Set(requests).size, 1);
  }
});

test("A late answer to a read doesn't end a change", async () => {
  const { context, settle } = page();
  const driver = link();
  const change = context.createAsk()(driver, "START", {}, "STATE");
  await settle();
  driver.push("STATE", { request: "an earlier read" });
  await settle();
  driver.push("STATE", { request: driver.sent[0].request, started: true });
  assert.equal((await change).started, true);
  assert.equal(driver.sent.length, 1);
});

test("An answer that says what went wrong is the error", async () => {
  const { context, settle } = page();
  const driver = link();
  const change = context.createAsk()(driver, "START", {}, "STATE");
  await settle();
  driver.push("STATE", { request: driver.sent[0].request, error: "Already running." });
  await assert.rejects(change, /Already running/);
  assert.equal(driver.sent.length, 1);
});

const running = { running: true, step: 1, steps: 2, index: 2, total: 3 };

test("A list's progress is lost only after every try fails", async () => {
  const { context, timers, fire } = page();
  let asked = 0;
  let lost = 0;
  const read = async () => {
    asked++;
    throw Error("late");
  };
  context.createBatchView({ read, describe: () => "", finished() {}, lost: () => lost++ }).watch();
  while (timers.length) await fire();
  assert.deepEqual([asked, lost], [4, 1]);
});

test("A pushed state outranks a read that is still out", async () => {
  const { context, elements, timers, settle, fire } = page();
  const reads = [];
  let lost = 0;
  let finished = 0;
  const view = context.createBatchView({
    read: () => new Promise((resolve, reject) => reads.push({ resolve, reject })),
    describe: (state) => "Device " + state.index,
    finished: () => finished++,
    lost: () => lost++,
    tries: 1,
  });
  view.watch();
  await fire();
  view.receive(running);
  reads[0].reject(Error("late"));
  await settle();
  assert.deepEqual([lost, timers.length], [0, 1]);
  await fire();
  view.receive({ ...running, index: 3 });
  reads[1].resolve(running);
  await settle();
  assert.equal(elements["setup-progress-status"].textContent, "Device 3");
  view.receive(undefined);
  view.receive({ running: false });
  assert.deepEqual([finished, timers.length], [1, 0]);
});
