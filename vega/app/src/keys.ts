// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The remote and game controllers as ODP sends them: keys as USB HID usages (page 7), mapped as the other screen apps
// map them (Back is Escape on the computer, play/pause is Space), and controllers as odp's pad bits. A keyboard plugged
// into the TV isn't passed on yet: Vega's key listener (useAddKeyEventListenerCallback) stops the app's JavaScript in
// the Vega Virtual Device (SDK 2.0.15159, December 2026); see vega/README.md.

/** The remote's buttons (Vega's TV events) as HID usages. */
const REMOTE: Record<string, number> = {
  up: 0x52, down: 0x51, left: 0x50, right: 0x4f, select: 0x28, enter: 0x28, back: 0x29,
  playpause: 0x2c, pause: 0x2c, skip_backward: 0x50, skip_forward: 0x4f, rewind: 0x50, forward: 0x4f,
  page_up: 0x4b, page_down: 0x4e, channel_up: 0x4b, channel_down: 0x4e,
  num_0: 0x27, num_1: 0x1e, num_2: 0x1f, num_3: 0x20, num_4: 0x21, num_5: 0x22, num_6: 0x23, num_7: 0x24,
  num_8: 0x25, num_9: 0x26,
};

export function remoteUsage(eventType: string): number | undefined {
  return REMOTE[eventType];
}

/** odp's controller bits (the same as Apple TV's Pads.swift). */
const PAD_BITS: Record<string, number> = {
  action_btn_a: 1, action_btn_b: 2, action_btn_x: 4, action_btn_y: 8,
  left_upper_trigger_btn_tl: 16, right_upper_trigger_btn_tr: 32, left_menu_btn_select: 64, right_menu_btn_start: 128,
  left_stick_btn_thumbl: 256, right_stick_btn_thumbr: 512,
  dpad_btn_up: 1024, dpad_btn_down: 2048, dpad_btn_left: 4096, dpad_btn_right: 8192,
};

export type PadState = {buttons: number; lt: number; rt: number; lx: number; ly: number; rx: number; ry: number};

export const restingPad = (): PadState => ({buttons: 0, lt: 0, rt: 0, lx: 0, ly: 0, rx: 0, ry: 0});

type GamepadEvent = {
  eventType: string;
  eventKeyAction?: number;
  axis?: {
    left_stick_x?: number;
    left_stick_y?: number;
    right_stick_x?: number;
    right_stick_y?: number;
    left_lower_trigger?: number;
    right_lower_trigger?: number;
    dpad_x?: number;
    dpad_y?: number;
  };
};

const stick = (v: number | undefined) => Math.round(Math.max(-1, Math.min(1, v ?? 0)) * 32767);
const trigger = (v: number | undefined) => Math.round(Math.max(0, Math.min(1, v ?? 0)) * 255);

/** A controller's state after one of Vega's gamepad events. Vega's sticks are down positive (Linux evdev); ODP's are up
 *  positive. */
export function padEvent(s: PadState, e: GamepadEvent): PadState {
  const next = {...s};
  if (e.eventType === 'axis' && e.axis) {
    const a = e.axis;
    if (a.left_stick_x !== undefined) next.lx = stick(a.left_stick_x);
    if (a.left_stick_y !== undefined) next.ly = -stick(a.left_stick_y);
    if (a.right_stick_x !== undefined) next.rx = stick(a.right_stick_x);
    if (a.right_stick_y !== undefined) next.ry = -stick(a.right_stick_y);
    if (a.left_lower_trigger !== undefined) next.lt = trigger(a.left_lower_trigger);
    if (a.right_lower_trigger !== undefined) next.rt = trigger(a.right_lower_trigger);
    // A D-pad that reports as a hat.
    if (a.dpad_x !== undefined || a.dpad_y !== undefined) {
      next.buttons &= ~(1024 | 2048 | 4096 | 8192);
      if ((a.dpad_y ?? 0) < -0.5) next.buttons |= 1024;
      if ((a.dpad_y ?? 0) > 0.5) next.buttons |= 2048;
      if ((a.dpad_x ?? 0) < -0.5) next.buttons |= 4096;
      if ((a.dpad_x ?? 0) > 0.5) next.buttons |= 8192;
    }
    return next;
  }
  const down = e.eventKeyAction === 0;
  if (e.eventType === 'left_lower_trigger_btn_tl2') next.lt = down ? 255 : 0;
  else if (e.eventType === 'right_lower_trigger_btn_tr2') next.rt = down ? 255 : 0;
  else {
    const bit = PAD_BITS[e.eventType];
    if (bit === undefined) return s;
    next.buttons = down ? next.buttons | bit : next.buttons & ~bit;
  }
  return next;
}
