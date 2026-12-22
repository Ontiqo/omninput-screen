// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// odp's reference receiver on Vega OS (kepler/turbo-modules/OdpReceiver.cpp over vega/native): it listens for
// computers, pairs, keeps the shared clock, plays the sound itself, and hands the pictures over as fragmented MP4 for
// Media Source. Events come as "odp" (a JSON string: listening, pin, paired, started, stopped, renamed, problem, ...)
// and "media" (pictures are waiting: call take()).
import type {KeplerTurboModule} from '@amazon-devices/keplerscript-turbomodule-api';
import {TurboModuleRegistry} from '@amazon-devices/keplerscript-turbomodule-api';

export interface OdpReceiver extends KeplerTurboModule {
  getConstants: () => {};
  /** Starts the receiver: its files in `dir`, `caps` its hello.caps as JSON. The info JSON
   *  ({port, fingerprint, name, hosts}), or "" when it couldn't start (a "problem" event says why). */
  start: (dir: string, name: string, caps: string) => string;
  info: () => string;
  pairing: (open: boolean) => void;
  room: (on: boolean) => void;
  rename: (name: string) => void;
  forget: (id: string) => void;
  /** A key as a USB HID usage (page 7); modifiers: 1 Ctrl, 2 Shift, 4 Alt, 8 Meta. */
  key: (usage: number, down: boolean, modifiers: number) => void;
  /** A game controller's whole state (ODP 1.1): buttons as odp's bits, triggers 0..255, sticks -32767..32767 (up +). */
  pad: (index: number, buttons: number, lt: number, rt: number, lx: number, ly: number, rx: number, ry: number) => void;
  controllersTaken: () => boolean;
  focus: (slot: number) => void;
  end: (slot: number) => void;
  /** When a computer's sound plays, for this screen's panel: {later_ms, live, grouped, earliest_ms} as JSON. */
  timing: (slot: number) => string;
  /** Moves a computer's sound (ms, below zero earlier), kept for it; what it became. */
  setLater: (slot: number, ms: number) => number;
  /** In step with other screens showing the same, or as soon as it comes; kept for that computer. */
  setInStep: (slot: number, on: boolean) => void;
  decoderFailed: (slot: number) => void;
  latency: (slot: number, videoUs: number) => void;
  /** Whose sound plays (the focused tile's slot). */
  sound: (slot: number) => void;
  /** The pictures waiting, as records: kind u8 (1), slot u32, key u8, t0 (µs, f64), captured (µs, f64), codec length
   *  u8 and codec (ASCII, when an init segment starts the bytes), length u32, bytes. Little-endian. */
  take: () => ArrayBuffer;
  /** This TV's IPv4 address ("" without a network). */
  address: () => string;
  /** Announces the screen on multicast DNS; false when the app can't use it. */
  announce: (name: string, fingerprint: string, port: number, paired: boolean) => boolean;
  /** A line in the device's log (JavaScript's own console doesn't reach it). */
  note: (text: string) => void;
}

export default TurboModuleRegistry.getEnforcing<OdpReceiver>('OdpReceiver');
