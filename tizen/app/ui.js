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
    const [dx, dy] = PLACES[Math.floor(Date.now() / 300000) % PLACES.length];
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

  // Settings (SCREENS.md, "The settings panel"): pages of lines moved through with Up and Down, OK to choose, Back to
  // close or go back. The list's lines are in the page; Forget shows once a computer is paired here.
  let focus = 0, page = "menu", renaming = false, extra = {};
  const PAGES = ["menu", "about", "confirm", "rename"];
  const TITLES = { menu: "This screen", about: "About this screen", confirm: "", rename: "Rename this screen" };
  const visible = (el) => el.style.display !== "none";
  const items = () => Array.from(document.querySelectorAll("#" + page + " .item")).filter(visible);

  function showFocus() {
    items().forEach((el, i) => el.classList.toggle("focus", i === focus));
  }

  function go(to, title) {
    page = to;
    focus = 0;
    PAGES.forEach((p) => { $(p).style.display = p === to ? "" : "none"; });
    $("paneltitle").textContent = title || TITLES[to];
    $("panelhint").style.display = to === "rename" ? "none" : "";
    $("panelhint").textContent = to === "menu" ? "OK chooses · Back closes" : "OK chooses · Back goes back";
    showFocus();
  }

  function about() {
    const lines = [["Name", screenName], ["Address", address || "not on a network"]].concat(extra.about || []);
    $("aboutlines").innerHTML = lines.map(([k, v]) => "<div class=\"line\"><span>" + esc(k) + "</span>" + esc(v) + "</div>").join("");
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
    /** Opens the settings; `info`: { paired: computers paired here, about: [[label, value], ...] for About, at: the
     *  line to start on (its data-do) }. */
    openSettings(info) {
      extra = info || {};
      renaming = false;
      $("forgetitem").style.display = extra.paired > 0 ? "" : "none";
      $("settings").classList.add("open");
      go("menu");
      if (extra.at) {
        focus = Math.max(0, items().findIndex((el) => el.getAttribute("data-do") === extra.at));
        showFocus();
      }
    },
    closeSettings() {
      const input = $("newname");
      if (document.activeElement === input) input.blur();
      $("settings").classList.remove("open");
      renaming = false;
    },
    /** A key while the settings are open; `act(what, value)` does what was chosen. Returns true if it was used. */
    settingsKey(code, act) {
      const back = code === 10009 || code === 27 || code === 8;
      if (renaming) {
        // The TV's keyboard: Done (65376) or Enter keeps the name; Cancel (65385) or Back leaves it.
        if (code === 13 || code === 65376) {
          act(renaming, $("newname").value);
          ui.closeSettings();
        } else if (code === 65385 || back) {
          $("newname").blur();
          renaming = false;
          go("menu");
        }
        return true;
      }
      const list = items();
      if (code === 38) focus = (focus + list.length - 1) % list.length;
      else if (code === 40) focus = (focus + 1) % list.length;
      else if (back) {
        if (page === "menu") ui.closeSettings();
        else go("menu");
        return true;
      } else if (code === 13) {
        const el = list[focus];
        const what = el.getAttribute("data-do");
        if (what === "rename" || el.hasAttribute("data-hint")) {
          // Rename, or another line that takes typed text (data-hint: what to type).
          renaming = what;
          go("rename", what === "rename" ? TITLES.rename : el.textContent.replace(/…$/, ""));
          const input = $("newname");
          input.value = what === "rename" ? screenName : "";
          input.placeholder = el.getAttribute("data-hint") || "";
          input.focus();
        } else if (what === "about") {
          about();
          go("about");
        } else if (what === "forget") {
          const n = extra.paired || 0;
          $("confirmtext").textContent = "To show here again, each needs the PIN this screen shows.";
          go("confirm", n === 1 ? "Forget the computer paired here?" : "Forget the " + n + " computers paired here?");
          // Cancel first: forgetting can't be undone.
          focus = 1;
          showFocus();
        } else if (what === "cancel" || what === "back") {
          go("menu");
        } else if (what === "close") {
          ui.closeSettings();
        } else {
          act(what === "forgetyes" ? "forget" : what);
          ui.closeSettings();
        }
        return true;
      } else return false;
      showFocus();
      return true;
    },
    renaming: () => !!renaming,
    /** The pointer is over `el`: if it is one of the settings' lines, that line takes the focus. True if it was. */
    settingsPoint(el) {
      const i = items().indexOf(el && el.closest ? el.closest(".item") : null);
      if (i < 0) return false;
      if (i !== focus) { focus = i; showFocus(); }
      return true;
    },
    /** The footer's first part, when "Add it by address" doesn't fit (a TV that dials the computers itself). */
    notListed(html) { notListedHtml = html; steps(); },
  };
  return ui;
})();
