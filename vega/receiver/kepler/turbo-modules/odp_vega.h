// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The static library from vega/native: odp's reference receiver (odp/receiver/src/ffi.rs) and Vega's own parts
// (vega/native/src/lib.rs).
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

extern "C" {

typedef struct OdpReceiver OdpReceiver;
typedef struct VegaMux VegaMux;

/// `event` is a JSON object (`t` names it); `data`/`len` a frame's bytes or PCM (NULL and 0 otherwise). Valid only
/// during the call, which comes on the receiver's threads.
typedef void (*OdpCallback)(void* ctx, const char* event, const uint8_t* data, size_t len);

OdpReceiver* odp_receiver_start(const char* dir, const char* name, const char* caps_json, bool kiosk, OdpCallback callback, void* ctx);
void odp_receiver_pairing(const OdpReceiver* r, bool open);
void odp_receiver_room(const OdpReceiver* r, bool on);
void odp_receiver_rename(const OdpReceiver* r, const char* name);
void odp_receiver_output(const OdpReceiver* r, const char* device, const char* kind, int64_t reported_us);
void odp_receiver_key(const OdpReceiver* r, uint16_t usage, bool down, uint8_t modifiers);
void odp_receiver_pad(const OdpReceiver* r, uint8_t index, uint16_t buttons, uint8_t lt, uint8_t rt, int16_t lx, int16_t ly, int16_t rx, int16_t ry);
bool odp_receiver_controllers_taken(const OdpReceiver* r);
void odp_receiver_decoder_failed(const OdpReceiver* r, uint32_t slot);
void odp_receiver_latency(const OdpReceiver* r, uint32_t slot, int64_t video_us);
void odp_receiver_end(const OdpReceiver* r, uint32_t slot);
char* odp_receiver_timing(const OdpReceiver* r, uint32_t slot);
int32_t odp_receiver_set_later(const OdpReceiver* r, uint32_t slot, int32_t ms);
void odp_receiver_set_in_step(const OdpReceiver* r, uint32_t slot, bool on);
void odp_receiver_focus(const OdpReceiver* r, uint32_t slot);
void odp_receiver_forget(const OdpReceiver* r, const char* id);
char* odp_receiver_info(const OdpReceiver* r);
void odp_receiver_free_string(char* s);

bool vega_announce(const char* name, const char* fingerprint, uint16_t port, bool paired);
void vega_announce_stop(void);
size_t vega_address(char* buf, size_t len);

typedef struct {
  const uint8_t* bytes;
  size_t len;
  char codec[48];
  int64_t t0_us;
} VegaSegment;

VegaMux* vega_mux_new(bool hevc);
void vega_mux_free(VegaMux* m);
bool vega_mux_frame(VegaMux* m, const uint8_t* au, size_t len, bool key, uint16_t w, uint16_t h, int64_t show_at_us, VegaSegment* out);
}
