// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The Turbo Module's methods as JavaScript sees them (src/turbo-modules/OdpReceiver.ts), in the form Vega's codegen
// writes (npx keplerscript-turbomodule-api codegen).
#pragma once

#include <Kepler/turbomodule/ArrayBuffer.h>
#include <Kepler/turbomodule/JSValue.h>
#include <Kepler/turbomodule/KeplerTurboModule.h>

#include <string>

namespace OdpReceiverTurboModule {

class OdpReceiverSpec : public com::amazon::kepler::turbomodule::KeplerTurboModule {
protected:
  OdpReceiverSpec();
  virtual ~OdpReceiverSpec() = 0;

public:
  void aggregateMethods(com::amazon::kepler::turbomodule::MethodAggregator<KeplerTurboModule>& methodAggregator) const noexcept override;

  virtual com::amazon::kepler::turbomodule::JSObject getConstants() = 0;
  virtual std::string start(std::string dir, std::string name, std::string caps) = 0;
  virtual std::string info() = 0;
  virtual void pairing(bool open) = 0;
  virtual void room(bool on) = 0;
  virtual void rename(std::string name) = 0;
  virtual void forget(std::string id) = 0;
  virtual void key(double usage, bool down, double modifiers) = 0;
  virtual void pad(double index, double buttons, double lt, double rt, double lx, double ly, double rx, double ry) = 0;
  virtual bool controllersTaken() = 0;
  virtual void focus(double slot) = 0;
  virtual void end(double slot) = 0;
  virtual std::string timing(double slot) = 0;
  virtual double setLater(double slot, double ms) = 0;
  virtual void setInStep(double slot, bool on) = 0;
  virtual void decoderFailed(double slot) = 0;
  virtual void latency(double slot, double videoUs) = 0;
  virtual void sound(double slot) = 0;
  virtual com::amazon::kepler::turbomodule::ArrayBuffer take() = 0;
  virtual std::string address() = 0;
  virtual bool announce(std::string name, std::string fingerprint, double port, bool paired) = 0;
  virtual void note(std::string text) = 0;
};

} // namespace OdpReceiverTurboModule
