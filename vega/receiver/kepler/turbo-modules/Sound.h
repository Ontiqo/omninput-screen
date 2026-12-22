// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

#pragma once

#include <condition_variable>
#include <cstdint>
#include <deque>
#include <mutex>
#include <thread>
#include <vector>

namespace OdpReceiverTurboModule {

/// The cast's sound through Vega's audio server (an AudioStream playback, 48 kHz stereo 16-bit, with audio focus as
/// media): each 10 ms frame the receiver hands over is due at a time on this TV's clock; it is heard
/// then (Playout), so the sound stays with the picture and the group.
class Sound {
public:
  Sound();
  ~Sound();
  /// Interleaved 16-bit PCM due at `playAtUs` (0: as soon as possible).
  void push(const uint8_t* pcm, size_t len, int64_t playAtUs);
  /// Drops what waits (another computer's sound, or none).
  void stop();
  /// The stream's latency to the speaker as the system states it (0 when unknown or no stream).
  int64_t outputLatencyUs() const { return latencyUs_; }

private:
  struct Frame {
    std::vector<uint8_t> pcm;
    int64_t at;
  };
  void run();
  struct Impl;
  Impl* impl_ = nullptr;
  std::mutex lock_;
  std::condition_variable wake_;
  std::deque<Frame> frames_;
  bool quit_ = false;
  /// The next frame starts afresh (after `stop`).
  bool fresh_ = false;
  int64_t latencyUs_ = 0;
  std::thread thread_;
};

}  // namespace OdpReceiverTurboModule
