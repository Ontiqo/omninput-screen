// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The ODP reference receiver's C interface (odp/receiver/src/ffi.rs).
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct OdpReceiver OdpReceiver;

/// `event` is a JSON object (`t` names it); `data`/`len` are a frame's bytes (NULL and 0 otherwise). Valid only
/// during the call, which comes on the receiver's threads.
typedef void (*OdpCallback)(void *ctx, const char *event, const uint8_t *data, size_t len);

OdpReceiver *odp_receiver_start(const char *dir, const char *name, const char *caps_json, bool kiosk, OdpCallback callback, void *ctx);
void odp_receiver_pairing(const OdpReceiver *r, bool open);
/// A meeting room's screen: a PIN always showing, each computer forgotten when it leaves.
void odp_receiver_room(const OdpReceiver *r, bool on);
/// Names this screen on itself; empty goes back to the device's own name.
void odp_receiver_rename(const OdpReceiver *r, const char *name);
/// The sound output changed: the host times it again (odp sync.output).
void odp_receiver_output(const OdpReceiver *r, const char *device, const char *kind, int64_t reported_us);
void odp_receiver_key(const OdpReceiver *r, uint16_t usage, bool down, uint8_t modifiers);
void odp_receiver_pointer(const OdpReceiver *r, uint16_t x, uint16_t y, uint8_t buttons, int16_t wheel);
/// Touch: `count` contacts (ids, positions 0..65535, states 0 down, 1 move, 2 up).
void odp_receiver_touch(const OdpReceiver *r, size_t count, const uint8_t *ids, const uint16_t *xs, const uint16_t *ys, const uint8_t *states);
/// A pen (Apple Pencil): position and pressure 0..65535, flags 1 in range, 2 tip, 4 barrel, 8 eraser.
void odp_receiver_pen(const OdpReceiver *r, uint16_t x, uint16_t y, uint16_t pressure, uint8_t flags);
/// A game controller's whole state (ODP 1.1): which (0..3), buttons (odp::input::pad bits), triggers 0..255, sticks
/// -32768..32767 with up positive. The library resends it as the protocol asks.
void odp_receiver_pad(const OdpReceiver *r, uint8_t index, uint16_t buttons, uint8_t lt, uint8_t rt, int16_t lx, int16_t ly, int16_t rx, int16_t ry);
/// Whether the computer controlled now takes game controllers as controllers (else send them as keys).
bool odp_receiver_controllers_taken(const OdpReceiver *r);
/// Each computer showing here has its own slot (events carry `slot`): a split screen, one tile each.
void odp_receiver_decoder_failed(const OdpReceiver *r, uint32_t slot);
void odp_receiver_latency(const OdpReceiver *r, uint32_t slot, int64_t video_us);
/// Sends a host away (a meeting room's screen ending a presenter).
void odp_receiver_end(const OdpReceiver *r, uint32_t slot);
/// When this computer's sound plays: `{later_ms, live, grouped, earliest_ms}`; free with odp_receiver_free_string.
char *odp_receiver_timing(const OdpReceiver *r, uint32_t slot);
/// Moves its sound (ms; below zero earlier), kept for that computer; returns what it became.
int32_t odp_receiver_set_later(const OdpReceiver *r, uint32_t slot, int32_t ms);
/// In step with other screens, or as soon as it comes.
void odp_receiver_set_in_step(const OdpReceiver *r, uint32_t slot, bool on);
/// Which slot the remote and keyboard control (and whose sound plays).
void odp_receiver_focus(const OdpReceiver *r, uint32_t slot);
void odp_receiver_cinema_status(const OdpReceiver *r, int64_t position_ms, bool playing, const char *error);
void odp_receiver_forget(const OdpReceiver *r, const char *id);
/// `{port, fingerprint, name, hosts: [{id, name}]}`; free with odp_receiver_free_string.
char *odp_receiver_info(const OdpReceiver *r);
void odp_receiver_free_string(char *s);
