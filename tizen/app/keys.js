// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The remote's keys (and a keyboard plugged into the TV) as USB HID usages (page 7), the way ODP sends keys (L6),
// mapped as the other screen apps map them: Back is Escape on the computer, play/pause is Space.
"use strict";

const Keys = (() => {
  // A keyboard: by KeyboardEvent.code.
  const byCode = {};
  "ABCDEFGHIJKLMNOPQRSTUVWXYZ".split("").forEach((c, i) => (byCode["Key" + c] = 0x04 + i));
  "1234567890".split("").forEach((c, i) => (byCode["Digit" + c] = 0x1e + i));
  Object.assign(byCode, { Enter: 0x28, Escape: 0x29, Backspace: 0x2a, Tab: 0x2b, Space: 0x2c, Minus: 0x2d,
    Equal: 0x2e, BracketLeft: 0x2f, BracketRight: 0x30, Backslash: 0x31, Semicolon: 0x33, Quote: 0x34,
    Backquote: 0x35, Comma: 0x36, Period: 0x37, Slash: 0x38, CapsLock: 0x39, Delete: 0x4c, Home: 0x4a, End: 0x4d,
    PageUp: 0x4b, PageDown: 0x4e, ArrowRight: 0x4f, ArrowLeft: 0x50, ArrowDown: 0x51, ArrowUp: 0x52,
    NumpadEnter: 0x58, ControlLeft: 0xe0, ShiftLeft: 0xe1, AltLeft: 0xe2, MetaLeft: 0xe3, ControlRight: 0xe4,
    ShiftRight: 0xe5, AltRight: 0xe6, MetaRight: 0xe7 });
  for (let i = 1; i <= 12; i++) byCode["F" + i] = 0x39 + i;

  // The remote: by keyCode (Samsung's TV key codes; LG's Back is 461).
  const byKeyCode = { 37: 0x50, 38: 0x52, 39: 0x4f, 40: 0x51, 13: 0x28, 10009: 0x29, 461: 0x29, 8: 0x2a, 27: 0x29,
    10252: 0x2c, 415: 0x2c, 19: 0x2c, 427: 0x4b, 428: 0x4e };
  for (let d = 1; d <= 9; d++) byKeyCode[48 + d] = 0x1e + d - 1;
  byKeyCode[48] = 0x27;

  // Keys the TV keeps for itself unless the app asks for them.
  const REGISTER = ["MediaPlayPause", "MediaPlay", "MediaPause", "ChannelUp", "ChannelDown",
    "0", "1", "2", "3", "4", "5", "6", "7", "8", "9"];

  return {
    register() {
      try {
        if (window.tizen && tizen.tvinputdevice) {
          if (tizen.tvinputdevice.registerKeyBatch) tizen.tvinputdevice.registerKeyBatch(REGISTER);
          else REGISTER.forEach((k) => { try { tizen.tvinputdevice.registerKey(k); } catch (_) {} });
        }
      } catch (_) {}
    },
    /** The HID usage for a key event, or undefined. */
    usage(e) {
      return (e.code && byCode[e.code]) || byKeyCode[e.keyCode];
    },
    modifiers(e) {
      return (e.ctrlKey ? 1 : 0) | (e.shiftKey ? 2 : 0) | (e.altKey ? 4 : 0) | (e.metaKey ? 8 : 0);
    },
    BACK: 10009,
  };
})();
