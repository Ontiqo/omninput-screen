// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

#pragma once

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <vector>

namespace OdpReceiverTurboModule {

/// Playing the cast's sound in step with every other screen (the same as the Android, Apple TV, Xbox and web apps'):
/// each 10 ms frame is due at a time, the player knows when the next sample it writes reaches the speaker, and the
/// difference is taken out by playing a touch faster or slower (at most 0.2%), a lasting one over 15 ms by cross-fading
/// frames with themselves shifted (up to 5 ms a frame): no gap, no jump.
class Playout {
public:
  /// One frame (interleaved stereo) due at `at` (0: as soon as possible) when the next sample would be heard at
  /// `lands` (microseconds). False: leave it out. `silence`: samples of silence first.
  bool frame(const std::vector<int16_t>& pcm, int64_t at, int64_t lands, size_t& silence, std::vector<int16_t>& out) {
    silence = 0;
    if (at == 0) {
      started_ = true;
      out = pcm;
      return true;
    }
    const int64_t e = lands - at;
    far_ = started_ && std::llabs(e) > kResync ? far_ + 1 : 0;
    if (started_ && far_ >= 5) {
      far_ = 0;
      ease_ += e;
    }
    if (started_ && ease_ != 0) {
      const int64_t step = std::clamp<int64_t>(ease_, -5000, 5000);
      ease_ -= step;
      err_ = 0;
      const size_t s = std::min<size_t>(size_t(std::llabs(step) * 48 / 1000), pcm.size() / 2 - 1);
      out = step > 0 ? shorten(pcm, s) : lengthen(pcm, s);
      keep(pcm);
      return true;
    }
    if (!started_) {
      far_ = 0;
      if (e > 0) return false;
      started_ = true;
      err_ = rate_ = frac_ = 0;
      silence = size_t(-e * 48 / 1000);
      out = pcm;
      keep(pcm);
      return true;
    }
    err_ += (double(std::clamp<int64_t>(e, -kResync, kResync)) - err_) * 0.1;
    const double s = err_ / 1e6;
    if (std::fabs(rate_ + s / 2) < kMost) rate_ = std::clamp(rate_ + s * 0.005, -kMost, kMost);
    out = resample(pcm, 1 + std::clamp(rate_ + s / 2, -kMost, kMost));
    return true;
  }

private:
  static constexpr int64_t kResync = 15000;
  static constexpr double kMost = 0.002;

  static std::vector<int16_t> shorten(const std::vector<int16_t>& x, size_t s) {
    const size_t m = x.size() / 2 - s;
    std::vector<int16_t> out(m * 2);
    for (size_t i = 0; i < m; i++) {
      const float w = float(i) / float(m);
      for (size_t c = 0; c < 2; c++) out[i * 2 + c] = int16_t(x[i * 2 + c] * (1 - w) + x[(i + s) * 2 + c] * w);
    }
    return out;
  }

  static std::vector<int16_t> lengthen(const std::vector<int16_t>& x, size_t s) {
    const size_t n = x.size() / 2;
    std::vector<int16_t> out((n + s) * 2);
    for (size_t i = 0; i < n + s; i++) {
      for (size_t c = 0; c < 2; c++) {
        if (i < s) {
          out[i * 2 + c] = x[i * 2 + c];
        } else if (i < n) {
          const float w = float(i - s) / float(n - s);
          out[i * 2 + c] = int16_t(x[i * 2 + c] * (1 - w) + x[(i - s) * 2 + c] * w);
        } else {
          out[i * 2 + c] = x[(i - s) * 2 + c];
        }
      }
    }
    return out;
  }

  std::vector<int16_t> resample(const std::vector<int16_t>& x, double speed) {
    const int64_t n = int64_t(x.size() / 2);
    std::vector<int16_t> out;
    out.reserve(x.size() + 8);
    double pos = frac_ - 1;
    while (pos < double(n - 1)) {
      const int64_t i = int64_t(std::floor(pos));
      const float t = float(pos - double(i));
      for (int64_t c = 0; c < 2; c++) {
        const float a = i < 0 ? prev_[c] : float(x[size_t(i * 2 + c)]);
        out.push_back(int16_t(std::lround(a + (float(x[size_t((i + 1) * 2 + c)]) - a) * t)));
      }
      pos += speed;
    }
    frac_ = pos - double(n - 1);
    keep(x);
    return out;
  }

  void keep(const std::vector<int16_t>& x) {
    prev_[0] = x[x.size() - 2];
    prev_[1] = x[x.size() - 1];
  }

  bool started_ = false;
  int far_ = 0;
  int64_t ease_ = 0;
  double err_ = 0, rate_ = 0, frac_ = 0;
  float prev_[2] = {0, 0};
};

}  // namespace OdpReceiverTurboModule
