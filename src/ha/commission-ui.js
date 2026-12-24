(function () {
  "use strict";

  var pageId = Date.now().toString(36) + "-" + Math.random().toString(36).slice(2);
  var sequence = 0;
  var setups = [];
  var setup;
  var canBrowse = false;
  var catalog;
  var browseRequest;
  var pending;
  var plan;
  var finished;
  var decisions = { add: "Create in Control4", resume: "Finish setup", keep: "Keep existing Control4 device", review: "Needs attention" };
  var outcomes = { added: "Added to Control4", resumed: "Setup finished", kept: "Already set up", not_started: "Still to add", needs_attention: "Needs attention" };

  var picker = createDevicePicker({
    repair(request) {
      return new Promise((resolve, reject) => run("HA_REPAIR", request, data => {
        render();
        if (data.repaired) resolve();
        else reject(new Error(data.error || "Refresh to check the saved source."));
      }, 60000));
    },
    familyName, findDevices, readState, batchLimit: 16,
    get catalog() { return catalog; },
    get pending() { return pending; },
    checking: () => pending && pending.command === "HA_ADD_PREVIEW",
    helper: () => scope(setup) === "lighting" && catalog && catalog.helper === false
  });
  var { el, text, nameError, focusChoice, focusReview, render: renderPicker } = picker;

  el("helper").textContent = "The optional HA Gesture Bridge adds setup for compatible buttons and remotes.";

  function requestId() {
    sequence += 1;
    return pageId + "-" + sequence;
  }

  function familyName(family) {
    var labels = {
      light: "Light", switch: "Switch", relay: "Relay", binary_sensor: "Binary sensor", sensor: "Sensor", fan: "Fan",
      blinds: "Blinds", garage: "Garage door", climate: "Thermostat", lock: "Lock",
      alarm_control_panel: "Alarm panel", media_player: "Media player", event: "Event", select: "Select", humidifier: "Humidifier or dehumidifier",
    };
    return Object.prototype.hasOwnProperty.call(labels, family) ? labels[family] : "";
  }

  // The Coordinator words every reason; the page shows its text as given.
  function reasonText(item) {
    return typeof item.reason_text === "string" ? item.reason_text : "";
  }

  function scope(type) {
    return ["lighting", "light", "switch", "relay"].includes(type) ? "lighting" : type;
  }

  function run(command, args, answer, timeout) {
    if (pending) return;
    cancelBrowse();
    args.request = requestId();
    var active = { id: args.request, answer: answer, command: command };
    pending = active;
    active.timer = setTimeout(function () {
      if (pending !== active) return;
      pending = null;
      answer({ error: command === "HA_ADD_APPLY" ?
        "The controller did not confirm the additions. Review the devices again to see which are already set up." :
        "The Coordinator did not reply. Check its connection and try again." });
    }, timeout || 45000);
    render();
    Kit.sendCommand(command, args);
  }

  function receive(data) {
    if (!pending || data.request !== pending.id) return;
    var active = pending;
    clearTimeout(active.timer);
    pending = null;
    active.answer(data);
  }

  function cancelBrowse() {
    if (browseRequest) {
      clearTimeout(browseRequest.timer);
      browseRequest = null;
    }
    if (catalog) catalog.loading = false;
  }

  function requestPage(cursor, reused) {
    var active = { id: requestId(), reused: reused };
    browseRequest = active;
    // Reconcile drafts against the entire revision scope, including hidden switches.
    var args = { request: active.id, setup: catalog.scope };
    if (cursor) args.cursor = cursor;
    if (cursor || reused) args.revision = catalog.revision;
    if (!cursor && !reused && catalog.refresh) args.refresh = true;
    active.timer = setTimeout(function () {
      if (browseRequest !== active) return;
      browseFailed("The device list took too long to load. Refresh to try again.");
    }, 20000);
    Kit.sendCommand("HA_ADD_BROWSE", args);
  }

  function browseFailed(error) {
    cancelBrowse();
    catalog = { error: error, choices: [] };
    renderPicker();
  }

  function recvPage(data) {
    if (!browseRequest || data.request !== browseRequest.id) return;
    var request = browseRequest;
    clearTimeout(request.timer);
    browseRequest = null;
    var next = data.next_cursor;
    if (data.error) {
      if (request.reused) findDevices();
      else browseFailed(data.error);
      return;
    }
    var end = data.cursor + (Array.isArray(data.choices) ? data.choices.length : 0);
    if (!Array.isArray(data.choices) || data.choices.length > 50 || !data.revision ||
        !Number.isInteger(data.total) || data.total < 0 || data.total > 5000 || data.cursor !== catalog.cursor ||
        (catalog.revision && catalog.revision !== data.revision) ||
        (catalog.total !== undefined && catalog.total !== data.total) ||
        (next == null ? end !== data.total + 1 : data.choices.length === 0 || next !== end || next > data.total) ||
        data.choices.some(function (item) {
          if (!item || typeof item.id !== "string" || !item.id || typeof item.name !== "string" ||
              !item.name || catalog.seen[item.id] || (item.existing !== undefined && typeof item.existing !== "boolean") ||
              !Array.isArray(item.families) ||
              !item.families.length || !item.families.includes(item.family) ||
              item.families.some(function (family, index) {
                return !familyName(family) || item.families.indexOf(family) !== index;
              }) || (item.resume !== undefined && (!item.resume || item.existing ||
                typeof item.resume.name !== "string" || nameError(item.resume.name) ||
                !Number.isInteger(item.resume.room_id) || item.resume.room_id <= 0 ||
                !item.families.includes(item.resume.family)))) return true;
          catalog.seen[item.id] = item;
          return false;
        })) {
      browseFailed("The list changed while it was loading. Refresh to load it again.");
      return;
    }
    catalog.revision = data.revision;
    // A relay is a switch that the installer added as one.
    const visible = item => setup === catalog.scope || (item.family === "relay" ? "switch" : item.family) === setup;
    if (data.cursor === 1 && Array.isArray(data.missing)) catalog.missing = data.missing.filter(visible);
    catalog.helper = data.helper;
    catalog.total = data.total;
    for (const choice of data.choices) if (visible(choice)) catalog.choices.push(choice);
    catalog.loading = next != null;
    catalog.ready = !catalog.loading;
    if (!catalog.loading) renderPicker();
    if (catalog.loading) {
      var open = catalog;
      catalog.cursor = next;
      setTimeout(function () {
        if (catalog === open && catalog.loading && !pending) requestPage(next);
      }, 0);
    }
  }

  function findDevices(useCurrentRevision, refresh) {
    if (!canBrowse || pending) return;
    var revision = useCurrentRevision === true && catalog && catalog.ready && catalog.scope === scope(setup)
      ? catalog.revision : null;
    cancelBrowse();
    catalog = { choices: [], seen: Object.create(null), cursor: 1, loading: true, revision: revision,
      refresh: refresh, scope: scope(setup) };
    renderPicker();
    requestPage(undefined, !!revision);
  }

  function render() {
    el("picker").hidden = !canBrowse || !!plan || !!finished;
    el("preview").hidden = !plan;
    el("results").hidden = !finished;
    el("picker-inputs").inert = !!pending;
    el("reload-state").disabled = !!pending;
    el("edit").disabled = !!pending;
    renderPicker();
    if (plan) renderPlan();
  }

  function renderPlan() {
    var counts = { add: 0, resume: 0, keep: 0, review: 0 };
    plan.items.forEach(function (item) { counts[item.decision]++; });
    var summary = [];
    if (counts.add) summary.push("Create " + counts.add + (counts.add === 1
      ? " driver in the room shown and link it to its Home Assistant device."
      : " drivers in the rooms shown and link each to its Home Assistant device."));
    if (counts.resume) summary.push("Finish setup for " + counts.resume + (counts.resume === 1 ? " existing driver." : " existing drivers."));
    if (counts.keep) summary.push("Keep " + counts.keep + (counts.keep === 1 ? " existing driver." : " existing drivers."));
    if (counts.review) summary.push("Resolve the items marked Needs attention before confirming.");
    var driverCount = counts.add + (counts.add === 1 ? " driver" : " drivers");
    el("apply").disabled = counts.review > 0 || !(counts.add || counts.resume);
    el("apply").setAttribute("aria-disabled", el("apply").disabled || pending ? "true" : "false");
    text("apply", counts.add ? "Create " + driverCount + (counts.resume ? " and finish setup" : "") :
      counts.resume ? "Finish setup for " + counts.resume + (counts.resume === 1 ? " driver" : " drivers") : "Confirm setup changes");
    text("review-detail", summary.join(" "));
    text("apply-status", pending ? "Applying your confirmed changes…" : "");
    el("preview-rows").innerHTML = plan.items.map(function (item) {
      var reason = reasonText(item);
      return "<li><strong>" + Kit.esc(item.name) + "</strong>" +
        (item.source_name && item.source_name !== item.name ? '<p class="setup-detail">Home Assistant device: ' +
          Kit.esc(item.source_name) + "</p>" : "") +
        '<p class="setup-detail">' + Kit.esc([familyName(item.family), item.room_name, decisions[item.decision]].filter(Boolean).join(" · ")) +
        "</p>" + (reason ? "<p>" + Kit.esc(reason) + "</p>" : "") + "</li>";
    }).join("");
  }

  function readState() {
    var active = document.activeElement;
    var returnFocus = el("picker").contains(active) || el("preview").contains(active) || active === el("reload-state");
    cancelBrowse();
    catalog = null;
    if (pending) {
      var interrupted = pending;
      clearTimeout(interrupted.timer);
      pending = null;
      if (interrupted.command === "HA_ADD_APPLY") {
        interrupted.answer({ error: "The connection changed before the controller confirmed setup. Review the devices again to see which are already set up." });
      } else if (interrupted.command === "HA_REPAIR") {
        interrupted.answer({});
      } else if (interrupted.command === "HA_ADD_PREVIEW") {
        text("addition-status", "The connection changed. Review the selected devices again when the list is ready.");
      }
    }
    if (plan) {
      plan = null;
      text("addition-status", "The connection changed. Review the selected devices again.");
    }
    canBrowse = false;
    text("connection", "Checking connection…");
    run("HA_ADD_GET", {}, function (data) {
      picker.setRooms(data);
      setups = Array.isArray(data.setups) ? data.setups.filter(function (item) {
        return item && typeof item.id === "string" && /^[a-z][a-z0-9_]*$/.test(item.id) &&
          typeof item.name === "string" && item.name.trim();
      }) : [];
      if (!setups.some(function (item) { return item.id === setup; })) setup = setups[0] && setups[0].id;
      el("setup-kind").innerHTML = setups.map(function (item) {
        return '<option value="' + Kit.esc(item.id) + '">' + Kit.esc(item.name) + "</option>";
      }).join("");
      if (setup) el("setup-kind").value = setup;
      canBrowse = data.can_browse === true && !!setup;
      text("connection", data.error || (canBrowse ? "Connected" :
        data.can_browse ? "This Coordinator version does not offer Quick Setup." :
          "Check the Home Assistant address and access token in Properties. Devices appear when Home Assistant connects."));
      el("reload-state").hidden = canBrowse;
      render();
      if (canBrowse && !finished) findDevices();
      if (returnFocus && !finished) {
        if (canBrowse) focusReview();
        else el("reload-state").focus();
      }
    });
  }

  function refreshWaitingConnection() {
    if (!canBrowse && (!pending || pending.command === "HA_ADD_GET")) readState();
  }

  function showChangedType(data) {
    var label = familyName(data.changed_family === "relay" ? "switch" : data.changed_family);
    if (!data.error || !label) return false;
    plan = null;
    picker.showResults();
    setup = scope(data.changed_family);
    el("setup-kind").value = setup;
    findDevices(false, true);
    text("addition-status", "The " + label.toLowerCase() + " list changed. Review that device type again.");
    render();
    focusReview();
    return true;
  }

  function requestPreview() {
    if (pending || el("review").disabled) return;
    var draft = picker.selected;
    var commonRevision = draft[0].revision;
    var choices = draft.map(function (item) {
      var choice = { choice_id: item.choice_id, family: item.family, name: item.name.trim(), room_id: item.room_id };
      if (item.revision !== commonRevision) choice.revision = item.revision;
      return choice;
    });
    el("review").focus();
    text("addition-status", "Checking devices against the project…");
    run("HA_ADD_PREVIEW", { revision: commonRevision, choices: choices }, function (data) {
      if (data.error || !data.id || !Array.isArray(data.items) || data.items.length !== choices.length ||
          choices.some(function (choice, index) {
            var item = data.items[index];
            return !item || item.choice_id !== choice.choice_id || !Object.prototype.hasOwnProperty.call(decisions, item.decision);
          })) {
        if (showChangedType(data)) return;
        text("addition-status", data.error || "The review could not be loaded. Review the devices again.");
      } else {
        plan = data;
        text("addition-status", "");
      }
      render();
      if (plan) el("preview-title").focus();
      else focusReview();
    });
  }

  function apply() {
    if (!plan || pending || el("apply").disabled) return;
    el("apply").focus();
    run("HA_ADD_APPLY", { id: plan.id }, function (data) {
      if (showChangedType(data)) return;
      var names = Object.create(null);
      plan.items.forEach(function (item) { names[item.choice_id] = item.name; });
      plan = null;
      finished = true;
      if (data.complete) {
        picker.reset();
      }
      text("result-detail", data.error || (data.complete ? "The selected devices are set up in Control4." :
        "Check the items below. Review the devices again to finish setting them up."));
      el("result-rows").innerHTML = (Array.isArray(data.items) ? data.items : []).map(function (item) {
        var reason = reasonText(item);
        return "<li><strong>" + Kit.esc(names[item.choice_id] || "Device") + "</strong><p>" +
          Kit.esc(outcomes[item.status] || "Check setup") + "</p>" + (reason ? "<p>" + Kit.esc(reason) + "</p>" : "") + "</li>";
      }).join("");
      render();
      el(data.error ? "back" : "results-title").focus();
    }, 1200000);
  }

  el("reload-state").addEventListener("click", readState);
  el("browse").addEventListener("click", function (event) {
    if (event.currentTarget.getAttribute("aria-disabled") !== "true") findDevices(false, true);
  });
  el("setup-kind").addEventListener("change", function () {
    setup = el("setup-kind").value;
    findDevices(true);
  });
  el("review").addEventListener("click", requestPreview);
  el("apply").addEventListener("click", apply);
  el("edit").addEventListener("click", function () {
    var issue = plan.items.find(function (item) { return item.decision === "review"; });
    plan = null;
    render();
    if (issue) focusChoice(issue.choice_id, issue.reason === "name_in_use" ? "name" : "checked");
    else focusReview();
  });
  el("back").addEventListener("click", function () {
    finished = false;
    text("addition-status", "");
    if (canBrowse) findDevices(true);
    render();
    if (canBrowse) focusReview();
    else el("reload-state").focus();
  });
  window.addEventListener("pagehide", cancelBrowse);
  document.addEventListener("visibilitychange", function () {
    if (!document.hidden) refreshWaitingConnection();
  });
  Kit.connectDriver({
    handlers: {
      HA_ADD_CONNECTED: refreshWaitingConnection,
      HA_ADD_DISCONNECTED: readState,
      HA_ADD_STATE: receive,
      HA_ADD_PAGE: recvPage,
      HA_ADD_PREVIEWED: receive,
      HA_ADD_RESULT: receive,
      HA_REPAIR_RESULT: receive,
    },
    onConnect: function () {
      readState();
      SwitchUpgradePage.connect();
    },
  });
})();
