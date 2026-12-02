// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The pictures the receiver module hands over (OdpReceiver.take()): fragmented MP4 for each tile's Media Source.

export type Segment = {
  slot: number;
  key: boolean;
  /** Where media time 0 is on this TV's clock (Unix microseconds). */
  t0Us: number;
  /** When the computer captured it (Unix microseconds on this TV's clock; 0 unknown). */
  capturedUs: number;
  /** The MSE codec when the bytes start with a new init segment, else "". */
  codec: string;
  bytes: Uint8Array;
};

/** The records of one take(): kind u8 (1), slot u32, key u8, t0 f64, captured f64, codec length u8, codec, length
 *  u32, bytes; little-endian. */
export function parse(buffer: ArrayBuffer): Segment[] {
  const out: Segment[] = [];
  const dv = new DataView(buffer);
  const u8 = new Uint8Array(buffer);
  let i = 0;
  while (i + 23 <= buffer.byteLength) {
    const kind = dv.getUint8(i);
    if (kind !== 1) break;
    const slot = dv.getUint32(i + 1, true);
    const key = dv.getUint8(i + 5) === 1;
    const t0Us = dv.getFloat64(i + 6, true);
    const capturedUs = dv.getFloat64(i + 14, true);
    const codecLen = dv.getUint8(i + 22);
    let at = i + 23;
    let codec = '';
    for (let k = 0; k < codecLen; k++) codec += String.fromCharCode(u8[at + k]);
    at += codecLen;
    if (at + 4 > buffer.byteLength) break;
    const len = dv.getUint32(at, true);
    at += 4;
    if (at + len > buffer.byteLength) break;
    out.push({slot, key, t0Us, capturedUs, codec, bytes: u8.subarray(at, at + len)});
    i = at + len;
  }
  return out;
}
