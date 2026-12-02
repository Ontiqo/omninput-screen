// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

#include "Sound.h"

#include <apmf/apmf_base.h>
#include <apmf/process.h>
#include <apmf/ptr.h>
#include <apmf/iface/com/amazon/kepler/audio/IAudioFocus.h>
#include <apmf/iface/com/amazon/kepler/audio/IAudioFocusAttributesBuilder.h>
#include <apmf/iface/com/amazon/kepler/audio/IAudioFocusSession.h>
#include <apmf/iface/com/amazon/kepler/audio/IAudioStream.h>
#include <apmf/iface/com/amazon/kepler/audio/IAudioStreamPlayback.h>
#include <apmf/iface/com/amazon/kepler/audio/IAudioStreamPlaybackBuilder.h>

#include <chrono>

using namespace apmf::iface::com::amazon::kepler::audio;

namespace OdpReceiverTurboModule {

namespace {

int64_t nowUs() {
  return std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::system_clock::now().time_since_epoch()).count();
}

// A frame later than this (after the speaker's delay) is left out; one earlier waits.
constexpr int64_t kLateUs = 40000;
constexpr int64_t kEarlyUs = 5000;

// The interface's named values, by their strings (the IDL's static constants aren't in the import library).
AudioUsage media() {
  return AudioUsage{"MEDIA"};
}

}  // namespace

struct Sound::Impl {
  apmf::Ptr<IAudioFocusSession> focus;
  apmf::Ptr<IAudioStreamPlayback> stream;
  bool started = false;
};

Sound::Sound() {
  try {
    auto process = apmf::GetProcessObject();
    auto focusModule = process->getComponent("/com.amazon.kepler.audiofocus").TryQueryInterface<IAudioFocus>();
    auto streamModule = process->getComponent("/com.amazon.kepler.audiostream").TryQueryInterface<IAudioStream>();
    if (!focusModule || !streamModule) return;
    auto impl = new Impl();
    auto attrsBuilder = focusModule->makeAudioFocusAttributesBuilder();
    attrsBuilder->usage(media());
    impl->focus = focusModule->makeAudioFocusSession();
    impl->focus->requestAudioFocus(attrsBuilder->build());

    AudioConfig config = AudioConfig{.sampleRate = 48000,
                                     .sampleFormat = SampleFormat{"PCM_16_BIT"},
                                     .channelMask = ChannelMask{"MASK_STEREO"},
                                     .sampleLayout = SampleLayout::INTERLEAVED};
    AudioFlags flags{};
    flags.lowLatency = true;
    AudioAttributes attributes = AudioAttributes{.contentType = AudioContentType{"MOVIE"},
                                                 .usage = media(),
                                                 .flags = flags,
                                                 .tag = AudioStreamTag{AudioStreamTag::MUSIC}};
    int32_t frames = 0, count = 0;
    streamModule->queryMinimumBufferInfo(config, attributes, &frames, &count);
    auto builder = streamModule->makeAudioPlaybackBuilder();
    builder->audioConfig(config);
    builder->audioAttributes(attributes);
    if (frames > 0) builder->framesPerBuffer(frames);
    if (count > 0) builder->bufferCount(count);
    builder->audioFocusSessionId(impl->focus->getSessionId());
    impl->stream = builder->build();
    if (!impl->stream || !impl->stream->initCheck()) {
      delete impl;
      return;
    }
    latencyUs_ = int64_t(impl->stream->getLatencyInMs()) * 1000;
    impl_ = impl;
    thread_ = std::thread([this] { run(); });
  } catch (...) {
    // No sound on this TV (or no focus for it): pictures still show.
  }
}

Sound::~Sound() {
  {
    std::lock_guard<std::mutex> g(lock_);
    quit_ = true;
  }
  wake_.notify_all();
  if (thread_.joinable()) thread_.join();
  if (impl_) {
    try {
      impl_->stream->stop();
      impl_->focus->releaseAudioFocus();
    } catch (...) {
    }
    delete impl_;
  }
}

void Sound::push(const uint8_t* pcm, size_t len, int64_t playAtUs) {
  if (!impl_) return;
  {
    std::lock_guard<std::mutex> g(lock_);
    frames_.push_back(Frame{std::vector<uint8_t>(pcm, pcm + len), playAtUs});
    // More than a second waiting means nothing is playing it: keep the newest.
    while (frames_.size() > 100) frames_.pop_front();
  }
  wake_.notify_all();
}

void Sound::stop() {
  std::lock_guard<std::mutex> g(lock_);
  frames_.clear();
}

void Sound::run() {
  for (;;) {
    Frame f;
    {
      std::unique_lock<std::mutex> g(lock_);
      wake_.wait(g, [this] { return quit_ || !frames_.empty(); });
      if (quit_) return;
      f = std::move(frames_.front());
      frames_.pop_front();
    }
    try {
      if (f.at > 0) {
        // When it would reach the speaker if written now: what is already queued in the stream plus its latency.
        int64_t queued = int64_t(impl_->stream->getNumBytesInPipeline()) * 1000000 / (48000 * 4);
        int64_t lands = nowUs() + queued + latencyUs_;
        if (lands > f.at + kLateUs) continue;
        if (lands < f.at - kEarlyUs) std::this_thread::sleep_for(std::chrono::microseconds(f.at - kEarlyUs - lands));
      }
      impl_->stream->write(f.pcm);
      if (!impl_->started) {
        impl_->stream->start();
        impl_->started = true;
      }
    } catch (...) {
      // A full buffer or a lost focus: this frame is left out.
    }
  }
}

}  // namespace OdpReceiverTurboModule
