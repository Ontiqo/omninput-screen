// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// One computer's picture: a Vega W3C Media VideoPlayer on a Media Source, fed the fragmented MP4 the receiver module
// makes, and held to the shared clock the way odp's web page holds its <video> (odp/web/page/mse.js): media time t
// plays at t0 + t on this TV's clock, a little faster or slower to stay there, a jump when far off.
import {MediaSource, VideoPlayer} from '@amazon-devices/react-native-w3cmedia';
import type {Segment} from './media';

export type PictureEvents = {
  /** The delay from capture to the picture, in microseconds (reported to the computer every 5 s). */
  delay: (us: number) => void;
  /** The player can't use what it was given: ask the computer for a key frame. */
  failed: () => void;
  /** A line for the device's log (the player's state now and then, and what went wrong). */
  note: (text: string) => void;
};

export class Picture {
  readonly player = new VideoPlayer();
  private source: MediaSource | null = null;
  private buffer: any = null;
  private queue: Uint8Array[] = [];
  private codec = '';
  private t0Us = 0;
  private behind = 0;
  private ready: Promise<void>;
  private timer: ReturnType<typeof setInterval> | null = null;
  private surface: string | null = null;
  private delays: number[] = [];
  private reported = 0;
  private closed = false;

  constructor(private events: PictureEvents) {
    this.ready = this.player.initialize().then(() => {
      this.player.muted = true; // the receiver module plays the sound
      this.player.autoplay = false;
    });
    this.timer = setInterval(() => this.keepTime(), 250);
  }

  /** The surface it shows on (KeplerVideoSurfaceView). */
  attach(handle: string) {
    this.surface = handle;
    this.ready.then(() => {
      if (this.closed) return;
      this.player.setSurfaceHandle(handle);
      this.player.play();
    });
  }

  detach(handle: string) {
    if (this.surface === handle) this.surface = null;
    this.ready.then(() => this.player.clearSurfaceHandle(handle));
  }

  push(s: Segment) {
    if (this.closed) return;
    if (s.codec) {
      // A new init segment: a new codec needs its own source buffer; the same codec takes it in the same one.
      if (this.buffer && s.codec.split('.')[0] !== this.codec.split('.')[0]) this.reset();
      this.codec = s.codec;
      if (!this.source) this.open();
    }
    if (!this.codec) return;
    this.t0Us = s.t0Us;
    this.queue.push(s.bytes.slice());
    if (s.capturedUs > 0) this.noteDelay(Date.now() * 1000 - s.capturedUs + Math.round(this.behind * 1e6));
    this.pump();
  }

  close() {
    this.closed = true;
    if (this.timer) clearInterval(this.timer);
    this.timer = null;
    this.queue = [];
    this.ready.then(() => {
      try {
        if (this.surface) this.player.clearSurfaceHandle(this.surface);
        this.player.pause();
      } catch {}
      this.player.deinitialize().catch(() => {});
    });
  }

  private open() {
    const source = new MediaSource();
    this.source = source;
    source.addEventListener('sourceopen', () => {
      if (this.source !== source || this.closed) return;
      try {
        this.buffer = source.addSourceBuffer(`video/mp4; codecs="${this.codec}"`);
        this.buffer.mode = 'segments';
        this.buffer.addEventListener('updateend', () => this.pump());
        this.buffer.addEventListener('error', () => this.fail('the source buffer'));
        this.events.note('playing ' + this.codec);
        this.pump();
      } catch (e) {
        this.fail(e);
      }
    });
    this.ready.then(() => {
      if (this.source === source && !this.closed) this.player.srcObject = source;
    });
  }

  private reset() {
    this.queue = [];
    this.buffer = null;
    this.source = null;
  }

  private fail(why?: unknown) {
    this.events.note('picture failed: ' + String(why));
    this.reset();
    this.codec = '';
    this.events.failed();
  }

  private pump() {
    const b = this.buffer;
    if (!b || b.updating || !this.queue.length) return;
    try {
      b.appendBuffer(this.queue.shift()!);
    } catch (e) {
      this.fail(e);
    }
  }

  private keepTime() {
    const p = this.player as any;
    if (!this.t0Us || !p.buffered || !p.buffered.length) return;
    try {
      const want = (Date.now() * 1000 - this.t0Us) / 1e6;
      const off = p.currentTime - want;
      const start = p.buffered.start(0);
      const end = p.buffered.end(p.buffered.length - 1);
      // Only a large error moves the playhead (Vega's player keeps readyState at 1 while it plays, so it can't be
      // the reason: every seek flushes its pipeline).
      if (Math.abs(off) > 0.5) p.currentTime = Math.max(start, Math.min(want, end - 0.02));
      else p.playbackRate = off > 0.02 ? 0.95 : off < -0.02 ? 1.05 : 1;
      if (p.paused && this.surface) p.play();
      this.behind = Math.max(0, -off);
      // Keep the buffer short.
      const b = this.buffer;
      if (b && !b.updating && p.currentTime > 10) b.remove(0, p.currentTime - 5);
    } catch {}
  }

  private noteDelay(us: number) {
    this.delays.push(us);
    if (this.delays.length > 300) this.delays.splice(0, 150);
    const now = Date.now();
    if (now - this.reported >= 5000 && this.delays.length >= 10) {
      const sorted = [...this.delays].sort((a, b) => a - b);
      this.events.delay(sorted[sorted.length >> 1]);
      this.reported = now;
      const p = this.player as any;
      try {
        const b = p.buffered;
        const range = b && b.length ? `${b.start(0).toFixed(2)}-${b.end(b.length - 1).toFixed(2)}` : 'none';
        this.events.note(`player: ready ${p.readyState}, at ${Number(p.currentTime).toFixed(2)}, buffered ${range}, ` +
          `paused ${p.paused}, rate ${p.playbackRate}, surface ${this.surface ? 'yes' : 'no'}`);
      } catch (e) {
        this.events.note('player state: ' + String(e));
      }
    }
  }
}
