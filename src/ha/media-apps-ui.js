// Apps card on Media Player's Device Setup: choose the Media Apps to add.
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
    '<div class="setup-actions"><button class="btn btn-primary" type="button" id="media-apps-add" disabled>Add apps</button>' +
    '<button class="btn btn-outline" type="button" id="media-apps-all">Select all</button></div>' +
    '<p class="setup-detail" id="media-apps-status" role="status" tabindex="-1" hidden></p>' +
    "</section>";
  var card = document.getElementById("media-apps");
  var rows = document.getElementById("media-apps-rows");
  var add = document.getElementById("media-apps-add");
  var all = document.getElementById("media-apps-all");
  var status = document.getElementById("media-apps-status");
  var view = null, pending = null, readId = null;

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

  function update() {
    var count = chosen().length;
    var room = view && view.room ? " to " + view.room : "";
    add.textContent = count ? "Add " + count + " app" + (count === 1 ? "" : "s") + room : "Add apps";
    add.disabled = !!pending || !view || view.busy || count === 0;
    all.hidden = open().length === 0;
    all.textContent = open().length && count === open().length ? "Clear selection" : "Select all";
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
    var detail = app.added ? "Added" : app.slug === "custom" ? "Set up after adding" : "";
    return '<label class="app-tile' + (state ? " is-" + state : "") + '"><input type="checkbox" class="setup-visually-hidden" value="' +
      Kit.esc(app.slug) + '"' + (checked ? " checked" : "") + (state ? " disabled" : "") + ">" + mark +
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
    var detail;
    if (!data.ready) detail = "Connect the media player to add apps.";
    else if (apps.length && !remaining) detail = "All apps are in " + room + ".";
    else if (data.busy) detail = "Apps are being added. This list updates when that finishes.";
    else if (data.listed) detail = "These apps are on the player. Choose the ones to add to " + room + ".";
    else detail = "Home Assistant lists no apps for this player. Choose the apps it has to add to " + room + ".";
    if (data.ready && remaining) detail += " Each app becomes a source in the room's Watch menu.";
    document.getElementById("media-apps-detail").textContent = detail;
    var picked = {};
    chosen().forEach(function (slug) { picked[slug] = true; });
    rows.innerHTML = apps.map(function (app) {
      var added = app.added === true;
      return tile(app, !added && picked[app.slug], added ? "added" : !data.ready ? "disabled" : "");
    }).join("");
    update();
  }

  function refresh() {
    readId = requestId();
    Kit.sendCommand("HA_MEDIA_APPS_GET", { request: readId });
  }

  rows.addEventListener("change", update);
  all.addEventListener("click", function () {
    var boxes = open(), on = chosen().length !== boxes.length;
    Array.prototype.forEach.call(boxes, function (box) { box.checked = on; });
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
