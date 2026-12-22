// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

#include "OdpReceiverSpec.h"

using namespace com::amazon::kepler::turbomodule;

namespace OdpReceiverTurboModule {

OdpReceiverSpec::OdpReceiverSpec() : KeplerTurboModule("OdpReceiver") {}

OdpReceiverSpec::~OdpReceiverSpec() = default;

void OdpReceiverSpec::aggregateMethods(MethodAggregator<KeplerTurboModule>& methodAggregator) const noexcept {
  methodAggregator.addMethod("getConstants", &OdpReceiverSpec::getConstants);
  methodAggregator.addMethod("start", &OdpReceiverSpec::start);
  methodAggregator.addMethod("info", &OdpReceiverSpec::info);
  methodAggregator.addMethod("pairing", &OdpReceiverSpec::pairing);
  methodAggregator.addMethod("room", &OdpReceiverSpec::room);
  methodAggregator.addMethod("rename", &OdpReceiverSpec::rename);
  methodAggregator.addMethod("forget", &OdpReceiverSpec::forget);
  methodAggregator.addMethod("key", &OdpReceiverSpec::key);
  methodAggregator.addMethod("pad", &OdpReceiverSpec::pad);
  methodAggregator.addMethod("controllersTaken", &OdpReceiverSpec::controllersTaken);
  methodAggregator.addMethod("focus", &OdpReceiverSpec::focus);
  methodAggregator.addMethod("end", &OdpReceiverSpec::end);
  methodAggregator.addMethod("timing", &OdpReceiverSpec::timing);
  methodAggregator.addMethod("setLater", &OdpReceiverSpec::setLater);
  methodAggregator.addMethod("setInStep", &OdpReceiverSpec::setInStep);
  methodAggregator.addMethod("decoderFailed", &OdpReceiverSpec::decoderFailed);
  methodAggregator.addMethod("latency", &OdpReceiverSpec::latency);
  methodAggregator.addMethod("sound", &OdpReceiverSpec::sound);
  methodAggregator.addMethod("take", &OdpReceiverSpec::take);
  methodAggregator.addMethod("address", &OdpReceiverSpec::address);
  methodAggregator.addMethod("announce", &OdpReceiverSpec::announce);
  methodAggregator.addMethod("note", &OdpReceiverSpec::note);
}

} // namespace OdpReceiverTurboModule
