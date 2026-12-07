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

  function requestFailed(action, message, errorTarget) {
    if (errorTarget) {
      errorTarget.textContent = message;
      if (errorTarget.parentElement.contains(document.activeElement)) {
        errorTarget.scrollIntoView({ block: "nearest" });
      }
    } else if (action === "availability" && phase === "loading") {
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

  function request(action, params, answer, errorTarget, retried) {
    if (pending) return;
    var payload = params || {};
    var id = prefix + (++sequence);
    var startingMigration = startsMigration(action);
    payload.action = action;
    payload.request = id;
    if (errorTarget) errorTarget.textContent = "";
    pending = { id: id, action: action, answer: answer, errorTarget: errorTarget, token: payload.token,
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
            + " Check the connection, then choose " + refreshLabel() + ".", errorTarget);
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
    request(task.action, Object.assign({}, task.payload), task.answer, task.errorTarget, true);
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
      requestFailed(task.action, data.error, task.errorTarget);
    } else {
      task.answer(data.running && task.progress && task.progress.token === data.token ? task.progress : data);
      if (data.running && task.completedBeforeReply) read(true, false, data.token);
    }
    changed();
  }

  function inlineStatus(container) {
    var status = document.createElement("p");
    status.className = "setup-detail upgrade-step-status";
    status.setAttribute("role", "status");
    container.appendChild(status);
    return status;
  }

  function manualSteps(item, row) {
    var device = row.selectedDevice ? "“" + row.selectedDevice + "”" : "the original Home Assistant device";
    if (row.copiedSettings) {
      var copied = document.createElement("p");
      copied.textContent = "Copied Button behavior (" + row.buttonBehavior + ")"
        + (row.ledBehavior ? " and LED Behavior (" + row.ledBehavior + ")" : "") + ".";
      item.appendChild(copied);
    }
    if (row.unresolvedConnections) {
      var recheck = document.createElement("button");
      recheck.type = "button";
      recheck.className = "btn btn-outline";
      recheck.textContent = "Check connections";
      item.appendChild(recheck);
      var connectionStatus = inlineStatus(item);
      recheck.onclick = function () {
        request("recheck_connections", { token: resultToken, manual: row.id },
          function (data) { renderStatus(data, true); }, connectionStatus);
      };
      if ((row.connections || []).some(function (link) { return link.migratePeerFirst; })) return;
    }
    var steps = document.createElement("ol");
    steps.className = "upgrade-worklist";
    var test = row.buttonBehavior === "Buttons only" ? "Test the buttons on the new driver."
      : "Test on/off control and the buttons you use on the new driver.";
    if (row.connectedAutomatically) {
      var check = document.createElement("p");
      check.textContent = driverLabel(row.replacement, row.room) + " is ready to test. "
        + test + (row.hadProgramming ? " Run the programming you moved." : "");
      item.appendChild(check);
      return;
    }
    var connect = [
        "In System Design, find " + driverLabel(row.replacement, row.room) + ". In Device Setup, make sure " + device + " is available before disconnecting the original.",
        "In Connections, disconnect " + driverLabel(row.oldDriver || row.name, row.room)
        + " from Home Assistant. Save " + device + " in the new driver’s Device Setup."
        + (row.copiedSettings ? "" : " Set Button behavior to " + row.buttonBehavior + "."
          // The new driver starts at Use Device Setting, so that one needs no step.
          + (row.ledBehavior && row.ledBehavior !== "Use Device Setting" ? " Set LED Behavior to " + row.ledBehavior + "." : ""))
        + ((row.connections || []).some(function (link) { return !link.transfer; })
          ? " Check the remaining connections shown above in Composer." : "")
    ];
    var transferStep = connect.length;
    connect.concat([
      row.relayMigration === "available" ? "After saving the device, move the verified connections to the new driver."
        : row.relayMigration === "moved" && !row.connectedAutomatically ? "Connections moved and verified." : "",
      row.hadProgramming ? "Run the programming you moved and verify any affected scenes." : "",
      test + (row.namesPrepared ? " Then confirm testing." : " Then apply the original name.")
    ]).forEach(function (instruction, index) {
      if (!instruction) return;
      var step = document.createElement("li");
      step.textContent = instruction;
      if (index === transferStep && row.relayMigration === "available") {
        var move = document.createElement("button");
        move.type = "button";
        move.className = "btn btn-primary";
        move.textContent = "Move verified connections";
        move.setAttribute("aria-label", "Move verified connections for " + driverLabel(row.name, row.room));
        var actions = document.createElement("div");
        actions.className = "setup-actions";
        var confirm = document.createElement("label"), same = document.createElement("input");
        confirm.className = "upgrade-backup upgrade-programming-confirm";
        same.type = "checkbox";
        confirm.appendChild(same);
        confirm.appendChild(document.createTextNode("I checked that the replacement uses the original Home Assistant device and load."));
        step.appendChild(confirm);
        move.disabled = true;
        same.onchange = function () { move.disabled = !same.checked; };
        actions.appendChild(move);
        step.appendChild(actions);
        var relayStatus = inlineStatus(step);
        move.onclick = function () {
          request("move_relays", { token: resultToken, manual: row.id, confirmed: same.checked }, function (data) {
            var focused = document.activeElement === move;
            renderStatus(data, false);
            var confirmed = list.querySelector('[data-relay-moved="' + row.id + '"]');
            if (focused && confirmed) confirmed.focus();
          }, relayStatus);
        };
      } else if (index === transferStep && row.relayMigration === "moved") {
        step.dataset.relayMoved = row.id;
        step.tabIndex = -1;
      }
      steps.appendChild(step);
    });
    item.appendChild(steps);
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

  function confirmLoad(item, row) {
    var target = row.targetToConfirm;
    showLoad(item, target);
    var help = document.createElement("p");
    help.textContent = "Quick Setup matched the original’s button events to a Home Assistant control. "
      + "If the load shown here is what the new driver should control, confirm the transfer. "
      + "Quick Setup rechecks the match and connections before transferring control.";
    item.appendChild(help);
    var fallback = document.createElement("p");
    fallback.className = "setup-detail";
    fallback.textContent = "If the load looks wrong or you’re unsure, get manual setup steps. The original stays connected.";
    item.appendChild(fallback);
    var actions = document.createElement("div");
    actions.className = "setup-actions";
    var manual = document.createElement("button"), approve = document.createElement("button");
    manual.type = "button";
    manual.className = "btn btn-outline";
    manual.textContent = "Get manual setup steps";
    approve.type = "button";
    approve.className = "btn btn-primary";
    approve.textContent = "Confirm load and transfer";
    actions.appendChild(approve);
    actions.appendChild(manual);
    item.appendChild(actions);
    var notice = inlineStatus(item);
    function choose(accepted) {
      request("approve_target", { token: resultToken, manual: row.id, key: target.key, accepted: accepted },
        function (data) { renderStatus(data, true); }, notice);
    }
    manual.onclick = function () { choose(false); };
    approve.onclick = function () { choose(true); };
  }

  function showConnections(item, row) {
    var heading = document.createElement("p");
    heading.className = "setup-detail";
    heading.textContent = row.selectedDevice ? "Home Assistant device: " + row.selectedDevice : "Control4 connections";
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
      line.textContent = link.role + " → " + link.target
        + (link.migratePeerFirst ? " · Migrate this device first" : link.transfer ? "" : " · Check in Composer");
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

  function manualNaming(item, row) {
    var label = document.createElement("label"), tested = document.createElement("input");
    label.className = "upgrade-backup upgrade-programming-confirm";
    tested.type = "checkbox";
    label.appendChild(tested);
    label.appendChild(document.createTextNode("I verified " + driverLabel(row.replacement, row.room)
      + " uses the same Home Assistant device" + (row.buttonBehavior === "Buttons only" ? "." : " and load.")
      + " I tested its buttons"
      + (row.buttonBehavior === "Buttons only" ? "" : " and on/off control")
      + " and checked the programming, scenes and connections I moved."));
    item.appendChild(label);
    var apply = document.createElement("button");
    apply.type = "button";
    // Moving the verified connections comes first while it is still available.
    apply.className = row.relayMigration === "available" ? "btn btn-outline" : "btn btn-primary";
    apply.textContent = row.namesPrepared ? "Confirm testing" : "Apply original name";
    apply.setAttribute("aria-label", row.namesPrepared ? "Confirm testing for " + driverLabel(row.name, row.room)
      : "Apply the name " + driverLabel(row.name, row.room) + " to the new driver");
    apply.disabled = true;
    var explanation = document.createElement("p");
    explanation.className = "setup-detail";
    explanation.textContent = row.namesPrepared ? "Quick Setup rechecks the driver names and connections before removal review."
      : "This renames the original as the old driver and gives the new driver the name “" + row.name + "”.";
    item.appendChild(explanation);
    item.appendChild(apply);
    var namingStatus = inlineStatus(item);
    tested.onchange = function () { apply.disabled = !tested.checked; };
    apply.onclick = function () {
      request("finish_names", { token: resultToken, manual: row.id, tested: tested.checked }, function (data) {
        renderStatus(data, true);
      }, namingStatus);
    };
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
    if (!row.confirmProgramming && row.details && row.details.length) {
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
    if (testRow) {
      body.appendChild(detailLine(row.buttonBehavior === "Buttons only" ? "Test the buttons you use."
        : row.buttonBehavior ? "Test on/off control and the buttons you use."
        : row.test));
    }
    var namedConnectionReview = connectionReview && row.programming === "none" && row.replacement && row.oldDriver;
    if (row.message && !namedConnectionReview || phase === "review" && row.buttonBehavior) {
      body.appendChild(detailLine(phase === "review" && row.unresolvedConnections
        ? "Resolve the connections marked below. The original stays connected."
        : phase === "review" && row.buttonBehavior
        ? "Quick Setup adds a Home Assistant Switch in " + row.room
          + ", copies its supported settings and transfers control when it can verify the device and connections."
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
    var events = row.testEvents || row.verifiedActions || [];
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
    if (row.state === "manual") {
      var heading = document.createElement("p");
      heading.textContent = "Programming to move";
      item.appendChild(heading);
    }
    item.appendChild(references);
  }

  function programmingConfirmation(item, row) {
    var reviewLabel = document.createElement("label"), reviewed = document.createElement("input");
    reviewLabel.className = "upgrade-backup upgrade-programming-confirm";
    reviewed.type = "checkbox";
    reviewed.dataset.manualReview = row.id;
    reviewLabel.appendChild(reviewed);
    reviewLabel.appendChild(document.createTextNode(
      "I verified the programming uses " + driverLabel(row.replacement, row.room) + "."));
    item.appendChild(reviewLabel);
  }

  function verifiedActions(item, row) {
    var confirmation = document.createElement("p");
    confirmation.textContent = "Programming check passed";
    item.appendChild(confirmation);
    item.appendChild(worklist("ul", row.verifiedActions, function (entry) {
      return entry.location + " · " + (entry.event || "Event " + entry.eventId)
        + " → " + entry.command + " on " + driverLabel(row.name, row.room);
    }));
  }

  // One row of the list. view holds what every row shares: selectable,
  // running, mixed, open (expanded rows), focusId, and restore (the control to refocus).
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
    } else if (row.recheckLoad) showLoad(item, row.recheckLoad);
    if (row.lighting && row.lighting.length && (phase === "review" || row.state === "review" || testRow)) {
      lightingList(item, row, testRow);
    }
    if (testRow && row.hadProgramming) programTests(item, row);
    if (phase === "review" || row.state === "manual" || connectionReview || row.family && row.state === "review") {
      showConnections(item, row);
    }
    if (row.miniApps && row.miniApps.length) miniAppList(item, row, view);
    if (!view.running && row.state === "manual") manualSteps(item, row);
    if (!view.running && row.state === "target" && row.targetToConfirm) confirmLoad(item, row);
    if ((row.state === "review" || row.state === "manual" || phase === "review") && row.details && row.details.length) {
      programmingChanges(item, row, view);
    }
    if (!view.running && row.state === "manual"
      && !(row.connections || []).some(function (link) { return link.migratePeerFirst; })) manualNaming(item, row);
    if (!view.running && row.state === "review" && row.confirmProgramming) programmingConfirmation(item, row);
    if (!testRow && row.state === "upgraded" && row.verifiedActions && row.verifiedActions.length) {
      verifiedActions(item, row);
    }
    return item;
  }

  function display(heading, message, rows, selectable, focus, running) {
    var title = el("heading");
    if (title.textContent !== heading) title.textContent = heading;
    if (summary.textContent !== message) summary.textContent = message;
    var readyForTesting = phase === "result" && rows.length && rows.every(function (row) { return row.state === "upgraded"; });
    var secondary = readyForTesting || phase === "result" && rows.some(function (row) { return row.state === "manual"; })
      && rows.every(function (row) { return row.state === "manual" || row.state === "upgraded"; });
    next.classList.toggle("btn-primary", !secondary);
    next.classList.toggle("btn-outline", !!secondary);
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
      running: running,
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
    display(heading, message, rows, false, focus, false);
    el("backup-label").hidden = true;
    button(back, false);
    button(refresh, true, "Refresh status");
    button(cleanup, false);
    button(next, !!nextLabel, nextLabel);
    if (nextLabel) next.dataset.command = "recheck_release";
    changed();
  }

  function showRunning(data, rows, focus) {
    display("Migrating drivers", data.progress || "Checking the project and Home Assistant connection…", rows.map(function (row) {
      return { id: row.id, name: row.name, room: row.room, device: row.device };
    }), false, focus, true);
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
    var interrupted = data.interruptedCutover;
    if (recovery.length) {
      showHold("Restore the project backup", "After restoring the backup, choose Refresh status.", recovery, focus);
    } else if (releaseRecheck.length) {
      showHold("Check the saved migration", "Quick Setup will check the original drivers, their replacements, and the saved lighting scenes. Then you can review what to do next.",
        releaseRecheck, focus, "Check saved migration");
    } else if (interrupted || data.releaseChanged) {
      showHold(interrupted ? "Migration was interrupted" : "Drivers were updated",
        interrupted ? "The drivers were updated before migration finished. Restore the original connections before trying again."
          : "The drivers were updated after migration started. Choose Check saved migration to recheck the original and its replacement before confirming the Home Assistant load.",
        rows.filter(function (row) { return interrupted ? row.state === "cutover" : row.targetToConfirm; }).map(function (row) {
          return { id: row.id, name: row.name, room: row.room, recheckLoad: row.targetToConfirm,
            message: row.replacement ? "Staged replacement · " + driverLabel(row.replacement, row.room) : "" };
        }), focus, interrupted ? "Restore original connections" : "Check saved migration");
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
    ["targetPending", "Confirm the Home Assistant load"],
    ["lighting", "Update lighting scenes"],
    ["connections", "Fix the marked connections"],
    ["attention", "Driver setup needs attention"],
    ["testPending", "Test the new drivers"],
    ["manual", "Finish migration in Composer"],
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
    ["targetPending", function () { return "Check the load below, then choose Confirm load and transfer. If it looks wrong, choose Get manual setup steps. The original stays connected until then."; }],
    ["lighting", function () { return "Make the listed lighting changes in Composer, then choose Check Composer changes. The original drivers stay connected while you work."; }],
    ["connections", function (s) {
      return "Fix the marked connections in Composer, then choose Check connections."
        + (s.confirmingTests ? " Follow the tests below for drivers that are ready." : "");
    }],
    ["attention", function (s) {
      return "Check the devices with setup issues below, then choose Retry driver setup."
        + (s.confirmingTests ? " You can test the drivers that are ready." : "");
    }],
    ["testPending", function () {
      return "Test each new driver below. Then check its box and choose Confirm testing or Apply original name.";
    }],
    ["manual", function () { return "Follow the steps under each driver, then choose the button below them."; }],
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
      manual: any(function (row) { return row.state === "manual"; }),
      stageDone: rows.every(function (row) { return row.state === "upgraded" || row.state === "manual"; }),
      testPending: any(function (row) { return row.state === "manual" && row.connectedAutomatically; }),
      targetPending: any(function (row) { return row.state === "target"; }),
      tested: tested,
      allUpgraded: count === rows.length,
      allTested: count === rows.length && tested,
      confirmingTests: any(function (row) {
        return row.state === "upgraded" && row.oldDriver && (!row.tested || !row.referencesReviewed);
      }),
      canResume: any(function (row) {
        return ["review", "attention", "pending", "adding", "prepared", "cutover", "restored"].indexOf(row.state) >= 0;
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
    var nextTaskAppeared = !s.programming && (s.targetPending || s.allUpgraded && !s.tested)
      && el("heading").textContent !== heading;
    var summaryText = firstMatch(resultSummaries, s);
    var message = summaryText ? summaryText(s) : "Follow the next step for each driver below.";
    display(heading, message, rows, false, focus || nextTaskAppeared, false);
    button(back, false);
    button(refresh, true, "Refresh status");
    button(cleanup, !s.programming && data.canReviewRemoval,
      s.confirmingTests ? (s.count < rows.length ? "Confirm tests for ready drivers" : "Confirm testing") : "Show old drivers to remove");
    button(next, (data.needsNames || (s.stageDone && !noOtherDrivers) || s.canResume),
      data.needsNames ? "Finish naming drivers" : s.stageDone ? "Review more drivers"
        : s.programming || s.lighting ? "Check Composer changes" : s.connections ? "Check connections"
        : s.attention ? "Retry driver setup" : "Continue migration");
    next.dataset.command = data.needsNames ? "finish_names" : s.stageDone ? "scan" : "resume";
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

  function checkRemoval() {
    request("review_removal", { tested: backup.checked, referencesReviewed: backup.checked, scope: removalScope }, function (data) {
      var rows = data.rows || [];
      var removed = rows.length && rows.every(function (row) { return row.state === "removed"; });
      var ready = rows.some(function (row) { return row.state === "ready"; });
      // The migration is done and cleared: nothing leads back to its results.
      if (data.done) {
        results = [];
        resultToken = removalScope = undefined;
      }
      phase = removed ? "cleanup-done" : "cleanup";
      el("backup-label").hidden = true;
      display(removed ? "Old drivers removed" : "Remove old Control4 drivers",
        removed ? "Control4 confirms the old drivers were removed."
          : ready ? "In the Composer project tree, right-click each driver marked ready to remove and choose Delete. Then choose Check removal."
          : "Resolve the check shown under each old driver, then choose Check removal.",
        rows, false, true);
      button(back, !removed, "Back to migration results");
      button(refresh, false);
      button(cleanup, false);
      button(next, true, removed ? "Done" : "Check removal");
    });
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
    } else if (next.dataset.command === "recheck_release") {
      request("resume", { token: resultToken }, function (data) { renderStatus(data, true); });
    } else {
      var params = {};
      if (next.dataset.command === "resume") {
        params.token = resultToken;
        var reviewed = Array.from(list.querySelectorAll("[data-manual-review]:checked"), function (checkbox) {
          return Number(checkbox.dataset.manualReview);
        });
        if (reviewed.length) params.reviewed = reviewed;
      }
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
