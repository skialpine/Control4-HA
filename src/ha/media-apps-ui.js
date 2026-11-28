// Apps card on Media Player's Device Setup: choose the Media Apps to add.
function installMediaApps(requestId) {
  "use strict";
  var slot = document.getElementById("media-apps-slot");
  if (!slot) return null;
  slot.innerHTML =
    '<section class="card" id="media-apps" aria-labelledby="media-apps-title" hidden>' +
    '<h2 id="media-apps-title">Apps</h2>' +
    '<p class="setup-detail" id="media-apps-detail"></p>' +
    '<fieldset id="media-apps-choices"><legend class="setup-visually-hidden">Apps to add</legend>' +
    '<div id="media-apps-rows"></div></fieldset>' +
    '<div class="setup-actions"><button class="btn btn-primary" type="button" id="media-apps-add" disabled>Add apps</button></div>' +
    '<p class="setup-detail" id="media-apps-status" role="status" tabindex="-1" hidden></p>' +
    "</section>";
  var card = document.getElementById("media-apps");
  var rows = document.getElementById("media-apps-rows");
  var add = document.getElementById("media-apps-add");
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

  function update() {
    add.disabled = !!pending || !view || view.busy || chosen().length === 0;
  }

  function render(data) {
    view = data;
    card.hidden = false;
    var detail;
    if (!data.ready) detail = "Connect the media player to add apps.";
    else if (data.listed) detail = "These apps are on the player. Choose the ones to show in the room.";
    else detail = "Home Assistant lists no apps for this player. Choose the apps it has.";
    if (data.switcher) detail += " Apps connect to " + data.switcher + ".";
    document.getElementById("media-apps-detail").textContent = detail;
    var picked = {};
    chosen().forEach(function (slug) { picked[slug] = true; });
    rows.innerHTML = (data.apps || []).map(function (app) {
      var added = app.added === true;
      return '<label class="setup-choice"><input type="checkbox" value="' + Kit.esc(app.slug) + '"' +
        (added || picked[app.slug] ? " checked" : "") + (added || !data.ready ? " disabled" : "") + "><span>" +
        Kit.esc(app.name) + (added ? '<span class="choice-detail">Added</span>' : "") + "</span></label>";
    }).join("");
    update();
  }

  function refresh() {
    readId = requestId();
    Kit.sendCommand("HA_MEDIA_APPS_GET", { request: readId });
  }

  rows.addEventListener("change", update);
  add.addEventListener("click", function () {
    var apps = chosen();
    if (!apps.length || pending) return;
    pending = { request: requestId() };
    pending.timer = setTimeout(function () {
      pending = null;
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
    view: function (data) {
      if (data.request === readId && !data.error) render(data);
    },
    result: function (data) {
      if (!pending || data.request !== pending.request) return;
      say(data.error || data.message);
      if (data.pending) return;
      clearTimeout(pending.timer);
      pending = null;
      refresh();
    },
  };
}
