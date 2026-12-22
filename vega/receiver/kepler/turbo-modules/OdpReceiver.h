// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

#pragma once

#include "generated/OdpReceiverSpec.h"
#include "odp_vega.h"
#include "Sound.h"

#include <atomic>
#include <map>
#include <memory>
#include <mutex>
#include <thread>
#include <vector>

namespace OdpReceiverTurboModule {

class OdpReceiver : public OdpReceiverSpec {
public:
  OdpReceiver();
  ~OdpReceiver() noexcept;

  com::amazon::kepler::turbomodule::JSObject getConstants() override;
  std::string start(std::string dir, std::string name, std::string caps) override;
  std::string info() override;
  void pairing(bool open) override;
  void room(bool on) override;
  void rename(std::string name) override;
  void forget(std::string id) override;
  void key(double usage, bool down, double modifiers) override;
  void pad(double index, double buttons, double lt, double rt, double lx, double ly, double rx, double ry) override;
  bool controllersTaken() override;
  void focus(double slot) override;
  void end(double slot) override;
  std::string timing(double slot) override;
  double setLater(double slot, double ms) override;
  void setInStep(double slot, bool on) override;
  void decoderFailed(double slot) override;
  void latency(double slot, double videoUs) override;
  void sound(double slot) override;
  com::amazon::kepler::turbomodule::ArrayBuffer take() override;
  std::string address() override;
  bool announce(std::string name, std::string fingerprint, double port, bool paired) override;
  void note(std::string text) override;

private:
  static void callback(void* ctx, const char* event, const uint8_t* data, size_t len);
  void onEvent(const char* event, const uint8_t* data, size_t len);
  void tellJs(const char* name, const std::string& payload);

  struct Tile {
    VegaMux* mux = nullptr;
    uint16_t w = 1920, h = 1080;
  };

  ::OdpReceiver* receiver_ = nullptr;
  std::thread::id jsThread_;
  std::mutex lock_;
  std::map<uint32_t, Tile> tiles_;
  std::vector<uint8_t> waiting_;
  std::atomic<bool> told_{false};
  // Said once in the device's log: the first pictures JavaScript took, the first key sent.
  std::atomic<bool> took_{false};
  std::atomic<bool> keyed_{false};
  std::atomic<uint32_t> soundSlot_{0};
  std::once_flag soundOnce_;
  std::atomic<Sound*> sound_{nullptr};
};

} // namespace OdpReceiverTurboModule
