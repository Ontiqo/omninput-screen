// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! The computer's sound (odp stream 1, 48 kHz stereo 16-bit; the receiver library has already decoded Opus) through
//! XAudio2. Each 10 ms frame is queued as it arrives; more than 120 ms waiting and the oldest are dropped, so the
//! sound never drifts far behind the picture.

use std::collections::VecDeque;
use windows::Win32::Media::Audio::XAudio2::*;
use windows::Win32::Media::Audio::{WAVEFORMATEX, WAVE_FORMAT_PCM};

pub struct Sound {
    _engine: IXAudio2,
    _master: IXAudio2MasteringVoice,
    voice: IXAudio2SourceVoice,
    /// Frames handed to XAudio2, kept alive until it has played them.
    held: VecDeque<Vec<u8>>,
}

// XAudio2 is free-threaded; the app uses it from one thread.
unsafe impl Send for Sound {}

impl Sound {
    pub fn new() -> Result<Sound, String> {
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
            Ok(Sound { _engine: engine, _master: master.ok_or("no output")?, voice, held: VecDeque::new() })
        }
    }

    /// One 10 ms frame (1920 bytes).
    pub fn play(&mut self, pcm: Vec<u8>) {
        unsafe {
            let mut state = XAUDIO2_VOICE_STATE::default();
            self.voice.GetState(&mut state, XAUDIO2_VOICE_NOSAMPLESPLAYED);
            // Frames XAudio2 has finished with can go.
            while self.held.len() > state.BuffersQueued as usize {
                self.held.pop_front();
            }
            if state.BuffersQueued >= 12 {
                let _ = self.voice.FlushSourceBuffers();
                return;
            }
            self.held.push_back(pcm);
            let data = self.held.back().unwrap();
            let buffer = XAUDIO2_BUFFER { AudioBytes: data.len() as u32, pAudioData: data.as_ptr(), ..Default::default() };
            let _ = self.voice.SubmitSourceBuffer(&buffer, None);
        }
    }
}
