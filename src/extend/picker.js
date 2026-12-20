// Shared selection and room editing. The adapter owns discovery, review and writes.
function createDevicePicker(options) {
  "use strict";
  var { familyName, findDevices, readState } = options;
  var batchLimit = options.batchLimit || Infinity;
  var rooms = [];
  var roomsByName = Object.create(null);
  var roomIndex = Object.create(null);
  var draft = [];
  var selectedOnly = false;
  var showExisting = false;
  function el(id) {
    return document.getElementById(id);
  }

  function text(id, value) {
    var node = el(id);
    if (node.textContent !== (value || "")) node.textContent = value || "";
    if (node.tagName === "P") node.hidden = !value;
  }

  function setRooms(data) {
    rooms = Array.isArray(data.rooms) ? data.rooms.filter(function (room) {
      return room && Number.isInteger(room.id) && room.id > 0 && typeof room.name === "string" && nameKey(room.name);
    }) : [];
    roomsByName = Object.create(null);
    roomIndex = Object.create(null);
    rooms.forEach(function (room) {
      var key = nameKey(room.name);
      (roomsByName[key] || (roomsByName[key] = [])).push(room);
      roomIndex[room.id] = room;
    });
    el("bulk-room").innerHTML = roomOptions();
  }

  function picked(id) {
    return draft.find(function (item) { return item.choice_id === id; });
  }

  // A catalog revision covers the whole list. Compare the original source
  // fields, independent of JSON key order, never the installer's edits.
  function sameSource(a, b) {
    if (a === b) return true;
    if (!a || !b || typeof a !== "object" || typeof b !== "object" || Array.isArray(a) !== Array.isArray(b)) return false;
    const keys = Object.keys(a);
    return keys.length === Object.keys(b).length &&
      keys.every(key => Object.prototype.hasOwnProperty.call(b, key) && sameSource(a[key], b[key]));
  }

  function changed(item) {
    const data = options.catalog;
    return data && data.ready && data.revision && item.scope === data.scope && item.revision !== data.revision;
  }

  function staleDraft() {
    return draft.some(changed);
  }

  function clearChangedDevices() {
    draft = draft.filter(item => !changed(item));
    if (!draft.length && selectedOnly) {
      showAll();
      return;
    }
    renderPicker();
    focusReview();
  }

  function nameKey(value) {
    return typeof value === "string" ? value.trim().toLowerCase() : "";
  }

  function matchingRoom(area) {
    var matches = roomsByName[nameKey(area)] || [];
    return matches.length === 1 ? matches[0].id : null;
  }

  function roomLabel(room) {
    return roomsByName[nameKey(room.name)].length > 1 ? room.name + " (room " + room.id + ")" : room.name;
  }

  function roomOptions() {
    return '<option value="">Choose a room</option>' + rooms.map(function (room) {
      return '<option value="' + room.id + '">' + Kit.esc(roomLabel(room)) + '</option>';
    }).join("");
  }

  function nameError(name) {
    return !name || /[\x00-\x1f\x7f]/.test(name) || new TextEncoder().encode(name).length > 128;
  }

  function defaultName(name) {
    var encoder = new TextEncoder();
    var output = "";
    for (var character of name.trim()) {
      if (/[\x00-\x1f\x7f]/.test(character)) continue;
      if (encoder.encode(output + character).length > 128) break;
      output += character;
    }
    return output.trim();
  }

  function choiceField(id, field) {
    var checkbox = el("pick-" + id);
    return checkbox && checkbox.closest("tr").querySelector('[data-field="' + field + '"]');
  }

  function focusChoice(id, field) {
    if (!choiceField(id, field)) {
      selectedOnly = true;
      renderPicker();
    }
    var target = choiceField(id, field);
    if (target && !target.disabled) target.focus();
  }

  function keepFocusVisible() {
    var target = document.activeElement;
    var screen = target.closest(".quick-picker");
    if (!screen || target.closest(".quick-footer")) return;
    var footer = screen.querySelector(".quick-footer").getBoundingClientRect();
    var field = target.getBoundingClientRect();
    var bottom = footer.top >= 0 && footer.top < innerHeight ? footer.top : innerHeight;
    if (field.top < 4) window.scrollBy(0, field.top - 4);
    else if (field.bottom + 4 > bottom) window.scrollBy(0, field.bottom + 4 - bottom);
  }

  // Keep repair independent of pending additions, search and room edits.
  if (options.repair) {
    const dialog = el("repair-dialog"), device = el("repair-device"), source = el("repair-source");
    const confirm = el("repair-confirm"), cancel = el("repair-cancel"), open = el("repair-open");
    let reviewed;
    function choose() {
      const item = reviewed.missing[device.selectedIndex];
      text("repair-previous", "Previous source · " + item.previous);
      text("repair-error", "");
      source.replaceChildren(new Option("Choose a replacement", ""));
      for (const row of Object.values(reviewed.seen)) {
        if (row.existing || row.locked || row.resume || picked(row.id) || !row.families.includes(item.family)) continue;
        if (row.unavailable || row.capability !== item.capability) continue;
        source.add(new Option([row.area, row.name, familyName(item.family)].filter(Boolean).join(" · "), row.id));
      }
      if (source.length === 1) text("repair-error", "No compatible sources are available. Cancel and refresh the device list.");
      confirm.disabled = true;
    }
    open.onclick = () => {
      reviewed = options.catalog;
      device.replaceChildren(...reviewed.missing.map(item => new Option([item.room, item.name].filter(Boolean).join(" · "))));
      choose();
      dialog.showModal();
      el("repair-title").focus();
    };
    device.onchange = choose;
    source.onchange = () => { confirm.disabled = !source.value; };
    dialog.oncancel = event => { if (cancel.disabled) event.preventDefault(); };
    cancel.onclick = () => dialog.close();
    confirm.onclick = async () => {
      if (confirm.disabled || !source.value) return;
      if (options.catalog !== reviewed || options.pending) {
        text("repair-error", "The list changed. Cancel and review the devices again.");
        return;
      }
      const item = reviewed.missing[device.selectedIndex];
      confirm.disabled = cancel.disabled = device.disabled = source.disabled = true;
      try {
        await options.repair({ device:item.device, old:item.old, family:item.family, id:source.value,
          revision:reviewed.revision, confirmed:true });
        dialog.close();
        text("repair-result", item.name + " now uses " + source.selectedOptions[0].text + ".");
        el("repair-result").focus();
        findDevices(false, true);
      } catch (error) {
        text("repair-error", error.message);
        cancel.disabled = false;
        cancel.focus();
      } finally {
        cancel.disabled = false;
        if (!dialog.open) device.disabled = source.disabled = false;
      }
    };
    dialog.onclose = () => { device.disabled = source.disabled = false; };
  }

  function renderPicker() {
    var rows = el("choice-rows");
    var search = el("search").value.trim().toLowerCase();
    var data = options.catalog || { choices: [] };
    el("repair-open").hidden = !options.repair || !data.ready || !Array.isArray(data.missing) || !data.missing.length;
    for (const item of draft) {
      if (changed(item) && sameSource(item.source, data.seen[item.choice_id])) item.revision = data.revision;
    }
    var stale = staleDraft();
    var active = rows.contains(document.activeElement) ? document.activeElement : null;
    var focus = active && { id: active.closest("tr").dataset.choice, field: active.dataset.field };
    var roomHTML = roomOptions();
    var visible = showExisting ? data.choices : data.choices.filter(function (item) { return !item.existing; });
    var matching = selectedOnly ? draft.map(function (item) { return item.source; }) : visible.filter(function (item) {
      var savedRoom = item.resume && roomIndex[item.resume.room_id];
      return item.id === search || (Array.isArray(item.entity_ids) && item.entity_ids.includes(search))
        || [item.name, item.area, item.description, item.resume && item.resume.name, savedRoom && savedRoom.name, item.mapping]
        .join(" ").toLowerCase().includes(search);
    });
    if (!selectedOnly) matching.sort(function (a, b) {
      return nameKey(a.area).localeCompare(nameKey(b.area)) || a.name.localeCompare(b.name, undefined, { numeric:true });
    });
    rows.innerHTML = matching.map(function (item) {
      var selection = picked(item.id);
      var resume = item.resume;
      var room = roomIndex[selection ? selection.room_id : resume ? resume.room_id : matchingRoom(item.area)];
      var detail = [item.area, item.description, item.existing && "Already in Control4", item.status].filter(Boolean).join(" · ");
      var escapeName = Kit.esc(item.name);
      var accessibleName = Kit.esc([item.name, item.area].filter(Boolean).join(" in "));
      var checkboxId = "pick-" + Kit.esc(item.id);
      var nameId = "name-" + Kit.esc(item.id);
      var resumeId = "resume-" + Kit.esc(item.id);
      var disabled = item.locked || !data.ready || stale || (!selection && draft.length >= batchLimit);
      return '<tr data-choice="' + Kit.esc(item.id) + '"' + (selection ? ' class="is-picked"' : '') + '>' +
        '<td class="quick-select-cell"><input id="' + checkboxId + '" type="checkbox" data-field="checked" aria-label="Select ' + accessibleName + '"' +
        (resume ? ' aria-describedby="' + resumeId + '"' : '') +
        (selection ? ' checked' : '') + (disabled ? ' disabled' : '') + '></td>' +
        '<td><label class="quick-row-name" for="' + checkboxId + '">' + escapeName + '</label>' +
        (detail ? '<div class="quick-row-detail">' + Kit.esc(detail) + '</div>' : '') +
        (resume ? '<div class="quick-row-detail" id="' + resumeId + '">Finish setting up ' + Kit.esc(resume.name) + '</div>' : '') +
        (selection && !resume ? '<div class="quick-name-field"><label for="' + nameId + '">Control4 name</label>' +
          '<input id="' + nameId + '" type="text" data-field="name" aria-label="Control4 name for ' + accessibleName +
          '" aria-invalid="' + nameError(selection.name.trim()) + '" maxlength="128" required value="' +
          Kit.esc(selection.name) + '"' + (stale ? ' disabled' : '') + '></div>' : '') +
        '</td><td>' +
        (selection && !resume ? '<select data-field="room_id" required aria-label="Control4 room for ' + accessibleName +
          '" aria-invalid="' + !room + '"' +
          (stale ? ' disabled' : '') + '>' + roomHTML + '</select>' :
          '<span class="quick-row-detail">' + Kit.esc(item.mapping || (room ? roomLabel(room) : "—")) + '</span>') +
        '</td><td>' + (selection && !resume && item.families.length > 1 ?
          '<select data-field="family" aria-label="Add ' + accessibleName + ' as"' + (stale ? ' disabled' : '') + '>' +
          item.families.map(function (family) {
            return '<option value="' + family + '">' + familyName(family) + '</option>';
          }).join("") + '</select>' :
          familyName(selection ? selection.family : resume ? resume.family : item.family)) + '</td></tr>';
    }).join("");
    Array.prototype.forEach.call(rows.querySelectorAll("tr.is-picked"), function (row) {
      var item = picked(row.dataset.choice);
      var room = row.querySelector('[data-field="room_id"]');
      if (room) room.value = item.room_id || "";
      var family = row.querySelector('[data-field="family"]');
      if (family) family.value = item.family;
    });
    el("filters").hidden = selectedOnly;
    el("device-scope").hidden = selectedOnly;
    el("toggle-existing").disabled = !data.ready || !!options.pending;
    text("toggle-existing", showExisting ? "Show devices to add" : "Show all devices");
    text("review-hint", showExisting ? "Showing all supported devices." : "Showing devices to add or finish setting up.");
    el("selected-view").hidden = !selectedOnly;
    el("choices").hidden = !matching.length;
    el("helper").hidden = selectedOnly || !options.helper || !options.helper();
    el("browse").setAttribute("aria-disabled", String(data.loading === true || !!options.pending));
    text("catalog-status", data.error ||
      (stale ? "Some selected devices changed or are no longer available." :
        data.loading ? "Loading devices…" :
          data.ready && !selectedOnly && !matching.length ? (search ? (showExisting ? "No matching devices." : "No matching devices to add.") :
            data.choices.length ? "All devices in this category already have a Control4 driver." : "No compatible devices found.") :
            data.ready && !selectedOnly && search ? matching.length + " of " + visible.length + " devices shown" : ""));
    updateBatch();
    if (focus) {
      var field = choiceField(focus.id, focus.field);
      if (field && !field.disabled) field.focus({ preventScroll: true });
    }
  }

  function reviewIssue() {
    const affected = draft.filter(changed);
    if (affected.length) {
      const more = affected.length > 1 ? " and " + (affected.length - 1) + " more" : "";
      return {
        message: "Discard edits for “" + (affected[0].name.trim() || affected[0].source.name) + "”" + more + "? Other selections stay.",
        label: "Clear affected selections",
        action: clearChangedDevices,
      };
    }
    if (!rooms.length) return { message: "Add a room to the Control4 project.",
      label: "Check for rooms", action: readState };
    if (!draft.length) return null;
    if (!options.catalog || !options.catalog.ready) return options.catalog && options.catalog.loading ? { message: "Wait for the device list to finish loading." } :
      { message: "Refresh the device list to review your selection.", label: "Refresh devices", action: findDevices };
    var issues = draft.filter(function (item) { return !roomIndex[item.room_id] || nameError(item.name.trim()); });
    if (!issues.length) {
      if (options.uniqueNames) {
        var names = new Set();
        for (const item of draft) {
          var key = item.room_id + "/" + nameKey(item.name);
          if (names.has(key)) return {
            message: "Choose different names for devices in the same room.",
            label: "Edit name", action: () => focusChoice(item.choice_id, "name")
          };
          names.add(key);
        }
      }
      return null;
    }
    var first = issues[0];
    if (first.source.resume) return {
      message: "Check the driver’s room in Composer, then refresh rooms.",
      label: "Refresh rooms", action: readState,
    };
    var field = roomIndex[first.room_id] ? "name" : "room_id";
    return {
      message: (field === "name" ? "Check the Control4 name for " : "Choose a room for ") + first.source.name +
        (issues.length > 1 ? " · " + issues.length + " to fix" : ""),
      label: "Fix selection",
      action: function () { focusChoice(first.choice_id, field); },
    };
  }

  function updateBatch() {
    var checking = options.checking && options.checking();
    var unassigned = draft.filter(function (item) { return !item.source.resume && !roomIndex[item.room_id]; });
    var showBatch = unassigned.length && rooms.length && !staleDraft();
    var roomSelected = !!roomIndex[el("bulk-room").value];
    var includesHidden = unassigned.some(function (item) { return !choiceField(item.choice_id, "room_id"); });
    var issue = reviewIssue();
    text("selected-count", draft.length ? draft.length + " selected" +
      (draft.length === batchLimit ? " (batch limit)" : "") : "No devices selected");
    el("clear").hidden = !draft.length;
    el("clear").disabled = !!options.pending;
    el("batch").hidden = !showBatch;
    el("batch").parentNode.classList.toggle("has-batch", !!showBatch);
    el("bulk-room").disabled = !!options.pending;
    el("assign-room").disabled = !roomSelected || !!options.pending;
    el("batch-scope").hidden = !showBatch || (!roomSelected && !includesHidden);
    text("batch-scope", includesHidden ? "Fills empty rooms across your selection, including hidden devices." :
      "Fills empty rooms for the selected devices.");
    el("review-issues").hidden = !!options.pending || !issue;
    text("review-blocker", issue && issue.message);
    el("fix-selection").hidden = !issue || !issue.action;
    text("fix-selection", issue && issue.label);
    el("review").disabled = !checking && (!draft.length || !!options.pending || !!issue);
    el("review").setAttribute("aria-disabled", checking ? "true" : "false");
    requestAnimationFrame(keepFocusVisible);
  }

  function selectChoice(id, selected) {
    if (!options.catalog || !options.catalog.ready || staleDraft()) return;
    if (selected && draft.length < batchLimit && !picked(id)) {
      var row = options.catalog.seen[id];
      if (!row || row.locked) return;
      var resume = row.resume || { family: row.family, room_id: matchingRoom(row.area), name: defaultName(row.name) };
      draft.push({
        choice_id: id, source: row, family: resume.family, room_id: resume.room_id, name: resume.name,
        revision: options.catalog.revision, scope: options.catalog.scope,
      });
    } else if (!selected) {
      draft = draft.filter(function (item) { return item.choice_id !== id; });
      if (!draft.length) {
        if (selectedOnly) {
          showAll();
          return;
        }
      }
    }
    renderPicker();
  }

  function focusReview() {
    if (!el("review").disabled) el("review").focus();
    else if (!el("fix-selection").hidden) el("fix-selection").focus();
    else if (staleDraft()) el("clear").focus();
    else (selectedOnly ? el("show-all") : el("search")).focus();
  }

  function showAll() {
    selectedOnly = false;
    renderPicker();
    el("search").focus();
  }

  el("toggle-existing").addEventListener("click", function () {
    showExisting = !showExisting;
    renderPicker();
  });
  el("search").addEventListener("input", function () {
    renderPicker();
  });
  el("choice-rows").addEventListener("change", function (event) {
    var field = event.target.dataset.field;
    if (!field) return;
    var id = event.target.closest("tr").dataset.choice;
    if (field === "checked") {
      selectChoice(id, event.target.checked);
    } else {
      var item = picked(id);
      if (!item || staleDraft()) return;
      if (field === "room_id") {
        item.room_id = roomIndex[event.target.value] ? Number(event.target.value) : null;
        event.target.setAttribute("aria-invalid", item.room_id ? "false" : "true");
      } else if (field === "family" && item.source.families.includes(event.target.value)) {
        item.family = event.target.value;
      }
      updateBatch();
    }
  });
  el("choice-rows").addEventListener("input", function (event) {
    if (event.target.dataset.field !== "name" || staleDraft()) return;
    var item = picked(event.target.closest("tr").dataset.choice);
    if (!item) return;
    item.name = event.target.value;
    event.target.setAttribute("aria-invalid", String(nameError(item.name.trim())));
    updateBatch();
  });
  el("bulk-room").addEventListener("change", updateBatch);
  el("assign-room").addEventListener("click", function () {
    var room = roomIndex[el("bulk-room").value];
    if (!room || options.pending || staleDraft()) return;
    draft.forEach(function (item) {
      if (!item.source.resume && !roomIndex[item.room_id]) item.room_id = room.id;
    });
    el("bulk-room").value = "";
    renderPicker();
    focusReview();
  });
  el("clear").addEventListener("click", function () {
    draft = [];
    text("addition-status", "");
    showAll();
  });
  el("show-all").addEventListener("click", showAll);
  el("fix-selection").addEventListener("click", function () {
    var issue = reviewIssue();
    if (!issue || !issue.action || options.pending) return;
    issue.action();
    if (issue.action === findDevices) focusReview();
  });
  el("picker").addEventListener("focusin", function () { requestAnimationFrame(keepFocusVisible); });
  window.addEventListener("resize", keepFocusVisible);

  return {
    destination: item => roomLabel(roomIndex[item.room_id]),
    render: renderPicker, setRooms, focusChoice, focusReview, nameError,
    get selected() { return draft.slice(); },
    reset() { draft = []; selectedOnly = false; },
    showResults() { selectedOnly = false; },
    remove(ids) {
      draft = draft.filter(item => !ids.has(item.choice_id));
      if (!draft.length) selectedOnly = false;
    },
    el, text
  };
}
