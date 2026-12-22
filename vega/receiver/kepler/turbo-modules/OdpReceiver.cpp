// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// odp's reference receiver for the app's JavaScript. The receiver's events come on its own threads: pictures are made
// into fragmented MP4 here (vega_mux_frame) and wait for JavaScript to take() them, after one "media" event; the
// sound plays from here (Sound); everything else goes to JavaScript as an "odp" event with the receiver's JSON.

#include "OdpReceiver.h"

#include <Kepler/turbomodule/TMLog.h>

#include <cstring>
#include <thread>
#include <string>

using namespace com::amazon::kepler::turbomodule;

namespace OdpReceiverTurboModule {

namespace {

// A field of the receiver's flat JSON events (keys are unique; values are numbers, booleans or plain strings).
std::string field(const char* json, const char* name) {
  std::string key = std::string("\"") + name + "\":";
  const char* at = std::strstr(json, key.c_str());
  if (!at) return "";
  at += key.size();
  if (*at == '"') {
    const char* end = std::strchr(at + 1, '"');
    return end ? std::string(at + 1, end) : "";
  }
  const char* end = at;
  while (*end && *end != ',' && *end != '}') end++;
  return std::string(at, end);
}

int64_t number(const char* json, const char* name) {
  std::string v = field(json, name);
  return v.empty() ? 0 : std::strtoll(v.c_str(), nullptr, 10);
}

void put32(std::vector<uint8_t>& b, uint32_t v) {
  for (int i = 0; i < 4; i++) b.push_back(uint8_t(v >> (8 * i)));
}

void putF64(std::vector<uint8_t>& b, double v) {
  uint8_t raw[8];
  std::memcpy(raw, &v, 8);
  b.insert(b.end(), raw, raw + 8);
}

}  // namespace

OdpReceiver::OdpReceiver() {}

OdpReceiver::~OdpReceiver() noexcept {
  vega_announce_stop();
  delete sound_.exchange(nullptr);
  std::lock_guard<std::mutex> g(lock_);
  for (auto& t : tiles_) vega_mux_free(t.second.mux);
  tiles_.clear();
}

JSObject OdpReceiver::getConstants() {
  return JSObject{};
}

void OdpReceiver::callback(void* ctx, const char* event, const uint8_t* data, size_t len) {
  static_cast<OdpReceiver*>(ctx)->onEvent(event, data, len);
}

void OdpReceiver::onEvent(const char* event, const uint8_t* data, size_t len) {
  std::string t = field(event, "t");
  uint32_t slot = uint32_t(number(event, "slot"));
  if (t == "frame") {
    if (!data) return;
    bool key = field(event, "key") == "true";
    bool tell = false;
    {
      std::lock_guard<std::mutex> g(lock_);
      auto it = tiles_.find(slot);
      if (it == tiles_.end()) return;
      VegaSegment seg{};
      if (!vega_mux_frame(it->second.mux, data, len, key, it->second.w, it->second.h, number(event, "show_at_us"), &seg)) {
        if (receiver_) odp_receiver_decoder_failed(receiver_, slot);
        return;
      }
      if (seg.len == 0) return;  // waiting for a key frame
      size_t codecLen = std::strlen(seg.codec);
      waiting_.push_back(1);
      put32(waiting_, slot);
      waiting_.push_back(key ? 1 : 0);
      putF64(waiting_, double(seg.t0_us));
      putF64(waiting_, double(number(event, "captured_us")));
      waiting_.push_back(uint8_t(codecLen));
      waiting_.insert(waiting_.end(), seg.codec, seg.codec + codecLen);
      put32(waiting_, uint32_t(seg.len));
      waiting_.insert(waiting_.end(), seg.bytes, seg.bytes + seg.len);
      // A screen that falls far behind (JavaScript busy) drops what waits rather than growing: the next key frame
      // starts it again.
      if (waiting_.size() > 32 * 1024 * 1024) {
        waiting_.clear();
        for (auto& tile : tiles_) odp_receiver_decoder_failed(receiver_, tile.first);
      }
      tell = !told_.exchange(true);
    }
    if (tell) tellJs("media", std::string(""));
    return;
  }
  if (t == "audio") {
    if (!data || slot != soundSlot_.load()) return;
    // The sound starts with the first frame heard, here on the receiver's thread: setting it up talks to Vega's audio
    // server, which must not hold up JavaScript.
    std::call_once(soundOnce_, [this] {
      Sound* made = new Sound();
      sound_.store(made);
      int64_t out = made->outputLatencyUs();
      // The sound's delay from here to the speaker, so each computer times it with the rest of its group.
      if (out > 0) odp_receiver_output(receiver_, "tv", "hdmi", out);
    });
    if (Sound* s = sound_.load()) s->push(data, len, number(event, "play_at_us"));
    return;
  }
  // The resting screen's events in the device's log (vega/test/vvd-check.sh reads the PIN there).
  if (t == "pin" || t == "problem" || t == "paired" || t == "started" || t == "stopped") TMINFO(std::string("OdpReceiver: ") + event);
  if (t == "started") {
    std::lock_guard<std::mutex> g(lock_);
    Tile& tile = tiles_[slot];
    if (tile.mux) vega_mux_free(tile.mux);
    tile.mux = vega_mux_new(field(event, "codec") == "hevc");
    tile.w = uint16_t(number(event, "w") ? number(event, "w") : 1920);
    tile.h = uint16_t(number(event, "h") ? number(event, "h") : 1080);
  } else if (t == "stopped") {
    std::lock_guard<std::mutex> g(lock_);
    auto it = tiles_.find(slot);
    if (it != tiles_.end()) {
      vega_mux_free(it->second.mux);
      tiles_.erase(it);
    }
    if (Sound* s = sound_.load(); tiles_.empty() && s) s->stop();
  }
  tellJs("odp", std::string(event));
}

void OdpReceiver::tellJs(const char* name, const std::string& payload) {
  // The receiver says some things while start() runs, on JavaScript's own thread: there the event goes at once
  // (emit from that thread would wait on itself).
  if (std::this_thread::get_id() == jsThread_) emitSync(name, payload);
  else emit(name, payload);
}

std::string OdpReceiver::start(std::string dir, std::string name, std::string caps) {
  if (receiver_) return info();
  jsThread_ = std::this_thread::get_id();
  if (dir.empty()) {
    // The app's own data folder (its home on Vega OS): the receiver keeps its key and paired computers there.
    const char* home = std::getenv("HOME");
    dir = std::string(home && *home ? home : "/tmp") + "/odp";
  }
  TMINFO("OdpReceiver: starting in " + dir);
  receiver_ = odp_receiver_start(dir.c_str(), name.c_str(), caps.c_str(), true, &OdpReceiver::callback, this);
  TMINFO(std::string("OdpReceiver: ") + (receiver_ ? "started" : "didn't start"));
  if (!receiver_) return "";
  return info();
}

std::string OdpReceiver::info() {
  if (!receiver_) return "";
  char* raw = odp_receiver_info(receiver_);
  if (!raw) return "";
  std::string s(raw);
  odp_receiver_free_string(raw);
  return s;
}

void OdpReceiver::pairing(bool open) {
  if (receiver_) odp_receiver_pairing(receiver_, open);
}

void OdpReceiver::room(bool on) {
  if (receiver_) odp_receiver_room(receiver_, on);
}

void OdpReceiver::rename(std::string name) {
  if (receiver_) odp_receiver_rename(receiver_, name.c_str());
}

void OdpReceiver::forget(std::string id) {
  if (receiver_) odp_receiver_forget(receiver_, id.c_str());
}

void OdpReceiver::key(double usage, bool down, double modifiers) {
  if (!receiver_) return;
  if (!keyed_.exchange(true)) TMINFO("OdpReceiver: keys go to the computer");
  odp_receiver_key(receiver_, uint16_t(usage), down, uint8_t(modifiers));
}

void OdpReceiver::pad(double index, double buttons, double lt, double rt, double lx, double ly, double rx, double ry) {
  if (receiver_) {
    odp_receiver_pad(receiver_, uint8_t(index), uint16_t(buttons), uint8_t(lt), uint8_t(rt), int16_t(lx), int16_t(ly), int16_t(rx), int16_t(ry));
  }
}

bool OdpReceiver::controllersTaken() {
  return receiver_ && odp_receiver_controllers_taken(receiver_);
}

void OdpReceiver::focus(double slot) {
  if (receiver_) odp_receiver_focus(receiver_, uint32_t(slot));
}

void OdpReceiver::end(double slot) {
  if (receiver_) odp_receiver_end(receiver_, uint32_t(slot));
}

std::string OdpReceiver::timing(double slot) {
  if (!receiver_) return "";
  char* raw = odp_receiver_timing(receiver_, uint32_t(slot));
  if (!raw) return "";
  std::string s(raw);
  odp_receiver_free_string(raw);
  return s;
}

double OdpReceiver::setLater(double slot, double ms) {
  return receiver_ ? odp_receiver_set_later(receiver_, uint32_t(slot), int32_t(ms)) : 0;
}

void OdpReceiver::setInStep(double slot, bool on) {
  if (receiver_) odp_receiver_set_in_step(receiver_, uint32_t(slot), on);
}

void OdpReceiver::decoderFailed(double slot) {
  if (!receiver_) return;
  TMINFO("OdpReceiver: picture " + std::to_string(int64_t(slot)) + " asks for a key frame");
  odp_receiver_decoder_failed(receiver_, uint32_t(slot));
}

void OdpReceiver::latency(double slot, double videoUs) {
  if (!receiver_) return;
  TMINFO("OdpReceiver: picture " + std::to_string(int64_t(slot)) + " shows " + std::to_string(int64_t(videoUs) / 1000) + " ms after capture");
  odp_receiver_latency(receiver_, uint32_t(slot), int64_t(videoUs));
}

void OdpReceiver::sound(double slot) {
  Sound* s = sound_.load();
  if (uint32_t(slot) != soundSlot_.exchange(uint32_t(slot)) && s) s->stop();
}

ArrayBuffer OdpReceiver::take() {
  auto out = std::make_shared<std::vector<uint8_t>>();
  {
    std::lock_guard<std::mutex> g(lock_);
    out->swap(waiting_);
    told_.store(false);
  }
  if (!out->empty() && !took_.exchange(true)) TMINFO("OdpReceiver: pictures taken by the player");
  return ArrayBuffer(out);
}

std::string OdpReceiver::address() {
  char buf[64] = {0};
  vega_address(buf, sizeof buf);
  return buf;
}

bool OdpReceiver::announce(std::string name, std::string fingerprint, double port, bool paired) {
  bool ok = vega_announce(name.c_str(), fingerprint.c_str(), uint16_t(port), paired);
  TMINFO("OdpReceiver: announced " + name + " on " + std::to_string(int(port)) + (ok ? "" : " (no multicast DNS)"));
  return ok;
}

void OdpReceiver::note(std::string text) {
  TMINFO("OdpReceiver: js: " + text);
}

}  // namespace OdpReceiverTurboModule
