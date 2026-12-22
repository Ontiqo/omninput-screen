// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// g++ -std=c++17 -Wall vega/test/playout.cpp -o playout && ./playout
#include "../receiver/kepler/turbo-modules/Playout.h"

#include <cstdio>

int main() {
  OdpReceiverTurboModule::Playout p;
  int64_t written = 0;
  bool ok = true;
  double worst = 0;
  for (int k = 0; k < 2600; k++) {
    // Due 200 ms after capture, 30 ms more from 5 s, 8 ms less from 15 s; the speaker's clock is 0.05% slow.
    const int64_t shift = k < 500 ? 0 : k < 1500 ? 30000 : 22000;
    const int64_t at = 1000000 + int64_t(k) * 10000 + 200000 + shift;
    const int64_t lands = 1000000 + int64_t(double(written) / 48.0 * 1000.0 * 1.0005);
    std::vector<int16_t> pcm(960, 1000), out;
    size_t silence = 0;
    if (!p.frame(pcm, at, lands, silence, out)) continue;
    written += int64_t(silence + out.size() / 2);
    for (int16_t v : out) ok = ok && (v == 1000 || v == 999 || k == 0);
    if ((k > 300 && k < 500) || (k > 1200 && k < 1500) || k > 2300) worst = std::max(worst, std::fabs(double(lands - at)) / 1000);
  }
  std::printf("worst when settled: %.2f ms; %s\n", worst, ok ? "smooth" : "a jump");
  return ok && worst < 3.5 ? 0 : 1;
}
