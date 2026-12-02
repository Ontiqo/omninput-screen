// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The resting screen and this screen's settings (the page's part of screen.js's `ui`).
"use strict";

const Ui = (() => {
  const $ = (id) => document.getElementById(id);
  // The drift's places, in the 1280 x 720 layout's units (as the Android and Xbox apps').
  const PLACES = [[0, 0], [10, 4], [14, -6], [4, -12], [-8, -10], [-14, 0], [-10, 10], [2, 12]];
  const DIM_AFTER_MS = 10 * 60000;
  let screenName = "", address = "", pin = null, room = false, quietSince = Date.now(), notListedHtml = "";

  const esc = (s) => String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");

  function fit() {
    const k = Math.min(innerWidth / 1280, innerHeight / 720);
    const stage = $("stage");
    stage.style.transform = "scale(" + k + ")";
    stage.style.left = Math.round((innerWidth - 1280 * k) / 2) + "px";
    stage.style.top = Math.round((innerHeight - 720 * k) / 2) + "px";
  }

  function clock() {
    const now = new Date();
    let text;
    try {
      text = now.toLocaleTimeString([], { hour: "numeric", minute: "2-digit" });
    } catch (_) {
      text = now.getHours() + ":" + String(now.getMinutes()).padStart(2, "0");
    }
    $("clock").textContent = text;
  }

  function drift() {
    const [dx, dy] = PLACES[Math.floor(Date.now() / 60000) % PLACES.length];
    $("drift").style.transform = "translate(" + dx + "px," + dy + "px)";
    $("resting").classList.toggle("dim", Date.now() - quietSince > DIM_AFTER_MS);
  }

  function steps() {
    if (pin) {
      $("step").innerHTML = "Type this PIN on the computer:";
      $("pin").textContent = pin.slice(0, 3) + " " + pin.slice(3);
    } else {
      $("step").innerHTML = "Choose <b>" + esc(screenName || "this screen") + "</b>. Press <b>OK</b> here if it asks for a PIN.";
      $("pin").textContent = "";
    }
    const hold = "Press <b>&#9660;</b> for this screen's settings";
    // As the Android and Apple TV apps say it.
    $("lead").textContent = room ? "Meeting room" : "This screen is";
    $("footer").innerHTML = notListedHtml ? notListedHtml + " · " + hold : address ? "Not listed? Add it by address: <b>" + esc(address) + "</b> · " + hold : hold;
  }

  // Settings: a short list moved through with Up and Down, OK to choose, Back to close.
  let focus = 0, renaming = false;
  const items = () => Array.from(document.querySelectorAll("#menu .item"));

  function showFocus() {
    items().forEach((el, i) => el.classList.toggle("focus", i === focus));
  }

  const ui = {
    init() {
      fit();
      addEventListener("resize", fit);
      clock();
      setInterval(clock, 15000);
      drift();
      setInterval(drift, 30000);
      steps();
    },
    name(n) { screenName = n; $("name").textContent = n; steps(); },
    pin(p) { pin = p; steps(); },
    address(a) { address = a; steps(); },
    problem(text) { $("problem").textContent = text || ""; },
    room(on) {
      room = !!on;
      $("roomitem").textContent = room ? "Stop being a meeting room's screen" : "Make this a meeting room's screen";
      steps();
    },
    showing(on) {
      document.body.classList.toggle("showing", on);
      if (on) ui.closeSettings();
    },
    /** Someone did something here: bright again. */
    wake() {
      quietSince = Date.now();
      $("resting").classList.remove("dim");
    },
    settingsOpen: () => $("settings").classList.contains("open"),
    openSettings() {
      focus = 0;
      renaming = false;
      $("menu").style.display = "";
      $("rename").style.display = "none";
      $("settings").classList.add("open");
      showFocus();
    },
    closeSettings() {
      const input = $("newname");
      if (document.activeElement === input) input.blur();
      $("settings").classList.remove("open");
      renaming = false;
    },
    /** A key while the settings are open; `act(what, value)` does what was chosen. Returns true if it was used. */
    settingsKey(code, act) {
      if (renaming) {
        // The TV's keyboard: Done (65376) or Enter keeps the name; Cancel (65385) or Back leaves it.
        if (code === 13 || code === 65376) {
          act(renaming, $("newname").value);
          ui.closeSettings();
        } else if (code === 65385 || code === 10009 || code === 27) {
          ui.closeSettings();
        }
        return true;
      }
      const list = items();
      if (code === 38) focus = (focus + list.length - 1) % list.length;
      else if (code === 40) focus = (focus + 1) % list.length;
      else if (code === 10009 || code === 27 || code === 8) { ui.closeSettings(); return true; }
      else if (code === 13) {
        const what = list[focus].getAttribute("data-do");
        // Rename, or another item that takes typed text (data-hint: what to type).
        if (what === "rename" || list[focus].hasAttribute("data-hint")) {
          renaming = what;
          $("menu").style.display = "none";
          $("rename").style.display = "";
          const input = $("newname");
          input.value = what === "rename" ? screenName : "";
          input.placeholder = list[focus].getAttribute("data-hint") || "";
          input.focus();
        } else {
          act(what);
          ui.closeSettings();
        }
        return true;
      } else return false;
      showFocus();
      return true;
    },
    renaming: () => !!renaming,
    /** The footer's first part, when "Add it by address" doesn't fit (a TV that dials the computers itself). */
    notListed(html) { notListedHtml = html; steps(); },
  };
  return ui;
})();
