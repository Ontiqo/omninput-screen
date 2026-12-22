// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! The computer's sound (odp stream 1, 48 kHz stereo 16-bit; the receiver library has already decoded Opus) through
//! XAudio2, on a thread of its own: each 10 ms frame at its time, in step with the picture and every other screen
//! (crate::playout).

use std::collections::VecDeque;
use std::sync::mpsc::{Receiver, RecvTimeoutError, Sender};
use std::time::Duration;
use windows::Win32::Media::Audio::XAudio2::*;
use windows::Win32::Media::Audio::{WAVEFORMATEX, WAVE_FORMAT_PCM};

pub struct Sound {
    tx: Sender<Option<(Vec<u8>, i64)>>,
}

struct Output {
    engine: IXAudio2,
    _master: IXAudio2MasteringVoice,
    voice: IXAudio2SourceVoice,
    /// What XAudio2 was handed, kept until it has played it.
    held: VecDeque<Vec<i16>>,
    /// Samples handed over so far.
    written: u64,
}

// XAudio2 is free-threaded; each is used from one thread.
unsafe impl Send for Output {}

fn now_us() -> i64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_micros() as i64).unwrap_or(0)
}

impl Output {
    fn new() -> Result<Output, String> {
        unsafe {
            let mut engine = None;
            XAudio2CreateWithVersionInfo(&mut engine, 0, XAUDIO2_DEFAULT_PROCESSOR, 0).map_err(|e| format!("XAudio2: {e}"))?;
            let engine = engine.ok_or("no XAudio2")?;
            let mut master = None;
            engine.CreateMasteringVoice(&mut master, 2, 48_000, 0, None, None, Default::default()).map_err(|e| format!("sound output: {e}"))?;
            let format = WAVEFORMATEX { wFormatTag: WAVE_FORMAT_PCM as u16, nChannels: 2, nSamplesPerSec: 48_000, nAvgBytesPerSec: 48_000 * 4, nBlockAlign: 4, wBitsPerSample: 16, cbSize: 0 };
            let mut voice = None;
            engine.CreateSourceVoice(&mut voice, &format, 0, 2.0, None, None, None).map_err(|e| format!("sound voice: {e}"))?;
            let voice = voice.ok_or("no voice")?;
            voice.Start(0, 0).map_err(|e| format!("sound: {e}"))?;
            Ok(Output { engine, _master: master.ok_or("no output")?, voice, held: VecDeque::new(), written: 0 })
        }
    }

    /// Samples waiting to be played.
    fn waiting(&mut self) -> u64 {
        let mut state = XAUDIO2_VOICE_STATE::default();
        unsafe { self.voice.GetState(&mut state, 0) };
        while self.held.len() > state.BuffersQueued as usize {
            self.held.pop_front();
        }
        self.written.saturating_sub(state.SamplesPlayed)
    }

    /// When the next sample handed over reaches the speaker (microseconds since 1970).
    fn lands(&mut self) -> i64 {
        let waiting = self.waiting();
        let mut p = XAUDIO2_PERFORMANCE_DATA::default();
        unsafe { self.engine.GetPerformanceData(&mut p) };
        now_us() + (waiting + p.CurrentLatencyInSamples as u64) as i64 * 1_000_000 / 48_000
    }

    fn write(&mut self, samples: Vec<i16>) {
        if samples.is_empty() {
            return;
        }
        self.held.push_back(samples);
        let data = self.held.back().unwrap();
        let buffer = XAUDIO2_BUFFER { AudioBytes: data.len() as u32 * 2, pAudioData: data.as_ptr() as *const u8, ..Default::default() };
        let n = data.len() as u64 / 2;
        if unsafe { self.voice.SubmitSourceBuffer(&buffer, None) }.is_ok() {
            self.written += n;
        } else {
            self.held.pop_back();
        }
    }
}

impl Sound {
    pub fn new() -> Result<Sound, String> {
        let out = Output::new()?;
        let (tx, rx) = std::sync::mpsc::channel();
        std::thread::spawn(move || run(out, rx));
        Ok(Sound { tx })
    }

    /// One 10 ms frame (1920 bytes) due at `at_us` on this console's clock (0: as soon as possible).
    pub fn play(&mut self, pcm: Vec<u8>, at_us: i64) {
        let _ = self.tx.send(Some((pcm, at_us)));
    }

    /// Drops what waits (another computer's sound, or none).
    pub fn stop(&mut self) {
        let _ = self.tx.send(None);
    }
}

fn run(mut out: Output, rx: Receiver<Option<(Vec<u8>, i64)>>) {
    let mut queue: VecDeque<(Vec<u8>, i64)> = VecDeque::new();
    let mut playout = crate::playout::Playout::default();
    loop {
        let mut next = match rx.recv_timeout(Duration::from_millis(5)) {
            Ok(m) => Some(m),
            Err(RecvTimeoutError::Timeout) => None,
            Err(RecvTimeoutError::Disconnected) => return,
        };
        while let Some(m) = next {
            match m {
                Some(f) => queue.push_back(f),
                None => {
                    queue.clear();
                    playout = Default::default();
                }
            }
            next = rx.try_recv().ok();
        }
        // More than a second waiting means nothing is playing it: the newest is kept.
        while queue.len() > 100 {
            queue.pop_front();
        }
        // Up to 60 ms ahead of the speaker, so a correction is soon heard.
        while out.waiting() < 2_880 {
            let Some((pcm, at)) = queue.front() else { break };
            let lands = out.lands();
            // The first frame waits here until it's nearly due.
            if *at > lands + 60_000 && out.waiting() == 0 {
                playout = Default::default();
                break;
            }
            let samples: Vec<i16> = pcm.chunks_exact(2).map(|b| i16::from_le_bytes([b[0], b[1]])).collect();
            let at = *at;
            queue.pop_front();
            if let Some(o) = playout.frame(&samples, at, lands) {
                out.write(vec![0; o.silence.min(48_000) * 2]);
                out.write(o.samples);
            }
        }
    }
}
