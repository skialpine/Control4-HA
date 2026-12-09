var SwitchUpgradePage = (function () {
  "use strict";
  var el = function (id) { return document.getElementById("migration-" + id); };
  var panel = document.getElementById("migration");
  var selection = new Set(), phase = "loading", plan, pending, sequence = 0, cached = [], results = [];
  var resultToken, removalScope, migrationRunning = false;
  // The Room Player chosen in review for each player whose apps move, by its
  // ID, and the pickers showing them.
  var roomPlayers = {}, roomPlayerPickers = {};
  var migrationStatusTimer, statusWait = 18000;
  var openingRecheckToken;
  var readinessChecks = 0, readinessTimer, connectedDuringScan = false;
  var readinessDelays = [2000, 4000, 8000];
  var prefix = "upgrade-" + Math.random().toString(36).slice(2) + "-";
  var summary = el("summary"), next = el("next"), back = el("back"), refresh = el("refresh");
  var backup = el("backup"), list = el("switches"), cleanup = el("cleanup");
  var startDialog = el("start-dialog");
  var remove = el("remove"), removeDialog = el("remove-dialog");
  // The rows the last Check removal showed, and whether Control4 refused this
  // page's session a removal, after which only the Composer steps are offered.
  var removalRows = [], removalRefused = false;
  var REFUSED = "Quick Setup couldn’t remove this driver. Delete it in Composer, then choose Check removal.";
  var guide = el("guide"), programmingNotes = {
    found: "Programming to update",
    check: "Programming needs a Composer check",
  };
  // A light's type, color format and white range read as plain values; any
  // other family's settings as their property names and values.
  var lightSettingText = {
    kind: function (value) { return value; },
    format: function (value) { return value + " color"; },
    range: function (value) { return value.replace("-", "–") + " K"; },
  };
  function settingsText(settings, light) {
    settings = settings || {};
    if (light) {
      return ["kind", "format", "range"].filter(function (name) { return settings[name]; })
        .map(function (name) { return lightSettingText[name](settings[name]); }).join(", ");
    }
    return Object.keys(settings).sort().map(function (name) { return name + ": " + settings[name]; }).join(", ");
  }
  function driverLabel(name, room) {
    return name + (room ? " in " + room : " in an unknown room");
  }
  function button(element, visible, label) {
    element.hidden = !visible;
    if (label) element.textContent = label;
  }

  // The controller session Composer opens this page with. The page kit reads
  // the same address parameters but offers only reads, so Quick Setup's one
  // write, removing an old driver, is sent here.
  function controllerSession() {
    var token = new URLSearchParams(window.location.search).get("apitoken");
    return Kit.apiHost && token ? { host: Kit.apiHost, token: token } : null;
  }

  // Removes one device through the controller's web API. It resolves only when
  // Control4 answers that the device was deleted, and rejects with what went
  // wrong (an HTTP status, a timeout or a network error), never the session.
  function removeItem(id) {
    var session = controllerSession();
    if (!session || !/^[1-9][0-9]{0,9}$/.test(String(id))) {
      return Promise.reject({ kind: "not sent" });
    }
    var origin = /^https?:\/\//i.test(session.host) ? session.host.replace(/\/$/, "") : "https://" + session.host;
    var abort = new AbortController();
    var timer = setTimeout(function () { abort.abort(); }, 15000);
    return fetch(origin + "/api/v1/items/" + id, {
      method: "DELETE", headers: { Authorization: "Bearer " + session.token }, redirect: "error", signal: abort.signal,
    }).then(function (response) {
      return response.json().catch(function () { return null; }).then(function (body) {
        if (response.ok && body && body.status === "Deleted") return "Deleted";
        throw { kind: "HTTP " + response.status, status: response.status };
      });
    }, function () {
      throw { kind: abort.signal.aborted ? "timeout" : "network error" };
    }).finally(function () { clearTimeout(timer); });
  }

  function canRemove(rows) {
    return !removalRefused && !!controllerSession() && typeof removeDialog.showModal === "function"
      && rows.some(function (row) { return row.state === "ready"; });
  }

  // Whether a row waits for a Universal Minidriver the installer adds in
  // Composer.
  function waitsForApp(row) {
    return (row.miniApps || []).some(function (app) { return app.missing; });
  }

  function offered(row, id) {
    return (row.roomPlayers || []).some(function (player) { return player.id === id; });
  }
  // The first reviewed row whose room has several players and none chosen yet.
  function roomPlayerMissing() {
    return phase === "review" && plan.rows.find(function (row) {
      return row.roomPlayers && row.roomPlayers.length > 1 && !offered(row, roomPlayers[row.id]);
    });
  }
  // Start migration stays available; choosing it without a Room Player says
  // which one is missing beside its picker.
  function askRoomPlayer(row) {
    var choice = roomPlayerPickers[row.id];
    choice.note.textContent = "Choose the Room Player for " + row.name + ", then choose Start migration.";
    choice.picker.setAttribute("aria-invalid", "true");
    choice.picker.focus();
  }

  function changed() {
    next.disabled = (phase === "list" && !selection.size)
      || ((phase === "review" || phase === "cleanup-confirm") && !backup.checked);
    next.setAttribute("aria-disabled", pending ? "true" : "false");
    refresh.setAttribute("aria-disabled", pending ? "true" : "false");
  }

  // Matches what refresh.onclick does: rescan the list, or reread the status.
  function refreshLabel() {
    return phase === "list" || phase === "waiting" ? "Refresh list" : "Refresh status";
  }

  function requestFailed(action, message) {
    if (action === "availability" && phase === "loading") {
      panel.hidden = false;
      summary.textContent = "Couldn’t check for older Home Assistant drivers. Check the connection, then choose Retry migration check.";
      button(refresh, true, "Retry migration check");
    } else {
      summary.textContent = message;
      if (action === "review_removal") backup.checked = false;
      button(refresh, true, refreshLabel());
    }
  }

  function startsMigration(action) {
    return action === "start" || action === "resume";
  }

  function request(action, params, answer, retried) {
    if (pending) return;
    var payload = params || {};
    var id = prefix + (++sequence);
    var startingMigration = startsMigration(action);
    payload.action = action;
    payload.request = id;
    pending = { id: id, action: action, answer: answer, token: payload.token,
      payload: payload, retried: retried, timer: setTimeout(function () {
      if (!pending || pending.id !== id) return;
      if ((action === "availability" || action === "status") && !retried) {
        retryRead();
      } else {
        pending = null;
        if (startingMigration) {
          read(true, false, payload.token);
        } else {
          requestFailed(action, (action === "status" ? "Couldn’t confirm migration status." : "The Coordinator did not reply.")
            + " Check the connection, then choose " + refreshLabel() + ".");
        }
      }
      changed();
    }, startingMigration ? 60000 : action === "availability" && !retried ? 5000 : statusWait) };
    if (startingMigration) {
      summary.textContent = "Checking the project and Home Assistant connection…";
    }
    changed();
    Kit.sendCommand("HA_SWITCH_UPGRADE", payload);
  }

  function retryRead() {
    var task = pending;
    clearTimeout(task.timer);
    pending = null;
    request(task.action, Object.assign({}, task.payload), task.answer, true);
  }

  function receive(data) {
    if (!pending || pending.id !== data.request) return;
    if (pending.action === "status" && pending.token && !data.error
        && (!data.saved || pending.token !== data.token)) return;
    finishRequest(data);
  }

  function finishRequest(data) {
    var task = pending;
    if (data.error && task.action === "availability" && !task.retried) {
      retryRead();
      return;
    }
    clearTimeout(task.timer);
    pending = null;
    if (data.error) {
      requestFailed(task.action, data.error);
    } else {
      task.answer(data.running && task.progress && task.progress.token === data.token ? task.progress : data);
      if (data.running && task.completedBeforeReply) read(true, false, data.token);
    }
    changed();
  }

  function showLoad(item, target) {
    var detail = document.createElement("p");
    var label = document.createElement("strong");
    label.textContent = target.name || target.entity;
    detail.appendChild(label);
    if (target.area) detail.appendChild(document.createTextNode(" · Home Assistant area " + target.area));
    if (target.name) {
      var identity = document.createElement("span");
      identity.className = "setup-detail upgrade-load-id";
      identity.textContent = target.entity;
      detail.appendChild(identity);
    }
    item.appendChild(detail);
  }

  function showConnections(item, row) {
    var heading = document.createElement("p");
    heading.className = "setup-detail";
    heading.textContent = "Control4 connections";
    item.appendChild(heading);
    if (!row.connections || !row.connections.length) {
      var status = document.createElement("p");
      status.className = "setup-detail";
      status.textContent = row.connectionsVerified ? "No other connections found." : "Check the connections in Composer.";
      item.appendChild(status);
      return;
    }
    var links = document.createElement("ul");
    links.className = "upgrade-worklist";
    row.connections.forEach(function (link) {
      var line = document.createElement("li");
      line.textContent = link.role + " → " + link.target + (link.transfer ? "" : " · Check in Composer");
      links.appendChild(line);
    });
    item.appendChild(links);
  }

  // The room's apps: once the migration connected them, the apps to test;
  // before that, only the Universal Minidrivers still to add in Composer, each
  // once on the page: the migration copies one into every room that needs it.
  // The old mini-apps' names appear only where the page lists what to delete.
  function miniAppList(item, row, view) {
    var apps = row.miniApps, lines, heading;
    if (apps.some(function (app) { return app.test || app.unconnected; })) {
      var problems = apps.some(function (app) { return app.unconnected; });
      heading = problems ? "Apps" : "Apps to test";
      lines = apps.map(function (app) { return app.unconnected ? app.app + ": " + app.replacement : app.test; });
    } else {
      var missing = apps.filter(function (app) { return app.missing; });
      if (!missing.length) {
        item.appendChild(detailLine((apps.length === 1 ? "Its app has" : "All " + apps.length + " of its apps have")
          + " a Control4 Universal Minidriver, which Quick Setup connects to HA Media Apps in " + row.room + "."));
        return;
      }
      lines = missing.map(function (app) { return app.replacement; }).filter(function (label) {
        var first = !view.askedApps.has(label);
        view.askedApps.add(label);
        return first;
      });
      if (!lines.length) {
        item.appendChild(detailLine("Waiting for the Universal Minidrivers listed above."));
        return;
      }
      heading = "Add in Composer, in any room";
    }
    item.appendChild(detailLine(heading));
    var list = document.createElement("ul");
    list.className = "upgrade-worklist";
    lines.forEach(function (text) {
      var line = document.createElement("li");
      line.appendChild(document.createTextNode(text));
      list.appendChild(line);
    });
    item.appendChild(list);
  }

  function detailLine(text, tag) {
    var line = document.createElement(tag || "p");
    line.className = "setup-detail";
    line.textContent = text;
    return line;
  }
  function worklist(tag, entries, text) {
    var items = document.createElement(tag);
    items.className = "upgrade-worklist";
    entries.forEach(function (entry) {
      var item = document.createElement("li");
      item.textContent = text(entry);
      items.appendChild(item);
    });
    return items;
  }
  function eventLabel(entry) {
    return entry.location + (entry.event ? " · " + entry.event : " · Event " + entry.eventId);
  }

  // A migrated row in a mixed result whose testing is already confirmed.
  function completedRow(item, row) {
    item.className = "upgrade-complete";
    var completed = document.createElement("strong");
    completed.textContent = driverLabel(row.name, row.room);
    item.appendChild(completed);
    item.appendChild(document.createTextNode(" · Testing confirmed"));
  }

  function selectBox(label, row, view) {
    var checkbox = document.createElement("input");
    checkbox.type = "checkbox";
    checkbox.checked = selection.has(row.id);
    checkbox.onchange = function () {
      if (checkbox.checked) selection.add(row.id);
      else selection.delete(row.id);
      renderList(false);
    };
    if (String(row.id) === view.focusId) view.restore = checkbox;
    label.appendChild(checkbox);
  }

  // What to change in Composer for a row whose replacement waits for review.
  function reviewTargets(body, row) {
    if (row.details && row.details.length) {
      body.appendChild(detailLine(row.details.some(function (entry) { return entry.moveTimer; })
        ? "In Composer Programming, follow the steps below for the light events and the timer event."
        : row.details.some(function (entry) { return entry.action; })
        ? "In Device Actions, select " + driverLabel(row.replacement, row.room)
          + ". Keep the other actions in each script."
        : "Move the listed programming to " + driverLabel(row.replacement, row.room) + "."));
    }
    if (row.unresolvedConnections) {
      body.appendChild(detailLine("In Composer Connections, check the marked links for "
        + driverLabel(row.replacement, row.room) + "."));
    }
    if (row.oldDriver) {
      body.appendChild(detailLine(driverLabel(row.oldDriver, row.room) + " still " + row.verb + " the " + row.noun + "."));
    }
  }

  function rowBody(row, testRow, connectionReview) {
    var body = document.createElement("span"), name = document.createElement("strong");
    name.textContent = driverLabel(row.name, row.room);
    body.appendChild(name);
    if (row.state === "review" && row.replacement) reviewTargets(body, row);
    if (row.device) {
      body.appendChild(detailLine(phase === "review" && row.reviewedLoad && row.reviewedLoad.previous
        ? "Currently controls " + row.reviewedLoad.previous
        : "Controls " + row.device, "span"));
    }
    if (testRow) body.appendChild(detailLine(row.test));
    var namedConnectionReview = connectionReview && row.programming === "none" && row.replacement && row.oldDriver;
    if (row.message && !namedConnectionReview) {
      body.appendChild(detailLine(phase === "review" && row.unresolvedConnections
        ? "Resolve the connections marked below. The original stays connected."
        : row.message));
    }
    if (phase === "review" && programmingNotes[row.programming]) {
      body.appendChild(detailLine(programmingNotes[row.programming]));
    }
    return body;
  }

  // The player rooms use for the apps: the only one, or the installer's pick
  // when the room has several players with their video connected.
  function roomPlayerChoice(item, row) {
    var players = row.roomPlayers;
    if (players.length < 2) {
      var line = detailLine(players.length
        ? "Room Player on HA Media Apps · " + players[0].name
        : row.ownsRoom
          ? "Room Player on HA Media Apps · none. The new Media Player is " + row.room + "'s player."
          : "Room Player on HA Media Apps · none. The apps use the new Media Player because "
            + row.room + " has no other player connected to a display.");
      line.className += " upgrade-room-player";
      item.appendChild(line);
      return;
    }
    var field = document.createElement("label");
    field.className = "setup-detail upgrade-room-player";
    field.textContent = "Room Player on HA Media Apps ";
    var picker = document.createElement("select");
    picker.required = true;
    picker.setAttribute("aria-label", "Room Player on HA Media Apps for " + row.name);
    var prompt = document.createElement("option");
    prompt.value = "";
    prompt.disabled = true;
    prompt.textContent = "Choose the player this room watches";
    picker.appendChild(prompt);
    players.forEach(function (player) {
      var option = document.createElement("option");
      option.value = String(player.id);
      option.textContent = player.name;
      picker.appendChild(option);
    });
    var note = detailLine("");
    note.className += " upgrade-room-player-note";
    note.id = prefix + "room-player-" + row.id;
    note.setAttribute("role", "status");
    picker.setAttribute("aria-describedby", note.id);
    picker.value = offered(row, roomPlayers[row.id]) ? String(roomPlayers[row.id]) : "";
    picker.setAttribute("aria-invalid", "false");
    picker.onchange = function () {
      roomPlayers[row.id] = Number(picker.value);
      picker.setAttribute("aria-invalid", "false");
      note.textContent = "";
    };
    roomPlayerPickers[row.id] = { picker: picker, note: note };
    field.appendChild(picker);
    item.appendChild(field);
    item.appendChild(note);
  }

  // The Home Assistant load and settings a reviewed row will move to.
  function reviewedLoad(item, row) {
    item.appendChild(detailLine(row.reviewedLoad.previous
      ? "The new driver will control the same device through this Home Assistant light."
      : "Home Assistant load to transfer"));
    showLoad(item, row.reviewedLoad);
    if (row.settings) {
      [["Original settings", row.settings.original], ["Settings on the new driver", row.settings.replacement]]
        .forEach(function (entry) {
          item.appendChild(detailLine(entry[0] + " · " + settingsText(entry[1], row.family === "light")));
        });
    } else if (row.lightType) {
      item.appendChild(detailLine("Light type · " + row.lightType));
    }
  }

  function lightingList(item, row, testRow) {
    var previewLighting = phase === "review";
    var lighting = document.createElement(previewLighting ? "details" : "div");
    var lightingTitle = document.createElement(previewLighting ? "summary" : "p");
    lightingTitle.textContent = testRow ? "Lighting to test" : "Lighting scenes and load groups (" + row.lighting.length + ")";
    lighting.appendChild(lightingTitle);
    if (previewLighting && row.automaticScenes) {
      lighting.appendChild(detailLine("Quick Setup will verify the saved settings as it moves the light in these scenes. It will show you any Composer edits to make. If the move stops partway through, restore the project backup."));
    }
    lighting.appendChild(worklist("ul", row.lighting, function (reference) {
      return testRow && reference.kind === "scenes"
        ? "In Agents → Advanced Lighting, select “" + reference.name + "”, click Activate Scene and verify the new light responds."
        : (reference.kind === "scenes" ? "Advanced Lighting · " : "Load group · ") + reference.name;
    }));
    item.appendChild(lighting);
  }

  function programTests(item, row) {
    var events = row.testEvents || [];
    item.appendChild(detailLine(events.length ? "In Programming → Device Events, select each event below. Click Execute in the Script pane and verify the new driver responds."
      : "Run the programming you changed and verify the new driver responds."));
    if (events.length) item.appendChild(worklist("ul", events, eventLabel));
  }

  function programmingChanges(item, row, view) {
    var references = document.createElement("ol");
    references.className = "upgrade-worklist";
    row.details.forEach(function (entry) {
      var ref = document.createElement("li");
      var event = document.createElement("strong");
      event.textContent = eventLabel(entry);
      ref.appendChild(event);
      var instruction = document.createElement("p");
      instruction.textContent = entry.instruction;
      ref.appendChild(instruction);
      references.appendChild(ref);
    });
    if (phase === "review") {
      var details = document.createElement("details"), expand = document.createElement("summary");
      details.dataset.id = row.id;
      details.open = view.open.has(String(row.id));
      expand.textContent = "See programming changes";
      details.appendChild(expand);
      details.appendChild(references);
      if (String(row.id) === view.focusId) view.restore = expand;
      item.appendChild(details);
      return;
    }
    item.appendChild(references);
  }

  // One row of the list. view holds what every row shares: selectable,
  // mixed, open (expanded rows), focusId, and restore (the control to refocus).
  function renderRow(row, view) {
    var item = document.createElement("li");
    item.dataset.row = row.id;
    if (view.mixed && row.state === "upgraded" && row.tested && row.referencesReviewed) {
      completedRow(item, row);
      return item;
    }
    var selectable = view.selectable && row.state === "ready";
    var label = document.createElement(selectable ? "label" : "div");
    label.className = "upgrade-row";
    if (selectable) selectBox(label, row, view);
    var testRow = phase === "result" && row.state === "upgraded" && !row.tested;
    var connectionReview = row.state === "review" && row.unresolvedConnections;
    label.appendChild(rowBody(row, testRow, connectionReview));
    item.appendChild(label);
    if (phase === "review") {
      if (row.reviewedLoad) reviewedLoad(item, row);
      if (row.roomPlayers) roomPlayerChoice(item, row);
    }
    if (row.lighting && row.lighting.length && (phase === "review" || row.state === "review" || testRow)) {
      lightingList(item, row, testRow);
    }
    if (testRow && row.hadProgramming) programTests(item, row);
    if (phase === "review" || connectionReview || row.family && row.state === "review") {
      showConnections(item, row);
    }
    if (row.miniApps && row.miniApps.length) miniAppList(item, row, view);
    if ((row.state === "review" || phase === "review") && row.details && row.details.length) {
      programmingChanges(item, row, view);
    }
    return item;
  }

  function display(heading, message, rows, selectable, focus) {
    var title = el("heading");
    // Only the removal review offers it, after it displays its rows.
    button(remove, false);
    if (title.textContent !== heading) title.textContent = heading;
    if (summary.textContent !== message) summary.textContent = message;
    var readyForTesting = phase === "result" && rows.length && rows.every(function (row) { return row.state === "upgraded"; });
    next.classList.toggle("btn-primary", !readyForTesting);
    next.classList.toggle("btn-outline", !!readyForTesting);
    cleanup.classList.toggle("btn-primary", !!readyForTesting);
    cleanup.classList.toggle("btn-outline", !readyForTesting);
    guide.hidden = !rows.some(function (row) {
      return row.state === "review" && (row.details && row.details.length || row.programming === "check");
    });
    if (guide.hidden) guide.open = false;
    el("guide-timing").textContent = "Select the staged driver when moving actions. Test the edited programs after migration finishes.";
    var active = document.activeElement;
    var focusInside = panel.contains(active);
    var focusRow = active && active.closest("[data-row]");
    var view = {
      selectable: selectable,
      mixed: phase === "result" && rows.some(function (row) { return row.state === "review"; }),
      open: new Set(Array.from(list.querySelectorAll("details[open]")).map(function (item) { return item.dataset.id; })),
      focusId: focusRow && focusRow.dataset.row,
      // Universal Minidrivers already asked for: one copy serves every room.
      askedApps: new Set(),
    };
    list.textContent = "";
    if (view.mixed) {
      rows = rows.filter(function (row) { return row.state === "upgraded"; })
        .concat(rows.filter(function (row) { return row.state !== "upgraded"; }));
    }
    (rows || []).forEach(function (row) { list.appendChild(renderRow(row, view)); });
    if (focus && (focusInside || active === document.body)) title.focus();
    else if (view.restore) view.restore.focus({preventScroll: true});
  }

  function renderList(focus) {
    phase = "list";
    el("backup-label").hidden = true;
    var count = selection.size;
    display("Migrate older drivers",
      "These older Control4 drivers need replacements to work with the current suite. The new drivers keep the original names and rooms.",
      cached, true, focus);
    button(back, results.length > 0, "Back to migration results");
    button(cleanup, false);
    button(refresh, true, "Refresh list");
    button(next, cached.some(function (row) { return row.state === "ready"; }),
      count ? "Review " + count + (count === 1 ? " driver" : " drivers") : "Review drivers");
    changed();
  }

  function hide() {
    var focused = panel.contains(document.activeElement);
    panel.hidden = true;
    phase = "loading";
    if (focused) document.getElementById("add-title").focus();
  }

  function scan(focus, refreshCatalog) {
    if (pending) return;
    clearTimeout(readinessTimer);
    connectedDuringScan = false;
    if (refreshCatalog) summary.textContent = "Checking for older Home Assistant drivers…";
    request("scan", { refresh: refreshCatalog === true }, function (data) {
      if (data.waiting === "home_assistant" || data.waiting === "driver_versions") {
        if (data.waiting === "home_assistant" && connectedDuringScan) {
          scan(focus, refreshCatalog);
          return;
        }
        phase = "waiting";
        var versions = data.waiting === "driver_versions";
        var delay = versions && readinessDelays[readinessChecks];
        display("Migrate older drivers",
          versions ? (delay ? "Waiting for the installed drivers to report matching versions…"
              : "Check that the Home Assistant drivers are on the same version, then refresh this list.")
            : "Waiting for Home Assistant to connect…",
          cached.map(function (row) { return { id: row.id, name: row.name, room: row.room }; }), false, false);
        button(back, results.length > 0, "Back to migration results");
        button(cleanup, false);
        button(next, false);
        button(refresh, true, "Refresh list");
        if (delay) {
          readinessChecks += 1;
          readinessTimer = setTimeout(function () {
            if (phase === "waiting") scan(false, refreshCatalog);
          }, delay);
        }
        return;
      }
      readinessChecks = 0;
      cached = data.rows || [];
      if (!cached.length) {
        if (data.pending) read(focus, true);
        else hide();
        return;
      }
      selection.clear();
      cached.filter(function (row) { return row.state === "ready"; }).slice(0, 16).forEach(function (row) {
        selection.add(row.id);
      });
      renderList(focus);
    });
  }

  function renderReview(data) {
    phase = "review";
    plan = data;
    // Choices made before going back stay while their player is still offered.
    var kept = {};
    data.rows.forEach(function (row) {
      if (offered(row, roomPlayers[row.id])) kept[row.id] = roomPlayers[row.id];
    });
    roomPlayers = kept;
    roomPlayerPickers = {};
    backup.checked = false;
    el("confirmation").textContent = "I saved a backup of this Control4 project.";
    el("backup-label").hidden = false;
    var start = (data.rows.some(function (row) { return row.roomPlayers && row.roomPlayers.length > 1; })
      ? "Choose each Room Player, save a project backup and check the box below,"
      : "Save a project backup and check the box below,") + " then choose Start migration.";
    display("Review migration",
      data.rows.some(function (row) { return row.settings; })
        ? start + " Starting approves the Home Assistant loads and settings shown below."
        : data.rows.some(function (row) { return row.reviewedLoad; })
        ? start + " Starting approves the Home Assistant loads shown below." : "Review the drivers below. " + start,
      data.rows, false, true);
    button(back, true, "Back to driver list");
    button(cleanup, false);
    button(refresh, false);
    button(next, true, "Start migration");
  }

  function startMigration() {
    if (phase !== "review" || pending || !backup.checked) return;
    request("start", { token: plan.token, backup: true, roomPlayers: roomPlayers }, function (data) { renderStatus(data, true); });
  }

  function confirmStart() {
    var coordinators = new Set();
    plan.rows.forEach(function (row) {
      (row.connections || []).forEach(function (link) {
        if (link.role === "Home Assistant connection" && link.target) coordinators.add(link.target);
      });
    });
    var coordinator = coordinators.size === 1 ? Array.from(coordinators)[0] : "the Coordinator you started from";
    var message = "Composer may open the new driver’s Device Setup. In System Design, reselect "
      + coordinator + " and open Quick Setup to continue.";
    if (typeof startDialog.showModal !== "function") {
      if (window.confirm(message)) startMigration();
      return;
    }
    el("start-message").textContent = message;
    startDialog.returnValue = "";
    startDialog.showModal();
  }

  // A saved migration that must be restored or rechecked before anything else.
  function showHold(heading, message, rows, focus, nextLabel) {
    display(heading, message, rows, false, focus);
    el("backup-label").hidden = true;
    button(back, false);
    button(refresh, true, "Refresh status");
    button(cleanup, false);
    button(next, !!nextLabel, nextLabel);
    if (nextLabel) next.dataset.command = "resume";
    changed();
  }

  function showRunning(data, rows, focus) {
    display("Migrating drivers", data.progress || "Checking the project and Home Assistant connection…", rows.map(function (row) {
      return { id: row.id, name: row.name, room: row.room, device: row.device };
    }), false, focus);
    el("backup-label").hidden = true;
    button(back, false);
    button(cleanup, false);
    button(next, false);
    button(refresh, true, "Refresh status");
    if (!pending) {
      migrationStatusTimer = setTimeout(function () { read(false, false, data.token); }, statusWait);
    }
    changed();
  }

  // Shows the saved migration's restore or recheck step, if it has one.
  function showSavedHold(data, rows, focus) {
    var recovery = rows.filter(function (row) { return row.state === "recovery"; });
    var releaseRecheck = rows.filter(function (row) { return row.state === "release_recheck"; });
    if (recovery.length) {
      showHold("Restore the project backup", "After restoring the backup, choose Refresh status.", recovery, focus);
    } else if (releaseRecheck.length) {
      showHold("Check the saved migration", "Quick Setup will check the original drivers, their replacements, and the saved lighting scenes. Then you can review what to do next.",
        releaseRecheck, focus, "Check saved migration");
    } else if (data.interruptedCutover) {
      showHold("Migration was interrupted",
        "The drivers were updated before migration finished. Restore the original connections before trying again.",
        rows.filter(function (row) { return row.state === "cutover"; }).map(function (row) {
          return { id: row.id, name: row.name, room: row.room,
            message: row.replacement ? "Staged replacement · " + driverLabel(row.replacement, row.room) : "" };
        }), focus, "Restore original connections");
    } else {
      return false;
    }
    return true;
  }

  // The result's next step, in priority order: the first state that holds
  // gives the heading. Summaries follow their own order below.
  var resultHeadings = [
    ["needsNames", "Finish naming the new drivers"],
    ["apps", "Add the missing apps"],
    ["programming", "Update programming"],
    ["lighting", "Update lighting scenes"],
    ["connections", "Fix the marked connections"],
    ["attention", "Driver setup needs attention"],
    ["allTested", "Ready to remove the old drivers"],
    ["allUpgraded", "Test the new drivers"],
  ];
  var resultSummaries = [
    ["needsNames", function () { return "Choose Finish naming drivers to give the new drivers their original names."; }],
    ["allTested", function (s) {
      return (s.noOtherDrivers ? "No other older Home Assistant drivers were found. " : "")
        + "Testing is confirmed. Choose Show old drivers to remove to see which ones you can delete in Composer.";
    }],
    ["allUpgraded", function (s) {
      return (s.noOtherDrivers ? "No other older Home Assistant drivers were found. " : "")
        + "In Composer’s System Design, double-click each new driver to test its controls. Follow any scene and programming checks below."
        + (s.confirmingTests ? " Then choose Confirm testing to record your checks before removal." : "")
        + (!s.noOtherDrivers ? " To see other drivers you can migrate, choose Review more drivers." : "");
    }],
    ["apps", function () { return "Add each Universal Minidriver listed below in Composer, then choose Check Composer changes."; }],
    ["programming", function () { return "Complete the Composer changes below, then choose Check Composer changes. The original drivers stay connected while you work."; }],
    ["lighting", function () { return "Make the listed lighting changes in Composer, then choose Check Composer changes. The original drivers stay connected while you work."; }],
    ["connections", function (s) {
      return "Fix the marked connections in Composer, then choose Check connections."
        + (s.confirmingTests ? " Follow the tests below for drivers that are ready." : "");
    }],
    ["attention", function (s) {
      return "Check the devices with setup issues below, then choose Retry driver setup."
        + (s.confirmingTests ? " You can test the drivers that are ready." : "");
    }],
  ];
  function firstMatch(table, states) {
    for (var index = 0; index < table.length; index++) {
      if (states[table[index][0]]) return table[index][1];
    }
  }

  function resultStates(data, rows, noOtherDrivers) {
    function any(test) { return rows.some(test); }
    var count = rows.filter(function (row) { return row.state === "upgraded"; }).length;
    var tested = rows.length > 0 && rows.every(function (row) { return row.tested && row.referencesReviewed; });
    return {
      count: count,
      needsNames: data.needsNames,
      noOtherDrivers: noOtherDrivers,
      apps: any(function (row) { return row.state === "review" && waitsForApp(row); }),
      programming: any(function (row) {
        return row.state === "review" && (row.details && row.details.length || row.programming === "check" || waitsForApp(row));
      }),
      connections: any(function (row) { return row.state === "review" && row.unresolvedConnections; }),
      lighting: any(function (row) { return row.state === "review" && row.lightingReview; }),
      attention: any(function (row) { return row.state === "attention"; }),
      tested: tested,
      allUpgraded: count === rows.length,
      allTested: count === rows.length && tested,
      confirmingTests: any(function (row) {
        return row.state === "upgraded" && row.oldDriver && (!row.tested || !row.referencesReviewed);
      }),
      canResume: any(function (row) {
        return ["review", "attention", "pending", "adding", "prepared", "cutover"].indexOf(row.state) >= 0;
      }),
    };
  }

  function renderStatus(data, focus, noOtherDrivers) {
    clearTimeout(migrationStatusTimer);
    if (!data.saved) {
      scan(focus);
      return;
    }
    phase = "result";
    var rows = data.rows || [];
    var wasRunning = migrationRunning;
    results = rows;
    resultToken = data.token;
    removalScope = data.removalScope;
    migrationRunning = data.running === true;
    if (migrationRunning) {
      showRunning(data, rows, focus);
      return;
    }
    focus = focus || wasRunning;
    if (showSavedHold(data, rows, focus)) return;
    var s = resultStates(data, rows, noOtherDrivers);
    el("backup-label").hidden = true;
    var heading = firstMatch(resultHeadings, s) || "Continue migration";
    var nextTaskAppeared = !s.programming && s.allUpgraded && !s.tested
      && el("heading").textContent !== heading;
    var summaryText = firstMatch(resultSummaries, s);
    var message = summaryText ? summaryText(s) : "Follow the next step for each driver below.";
    display(heading, message, rows, false, focus || nextTaskAppeared);
    button(back, false);
    button(refresh, true, "Refresh status");
    button(cleanup, !s.programming && data.canReviewRemoval,
      s.confirmingTests ? (s.count < rows.length ? "Confirm tests for ready drivers" : "Confirm testing") : "Show old drivers to remove");
    button(next, (data.needsNames || (s.allUpgraded && !noOtherDrivers) || s.canResume),
      data.needsNames ? "Finish naming drivers" : s.allUpgraded ? "Review more drivers"
        : s.programming || s.lighting ? "Check Composer changes" : s.connections ? "Check connections"
        : s.attention ? "Retry driver setup" : "Continue migration");
    next.dataset.command = data.needsNames ? "finish_names" : s.allUpgraded ? "scan" : "resume";
    changed();
  }

  function read(focus, noOtherDrivers, token) {
    if (pending) return;
    clearTimeout(migrationStatusTimer);
    request("status", { token: token }, function (data) { renderStatus(data, focus, noOtherDrivers); });
  }

  function checkAvailability(focus) {
    if (!pending && phase === "loading" && !panel.hidden) {
      summary.textContent = "Checking for older Home Assistant drivers…";
    }
    request("availability", { includeStatus: true }, function (data) {
      if (!data.pending && !data.count) {
        hide();
        return;
      }
      if (panel.hidden) {
        display("Migrate older drivers", "Checking this project for older Home Assistant drivers…", [], false, false);
        [next, back, refresh, cleanup, el("backup-label")].forEach(function (element) { button(element, false); });
      }
      panel.hidden = false;
      if (data.status && data.status.saved) renderStatus(data.status, focus);
      else if (data.pending) read(focus);
      else scan(focus);
    });
  }

  function checkRemoval(outcomes) {
    var params = { tested: backup.checked, referencesReviewed: backup.checked, scope: removalScope };
    if (outcomes) params.removalResults = outcomes;
    var refused = new Set((outcomes || []).filter(function (entry) { return entry.outcome !== "Deleted"; })
      .map(function (entry) { return entry.id; }));
    request("review_removal", params, function (data) {
      var rows = data.rows || [];
      rows.forEach(function (row) {
        if (refused.has(row.id) && row.state !== "removed") row.message = REFUSED;
      });
      removalRows = rows;
      var removed = rows.length && rows.every(function (row) { return row.state === "removed"; });
      var ready = rows.some(function (row) { return row.state === "ready"; });
      // The migration is done and cleared: nothing leads back to its results.
      if (data.done) {
        results = [];
        resultToken = removalScope = undefined;
      }
      phase = removed ? "cleanup-done" : "cleanup";
      el("backup-label").hidden = true;
      var removable = !removed && canRemove(rows);
      display(removed ? "Old drivers removed" : "Remove old Control4 drivers",
        removed ? "Control4 confirms the old drivers were removed."
          : removable ? "Choose Remove old drivers to remove the drivers marked ready. You can also delete them in the Composer project tree, then choose Check removal."
          : ready ? "In the Composer project tree, right-click each driver marked ready to remove and choose Delete. Then choose Check removal."
          : "Resolve the check shown under each old driver, then choose Check removal.",
        rows, false, true);
      button(back, !removed, "Back to migration results");
      button(refresh, false);
      button(cleanup, false);
      button(remove, removable);
      next.classList.toggle("btn-primary", !removable);
      next.classList.toggle("btn-outline", removable);
      button(next, true, removed ? "Done" : "Check removal");
    });
  }

  remove.onclick = function () {
    if (pending) return;
    var items = el("remove-list");
    items.textContent = "";
    removalRows.filter(function (row) { return row.state === "ready"; }).forEach(function (row) {
      var item = document.createElement("li");
      item.textContent = driverLabel(row.name, row.room);
      items.appendChild(item);
    });
    removeDialog.returnValue = "";
    removeDialog.showModal();
  };
  removeDialog.addEventListener("close", function () {
    if (removeDialog.returnValue === "remove") removeOldDrivers();
    else remove.focus();
  });

  // Removes the ready drivers one at a time. The Coordinator checks each again
  // just before; the page removes a driver only when that check answers ready
  // for the same driver. Check removal then confirms what is gone.
  function removeOldDrivers() {
    var queue = removalRows.filter(function (row) { return row.state === "ready"; });
    var outcomes = [];
    phase = "removing";
    [back, refresh, cleanup, remove, next].forEach(function (element) { button(element, false); });
    function show() {
      display("Removing old drivers", "Quick Setup checks each old driver again, then removes it.", removalRows, false, false);
    }
    function step() {
      var row = queue.shift();
      if (!row) {
        phase = "cleanup";
        checkRemoval(outcomes);
        return;
      }
      row.message = "Removing…";
      show();
      request("prepare_removal", { id: row.id, scope: removalScope }, function (answer) {
        if (!answer.ready || answer.id !== row.id) {
          row.state = answer.state || "blocked";
          row.message = answer.message || "Keep this driver until its replacement and project details are verified.";
          step();
          return;
        }
        removeItem(row.id).then(function (outcome) {
          outcomes.push({ id: row.id, outcome: outcome });
          step();
        }, function (failure) {
          outcomes.push({ id: row.id, outcome: failure.kind });
          if (failure.status === 401 || failure.status === 403) {
            // The session can't remove devices: every later removal would be refused too.
            removalRefused = true;
            queue = [];
          }
          step();
        });
      });
    }
    step();
  }
  cleanup.onclick = function () {
    backup.checked = false;
    var completed = results.filter(function (row) { return row.state === "upgraded" && row.oldDriver; });
    var untested = completed.filter(function (row) { return !row.tested || !row.referencesReviewed; });
    if (!untested.length) {
      checkRemoval();
      return;
    }
    phase = "cleanup-confirm";
    completed = untested;
    var edited = completed.some(function (row) { return row.hadProgramming; });
    var lighting = completed.some(function (row) { return row.lighting && row.lighting.length; });
    el("confirmation").textContent = "I tested the controls I use on each new driver."
      + (edited ? " I also ran the programming I changed and verified it worked." : "")
      + (lighting ? " I tested the affected lighting scenes and load groups." : "")
      + " I checked that no scenes, agent settings or programming still use the old drivers.";
    el("backup-label").hidden = false;
    display("Confirm testing before removal",
      "Use the checkbox after testing and checking the old drivers’ references. Then choose Show old drivers to remove to see which ones are ready to delete in Composer.",
      completed.map(function (row) {
        return { id: row.id, name: row.replacement || row.name, room: row.room,
          message: "Old driver to check · " + driverLabel(row.oldDriver, row.room) };
      }), false, true);
    button(back, true, "Back to migration results");
    button(refresh, false);
    button(cleanup, false);
    button(next, true, "Show old drivers to remove");
    changed();
  };
  refresh.onclick = function () {
    if (phase === "list" || phase === "waiting") {
      readinessChecks = 0;
      scan(true, true);
    }
    else if (migrationRunning) read(true, false, resultToken);
    else checkAvailability(true);
  };
  back.onclick = function () {
    if (phase === "list" || phase === "waiting" || phase === "cleanup-confirm" || phase === "cleanup") read(true);
    else renderList(true);
  };
  backup.onchange = changed;
  startDialog.addEventListener("close", function () {
    if (startDialog.returnValue === "start") startMigration();
    if (!migrationRunning) next.focus();
  });
  next.onclick = function () {
    if (pending) return;
    if (phase === "list") {
      request("review", { selected: Array.from(selection) }, renderReview);
    } else if (phase === "review") {
      var missing = roomPlayerMissing();
      if (missing) askRoomPlayer(missing);
      else confirmStart();
    } else if (phase === "cleanup-confirm" || phase === "cleanup") {
      checkRemoval();
    } else if (phase === "cleanup-done") {
      checkAvailability(true);
    } else if (next.dataset.command === "scan") {
      scan(true);
    } else {
      var params = next.dataset.command === "resume" ? { token: resultToken } : {};
      request(next.dataset.command, params, function (data) {
        renderStatus(data, true);
      });
    }
  };
  Kit.listen("HA_SWITCH_UPGRADE_REPLY", receive);
  Kit.listen("HA_ADD_CONNECTED", function () {
    if (pending && pending.action === "scan") connectedDuringScan = true;
    else if (phase === "waiting" && !pending) scan(false);
  });
  Kit.listen("HA_SWITCH_UPGRADE_PROGRESS", function (data) {
    if (!data.saved || !data.token) return;
    if (pending) {
      if (startsMigration(pending.action) && pending.token === data.token) {
        if (data.running) {
          var firstProgress = !pending.progress;
          pending.completedBeforeReply = false;
          pending.progress = data;
          if (firstProgress) renderStatus(data, true);
          else if (data.progress) summary.textContent = data.progress;
        } else if (pending.progress) {
          finishRequest(data);
        } else {
          // A release recheck can save a non-running snapshot before starting the run.
          pending.completedBeforeReply = true;
        }
      } else if (pending.action === "status" && migrationRunning && data.token === resultToken
          && (!pending.token || pending.token === data.token) && !data.running) {
        finishRequest(data);
      } else if ((pending.action === "availability" || pending.action === "status") && !pending.token && !pending.retried
          && phase === "loading" && !data.running && openingRecheckToken !== data.token) {
        retryRead();
      }
    } else if (phase === "result" && data.token === resultToken && (!data.running || migrationRunning)) {
      renderStatus(data, false);
    } else if (phase === "loading" && !panel.hidden && !data.running && openingRecheckToken !== data.token) {
      openingRecheckToken = data.token;
      checkAvailability(false);
    }
  });
  return { connect: function () { checkAvailability(false); } };
})();
