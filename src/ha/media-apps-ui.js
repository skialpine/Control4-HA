// Apps card on Media Player's Device Setup: choose the apps to connect, from
// the mini-apps already in the project and the Custom App.
function installMediaApps(requestId, busyChanged) {
  "use strict";
  var slot = document.getElementById("media-apps-slot");
  if (!slot) return null;
  slot.innerHTML =
    '<section class="card" id="media-apps" aria-labelledby="media-apps-title" hidden>' +
    '<h2 id="media-apps-title">Apps</h2>' +
    '<p class="setup-detail" id="media-apps-detail"></p>' +
    '<fieldset id="media-apps-choices"><legend class="setup-visually-hidden">Apps to add</legend>' +
    '<div class="app-grid" id="media-apps-rows"></div></fieldset>' +
    '<p class="setup-detail" id="media-apps-note" hidden></p>' +
    '<div class="setup-actions"><button class="btn btn-primary" type="button" id="media-apps-add" disabled>Add apps</button>' +
    '<button class="btn btn-outline" type="button" id="media-apps-all">Select all</button></div>' +
    '<p class="setup-detail" id="media-apps-status" role="status" tabindex="-1" hidden></p>' +
    "</section>";
  var card = document.getElementById("media-apps");
  var rows = document.getElementById("media-apps-rows");
  var add = document.getElementById("media-apps-add");
  var all = document.getElementById("media-apps-all");
  var status = document.getElementById("media-apps-status");
  var view = null, pending = null, readId = null, recheck = null;

  function say(text) {
    status.textContent = text || "";
    status.hidden = !text;
  }

  function chosen() {
    return Array.prototype.map.call(rows.querySelectorAll("input:checked:not(:disabled)"), function (input) {
      return input.value;
    });
  }

  function open() {
    return rows.querySelectorAll("input:not(:disabled)");
  }

  // What Select all ticks: the apps, but not the Custom App, which opens
  // nothing until it is given an app name.
  function selectable() {
    return Array.prototype.filter.call(open(), function (box) { return box.value !== view.custom; });
  }

  function allTicked(boxes) {
    return boxes.length > 0 && Array.prototype.every.call(boxes, function (box) { return box.checked; });
  }

  function update() {
    var count = chosen().length;
    var room = view && view.room ? " to " + view.room : "";
    add.textContent = count ? "Add " + count + " app" + (count === 1 ? "" : "s") + room : "Add apps";
    add.disabled = !!pending || !view || view.busy || count === 0;
    all.hidden = selectable().length === 0;
    all.textContent = allTicked(selectable()) ? "Clear selection" : "Select all";
    all.disabled = !!pending;
    Array.prototype.forEach.call(rows.querySelectorAll("input"), function (box) {
      box.parentNode.classList.toggle("is-chosen", box.checked && !box.disabled);
    });
  }

  function tile(app, checked, state) {
    var logo = typeof MEDIA_APP_LOGOS === "object" && MEDIA_APP_LOGOS[app.slug];
    var mark = logo
      ? '<img class="app-logo" alt="" src="' + logo + '">'
      : '<span class="app-logo app-logo-text" aria-hidden="true">' + Kit.esc(app.name.charAt(0)) + "</span>";
    var detail = app.added ? "Added" : app.key === view.custom ? "Set its name after adding" : "";
    return '<label class="app-tile' + (state ? " is-" + state : "") + '"><input type="checkbox" class="setup-visually-hidden" value="' +
      Kit.esc(app.key) + '"' + (checked ? " checked" : "") + (state ? " disabled" : "") + ">" + mark +
      '<span class="app-name">' + Kit.esc(app.name) + "</span>" +
      (detail ? '<span class="choice-detail">' + detail + "</span>" : "") +
      '<span class="app-check" aria-hidden="true"></span></label>';
  }

  function render(data) {
    view = data;
    card.hidden = false;
    var room = data.room || "this player's room";
    var apps = data.apps || [];
    var remaining = apps.filter(function (app) { return app.added !== true; }).length;
    var onlyCustom = apps.every(function (app) { return app.key === data.custom; });
    var detail;
    if (!data.ready) detail = "Connect the media player to add apps.";
    else if (apps.length && !remaining) detail = "All apps are in " + room + ".";
    else if (data.busy) detail = "Apps are being added. This list updates when that finishes.";
    else if (onlyCustom) detail = "The project has no Universal Minidriver for an app this player opens. You can add the Custom App to " + room + ".";
    else detail = "These apps are in the project and open on this player. Choose the ones to add to " + room + ".";
    if (data.ready && remaining) detail += " Each app becomes a source in the room's Watch menu.";
    document.getElementById("media-apps-detail").textContent = detail;
    var note = document.getElementById("media-apps-note");
    note.textContent = "To add an app that isn't listed, add its Universal Minidriver to " + room +
      " in Composer, then reopen this tab to add it here.";
    note.hidden = !data.ready;
    var picked = {};
    chosen().forEach(function (key) { picked[key] = true; });
    rows.innerHTML = apps.map(function (app) {
      var added = app.added === true;
      // An added app reads as ticked, and is disabled so it is not sent again.
      return tile(app, added || picked[app.key], added ? "added" : !data.ready ? "disabled" : "");
    }).join("");
    update();
    // Opened while another add runs, such as one sent through Director: only a
    // read answers with the list, so read again until it has finished.
    clearTimeout(recheck);
    if (data.ready && data.busy && !pending) recheck = setTimeout(refresh, 3000);
  }

  function refresh() {
    readId = requestId();
    Kit.sendCommand("HA_MEDIA_APPS_GET", { request: readId });
  }

  rows.addEventListener("change", function () {
    // A result is about the last add; a new choice starts the next one.
    if (!pending) say("");
    update();
  });
  all.addEventListener("click", function () {
    var on = !allTicked(selectable());
    Array.prototype.forEach.call(on ? selectable() : open(), function (box) { box.checked = on; });
    if (!pending) say("");
    update();
  });
  add.addEventListener("click", function () {
    var apps = chosen();
    if (!apps.length || pending) return;
    pending = { request: requestId() };
    if (busyChanged) busyChanged();
    pending.timer = setTimeout(function () {
      pending = null;
      if (busyChanged) busyChanged();
      say("The driver did not reply. Check its connection and try again.");
      refresh();
    }, 600000);
    say("Adding apps…");
    update();
    Kit.sendCommand("HA_MEDIA_APPS_ADD", { request: pending.request, apps: apps });
    status.focus();
  });

  return {
    refresh: refresh,
    // True while apps are being added, so the device cannot be changed meanwhile.
    busy: function () {
      return !!pending;
    },
    view: function (data) {
      if (data.request === readId && !data.error) render(data);
    },
    result: function (data) {
      if (!pending || data.request !== pending.request) return;
      say(data.error || data.message);
      if (data.pending) return;
      clearTimeout(pending.timer);
      pending = null;
      if (busyChanged) busyChanged();
      refresh();
    },
  };
}
