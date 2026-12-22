// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Playing the cast's sound in step with every other screen, the way multi-room speakers do it: each 10 ms frame
//! carries the time it is due (this computer's clock), the player knows when the next sample it writes will reach the
//! speaker (from the device's own position), and the difference is taken out by playing a touch faster or slower
//! (at most 0.2%, inaudible), never with gaps or dropped sound. Only a large error (the start, a gap in the network)
//! is fixed at once, with silence or by leaving sound out.
//! (The same as Omninput's own player and the Android and Apple TV apps.)

/// 48 kHz stereo, 16-bit: what odp L4 audio carries.
pub const RATE: i64 = 48_000;

/// Beyond this the error is fixed at once (silence put in, or sound left out).
const RESYNC_US: i64 = 15_000;
/// The most the speed changes: 0.2%, 2 ms a second.
const MAX_SKEW: f64 = 0.002;
/// How long an error takes to be taken out (seconds): long enough to be inaudible, short enough to follow drift.
const CORRECT_S: f64 = 2.0;

#[derive(Default)]
pub struct Playout {
    started: bool,
    /// The error, smoothed (microseconds; positive: sound would play late).
    err: f64,
    /// Where the resampler is between input samples.
    frac: f64,
    /// The last input sample (for interpolation across frames).
    prev: [f32; 2],
    /// Samples played through since the last resync.
    pub played: u64,
    /// Frames in a row whose error was beyond RESYNC_US.
    far: u32,
    /// An error still being eased out (microseconds; positive: the sound is late, so it is shortened).
    ease: i64,
    /// The device's rate against the shared clock, as learnt (a fraction: 0.001 is 0.1% slow).
    rate: f64,
}

/// What to write for one frame: silence first (samples), then these stereo samples.
#[derive(Debug, PartialEq)]
pub struct Out {
    pub silence: usize,
    pub samples: Vec<i16>,
}

impl Playout {
    /// One frame (interleaved stereo i16) due at `at_us` (0: as soon as possible), when the next sample written
    /// would reach the speaker at `lands_us`. None: leave the frame out (it is too late).
    pub fn frame(&mut self, pcm: &[i16], at_us: i64, lands_us: i64) -> Option<Out> {
        if at_us == 0 {
            self.started = true;
            return Some(self.resample(pcm, 1.0, 0));
        }
        let err = lands_us - at_us;
        // A device's own position reads noisily (a Mac's by up to 30 ms from one frame to the next): only an error
        // that lasts (5 frames in a row) is fixed at once; a single odd reading neither moves the sound nor its speed.
        if self.started && err.abs() > RESYNC_US {
            self.far += 1;
        } else {
            self.far = 0;
        }
        // Playing: a lasting error is eased out a little each frame (crate docs), never a gap or a jump.
        if self.started && self.far >= 5 {
            self.far = 0;
            self.ease += err;
        }
        if self.started && self.ease != 0 {
            // At most 5 ms a frame: each frame cross-faded with itself shifted (shorter when late, longer when early).
            let step = self.ease.clamp(-5_000, 5_000);
            self.ease -= step;
            let samples = (step.unsigned_abs() as usize * RATE as usize / 1_000_000).min(pcm.len() / 4);
            self.err = 0.0;
            let out = if step > 0 { shorten(pcm, samples) } else { lengthen(pcm, samples) };
            self.prev = last(pcm);
            self.played += (out.len() / 2) as u64;
            return Some(Out { silence: 0, samples: out });
        }
        if !self.started {
            self.far = 0;
            if err > 0 {
                // Starting late: start with the first frame that is still on time.
                return None;
            }
            self.started = true;
            self.err = 0.0;
            self.frac = 0.0;
            self.played = 0;
            self.rate = 0.0;
            self.prev = last(pcm);
            return Some(Out { silence: ((-err) * RATE / 1_000_000) as usize, samples: pcm.to_vec() });
        }
        // Smoothed, so a noisy device position doesn't wobble the speed.
        self.err += ((err.clamp(-RESYNC_US, RESYNC_US)) as f64 - self.err) * 0.1;
        let e = self.err / 1e6;
        // The device's own rate against the shared clock, learnt slowly (the integral), plus a share of the error
        // now (the proportional part). Late: play a touch faster (more input per output sample).
        // The lasting part builds up only while the speed isn't at its limit (building up while it is would carry the
        // correction on past zero).
        if (self.rate + e / CORRECT_S).abs() < MAX_SKEW {
            self.rate = (self.rate + e * 0.01 / CORRECT_S).clamp(-MAX_SKEW, MAX_SKEW);
        }
        let speed = 1.0 + (self.rate + e / CORRECT_S).clamp(-MAX_SKEW, MAX_SKEW);
        Some(self.resample(pcm, speed, 0))
    }

    /// Linear-interpolation resampling: `speed` input samples per output sample.
    fn resample(&mut self, pcm: &[i16], speed: f64, silence: usize) -> Out {
        let n = pcm.len() / 2;
        let at = |i: isize, c: usize, prev: [f32; 2]| -> f32 { if i < 0 { prev[c] } else { pcm[i as usize * 2 + c] as f32 } };
        let mut out = Vec::with_capacity(pcm.len() + 4);
        // Position in the input, from -1 (the previous frame's last sample) up to n - 1.
        let mut pos = self.frac - 1.0;
        while pos < (n as f64) - 1.0 {
            let i = pos.floor();
            let t = (pos - i) as f32;
            for c in 0..2 {
                let a = at(i as isize, c, self.prev);
                let b = at(i as isize + 1, c, self.prev);
                out.push((a + (b - a) * t).round().clamp(-32768.0, 32767.0) as i16);
            }
            pos += speed;
        }
        self.frac = pos - (n as f64 - 1.0);
        self.prev = last(pcm);
        self.played += (out.len() / 2) as u64;
        Out { silence, samples: out }
    }
}

/// The frame `s` samples shorter: it fades from itself into itself `s` samples on (no gap, no jump).
fn shorten(pcm: &[i16], s: usize) -> Vec<i16> {
    let n = pcm.len() / 2;
    let m = n - s;
    let mut out = Vec::with_capacity(m * 2);
    for i in 0..m {
        let w = i as f32 / m.max(1) as f32;
        for c in 0..2 {
            let (a, b) = (pcm[i * 2 + c] as f32, pcm[(i + s) * 2 + c] as f32);
            out.push((a * (1.0 - w) + b * w).round() as i16);
        }
    }
    out
}

/// The frame `s` samples longer: it fades from itself into itself `s` samples back (a little is heard twice, softly).
fn lengthen(pcm: &[i16], s: usize) -> Vec<i16> {
    let n = pcm.len() / 2;
    let mut out = Vec::with_capacity((n + s) * 2);
    for i in 0..n + s {
        for c in 0..2 {
            let v = if i < s {
                pcm[i * 2 + c] as f32
            } else if i < n {
                let w = (i - s) as f32 / (n - s).max(1) as f32;
                pcm[i * 2 + c] as f32 * (1.0 - w) + pcm[(i - s) * 2 + c] as f32 * w
            } else {
                pcm[(i - s) * 2 + c] as f32
            };
            out.push(v.round() as i16);
        }
    }
    out
}

fn last(pcm: &[i16]) -> [f32; 2] {
    let n = pcm.len();
    if n < 2 {
        return [0.0; 2];
    }
    [pcm[n - 2] as f32, pcm[n - 1] as f32]
}

#[cfg(test)]
mod tests {
    use super::*;

    fn frame(v: i16) -> Vec<i16> {
        vec![v; 960]
    }

    #[test]
    fn it_starts_with_the_silence_that_puts_the_first_frame_on_time() {
        let mut p = Playout::default();
        let o = p.frame(&frame(1), 1_030_000, 1_000_000).unwrap();
        assert_eq!(o.silence, 1440); // 30 ms
        assert_eq!(o.samples.len(), 960);
    }

    #[test]
    fn a_frame_already_late_at_the_start_is_left_out() {
        let mut p = Playout::default();
        assert_eq!(p.frame(&frame(1), 1_000_000, 1_010_000), None);
    }

    #[test]
    fn on_time_it_plays_frames_back_to_back_at_their_own_length() {
        let mut p = Playout::default();
        p.frame(&frame(1), 1_000_000, 1_000_000).unwrap();
        let mut total = 0;
        for k in 1..=100 {
            total += p.frame(&frame(1), 1_000_000 + k * 10_000, 1_000_000 + k * 10_000).unwrap().samples.len() / 2;
        }
        assert_eq!(total, 48_000);
    }

    #[test]
    fn late_sound_plays_a_touch_faster_and_catches_up_without_gaps() {
        let mut p = Playout::default();
        p.frame(&frame(1), 1_000_000, 1_000_000).unwrap();
        // The device runs 0.1% slow: every frame lands a little later than it should.
        let mut lands = 1_010_000f64;
        let mut worst_late = 0f64;
        for k in 1..=3000 {
            let at = 1_000_000 + k * 10_000;
            let o = p.frame(&frame(1), at, lands as i64).expect("never left out");
            assert_eq!(o.silence, 0, "no gaps");
            if k > 2000 {
                worst_late = worst_late.max((lands - at as f64).abs());
            }
            lands += o.samples.len() as f64 / 2.0 / 48_000.0 * 1e6 * 1.001;
        }
        // After 30 s the error is held well under a millisecond.
        assert!(worst_late < 1_000.0, "{worst_late} us");
    }

    #[test]
    fn a_noisy_device_position_neither_wobbles_the_speed_nor_drifts() {
        let mut p = Playout::default();
        p.frame(&frame(1), 1_000_000, 1_000_000).unwrap();
        let mut lands = 1_010_000f64;
        let mut seed = 7u64;
        let (mut worst, mut fastest, mut slowest) = (0f64, 0usize, usize::MAX);
        for k in 1..=6000 {
            seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            let noise = ((seed >> 33) % 6001) as f64 - 3000.0; // up to 3 ms either way
            let at = 1_000_000 + k * 10_000;
            let o = p.frame(&frame(1), at, (lands + noise) as i64).expect("never left out");
            assert_eq!(o.silence, 0);
            if k > 3000 {
                worst = worst.max((lands - at as f64).abs());
                fastest = fastest.max(o.samples.len());
                slowest = slowest.min(o.samples.len());
            }
            lands += o.samples.len() as f64 / 2.0 / 48_000.0 * 1e6 * 0.9995;
        }
        assert!(worst < 2_000.0, "{worst} us");
        // 480 samples a frame, give or take one or two (0.2% at most).
        assert!(fastest <= 964 && slowest >= 956, "{slowest}..{fastest}");
    }

    #[test]
    fn a_lasting_error_is_eased_out_without_a_gap() {
        let mut p = Playout::default();
        p.frame(&frame(1), 1_000_000, 1_000_000).unwrap();
        // The device is suddenly 60 ms early (frames due 60 ms after it would play them), and stays so until fixed.
        let mut lands = 1_010_000f64;
        let mut lengths = Vec::new();
        for k in 1..=60i64 {
            let at = 1_060_000 + k * 10_000;
            let o = p.frame(&frame(1), at, lands as i64).expect("never left out");
            assert_eq!(o.silence, 0, "no gaps");
            lengths.push(o.samples.len() / 2);
            lands += o.samples.len() as f64 / 2.0 / 48.0 * 1000.0;
        }
        // Lengthened by at most 5 ms (240 samples) a frame, then back to normal, the error gone.
        assert!(lengths.iter().all(|l| *l <= 480 + 240), "{lengths:?}");
        assert!(lengths.iter().any(|l| *l > 600));
        let at = 1_060_000 + 61 * 10_000;
        assert!((lands - at as f64).abs() < 3_000.0, "{} us off", lands - at as f64);
    }

    #[test]
    fn shortening_and_lengthening_keep_the_sound_continuous() {
        // A ramp: a cross-fade of a frame with itself shifted never jumps by more than the shift's slope allows.
        let ramp: Vec<i16> = (0..480).flat_map(|i| [i as i16 * 10, i as i16 * 10]).collect();
        for s in [0, 48, 240] {
            for out in [shorten(&ramp, s), lengthen(&ramp, s)] {
                let jumps = out.chunks(2).collect::<Vec<_>>().windows(2).map(|w| (w[1][0] - w[0][0]).abs()).max().unwrap();
                assert!(jumps <= 10 + (s as i16 * 10) / 200 + 30, "shift {s}: a jump of {jumps}");
            }
        }
    }

    #[test]
    fn single_odd_readings_are_ignored() {
        let mut p = Playout::default();
        p.frame(&frame(1), 1_000_000, 1_000_000).unwrap();
        for k in 1..=200i64 {
            // Every seventh reading is 30 ms off either way, as a Mac's are.
            let odd = if k % 7 == 0 { if k % 2 == 0 { 30_000 } else { -30_000 } } else { 0 };
            let o = p.frame(&frame(1), 1_000_000 + k * 10_000, 1_000_000 + k * 10_000 + odd).expect("never left out");
            assert_eq!(o.silence, 0, "frame {k}");
            assert!((o.samples.len() as i64 / 2 - 480).abs() <= 1, "frame {k}: {}", o.samples.len() / 2);
        }
    }
}
