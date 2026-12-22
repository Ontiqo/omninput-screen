// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! [`Screen`] for JavaScript, as plain exports over the module's memory (no generated glue), the way odp-web does
//! it: the app writes input with `tz_alloc`, calls a function, then reads the records `tz_out` gives (`tz_out_len`
//! bytes): kind (u8), length (u32 LE), then
//! - 0 control: conn (u32 LE), bytes
//! - 1 media: conn (u32 LE), datagram
//! - 2 event: JSON
//! - 3 frame: show_at_us (i64 LE), key (u8), captured_us (i64 LE), slot (u32 LE), access unit
//! - 4 sound: play_at_us (i64 LE), PCM
//! - 5 close: conn (u32 LE)
//! - 6 mdns: address (4 bytes, 0.0.0.0 for the multicast group), port (u16 LE), packet
//!
//! Randomness comes from the page through odp-web's import, `env.odp_random(ptr, len)`.

use crate::{Act, Screen};
use std::cell::RefCell;

thread_local! {
    static SCREEN: RefCell<Option<Screen>> = const { RefCell::new(None) };
    static OUT: RefCell<Vec<u8>> = const { RefCell::new(Vec::new()) };
    static LAST: RefCell<Vec<u8>> = const { RefCell::new(Vec::new()) };
}

fn bytes<'a>(ptr: *const u8, len: usize) -> &'a [u8] {
    if ptr.is_null() || len == 0 {
        return &[];
    }
    // SAFETY: the app passes memory it got from tz_alloc, of that length.
    unsafe { std::slice::from_raw_parts(ptr, len) }
}

fn text(ptr: *const u8, len: usize) -> String {
    String::from_utf8_lossy(bytes(ptr, len)).into_owned()
}

fn record(o: &mut Vec<u8>, kind: u8, head: &[u8], data: &[u8]) {
    o.push(kind);
    o.extend_from_slice(&((head.len() + data.len()) as u32).to_le_bytes());
    o.extend_from_slice(head);
    o.extend_from_slice(data);
}

fn flush(acts: Vec<Act>) {
    OUT.with(|o| {
        let mut o = o.borrow_mut();
        for a in acts {
            match a {
                Act::Send { conn, bytes } => record(&mut o, 0, &conn.to_le_bytes(), &bytes),
                Act::Media { conn, bytes } => record(&mut o, 1, &conn.to_le_bytes(), &bytes),
                Act::Event(e) => record(&mut o, 2, &[], e.as_bytes()),
                Act::Frame { slot, data, show_at_us, captured_us, key } => {
                    let mut head = show_at_us.to_le_bytes().to_vec();
                    head.push(key as u8);
                    head.extend_from_slice(&captured_us.to_le_bytes());
                    head.extend_from_slice(&slot.to_le_bytes());
                    record(&mut o, 3, &head, &data)
                }
                Act::Audio { data, play_at_us } => record(&mut o, 4, &play_at_us.to_le_bytes(), &data),
                Act::Close { conn } => record(&mut o, 5, &conn.to_le_bytes(), &[]),
                Act::Mdns { to, bytes } => {
                    let (ip, port) = to.unwrap_or(([0; 4], 5353));
                    let mut head = ip.to_vec();
                    head.extend_from_slice(&port.to_le_bytes());
                    record(&mut o, 6, &head, &bytes)
                }
            }
        }
    });
}

fn with(f: impl FnOnce(&mut Screen)) {
    SCREEN.with(|s| {
        if let Some(screen) = s.borrow_mut().as_mut() {
            f(screen);
            flush(screen.take());
        }
    });
}

#[no_mangle]
pub extern "C" fn tz_alloc(len: usize) -> *mut u8 {
    let mut v = vec![0u8; len.max(1)];
    let p = v.as_mut_ptr();
    std::mem::forget(v);
    p
}

/// # Safety
/// `ptr`/`len` come from `tz_alloc`.
#[no_mangle]
pub unsafe extern "C" fn tz_free(ptr: *mut u8, len: usize) {
    if !ptr.is_null() {
        drop(Vec::from_raw_parts(ptr, len.max(1), len.max(1)));
    }
}

/// Starts the screen: `name`, `caps` (hello.caps JSON), `secret` (32 bytes kept from before, or len 0), `known`
/// (JSON `[[id, key base64, later_ms, live], ...]`, the last two what the event `timing` said, if it did). The first record is the event `{"t": "started_screen", id, fingerprint,
/// secret}` (the app keeps the secret).
#[no_mangle]
pub extern "C" fn tz_start(name: *const u8, name_len: usize, caps: *const u8, caps_len: usize, secret: *const u8, secret_len: usize, known: *const u8, known_len: usize) {
    let caps = serde_json::from_slice(bytes(caps, caps_len)).unwrap_or_default();
    let secret = <[u8; 32]>::try_from(bytes(secret, secret_len)).ok();
    let mut screen = Screen::new(&text(name, name_len), caps, secret);
    if let Ok(serde_json::Value::Array(list)) = serde_json::from_slice(bytes(known, known_len)) {
        for item in list {
            let (Some(id), Some(key)) = (item[0].as_str(), item[1].as_str().and_then(odp::link::unb64)) else { continue };
            if let Ok(key) = <[u8; 32]>::try_from(key.as_slice()) {
                screen.know(id, key);
                if let Some(later_ms) = item[2].as_i64() {
                    screen.chosen(id, odp::timing::Choice { later_ms, live: item[3].as_bool().unwrap_or(false) });
                }
            }
        }
    }
    let info = serde_json::json!({"t": "started_screen", "id": screen.id(), "fingerprint": screen.fingerprint(), "secret": odp::link::b64(&screen.secret())});
    SCREEN.with(|s| *s.borrow_mut() = Some(screen));
    OUT.with(|o| record(&mut o.borrow_mut(), 2, &[], info.to_string().as_bytes()));
}

/// Listening on `port` at `ip` (a.b.c.d as a big-endian u32).
#[no_mangle]
pub extern "C" fn tz_listening(port: u32, ip: u32) {
    with(|s| s.listening(port as u16, ip.to_be_bytes()));
}

#[no_mangle]
pub extern "C" fn tz_announce_again() {
    with(|s| s.announce_again());
}

#[no_mangle]
pub extern "C" fn tz_goodbye() {
    with(|s| s.goodbye());
}

#[no_mangle]
pub extern "C" fn tz_accepted(conn: u32, from: *const u8, from_len: usize, udp_port: u32) {
    let from = text(from, from_len);
    with(|s| s.accepted(conn, &from, udp_port as u16));
}

#[no_mangle]
pub extern "C" fn tz_closed(conn: u32) {
    with(|s| s.closed(conn));
}

#[no_mangle]
pub extern "C" fn tz_control(conn: u32, ptr: *const u8, len: usize, now_ms: f64) {
    let b = bytes(ptr, len).to_vec();
    with(|s| s.control(conn, &b, now_ms));
}

#[no_mangle]
pub extern "C" fn tz_media(conn: u32, ptr: *const u8, len: usize, now_ms: f64) {
    let b = bytes(ptr, len).to_vec();
    with(|s| s.media(conn, &b, now_ms));
}

/// A packet heard on 5353 from `ip` (big-endian u32) and `port`.
#[no_mangle]
pub extern "C" fn tz_mdns(ptr: *const u8, len: usize, ip: u32, port: u32) {
    let b = bytes(ptr, len).to_vec();
    with(|s| s.mdns(&b, ip.to_be_bytes(), port as u16));
}

#[no_mangle]
pub extern "C" fn tz_tick(now_ms: f64) {
    with(|s| s.tick(now_ms));
}

#[no_mangle]
pub extern "C" fn tz_pairing(open: u32, now_ms: f64) {
    with(|s| s.pairing(open != 0, now_ms));
}

#[no_mangle]
pub extern "C" fn tz_key(usage: u32, down: u32, modifiers: u32, now_ms: f64) {
    with(|s| s.key(usage as u16, down != 0, modifiers as u8, now_ms));
}

#[no_mangle]
pub extern "C" fn tz_latency(slot: u32, video_us: f64, now_ms: f64) {
    with(|s| s.latency(slot, video_us as i64, now_ms));
}

#[no_mangle]
pub extern "C" fn tz_decoder_failed(slot: u32, now_ms: f64) {
    with(|s| s.decoder_failed(slot, now_ms));
}

/// How many computers the TV shows at once (it refused another player).
#[no_mangle]
pub extern "C" fn tz_set_tiles(n: u32) {
    with(|s| s.set_tiles(n as usize));
}

/// A meeting room's screen (1) or not (0).
#[no_mangle]
pub extern "C" fn tz_room(on: u32, now_ms: f64) {
    with(|s| s.set_room(on != 0, now_ms));
}

#[no_mangle]
pub extern "C" fn tz_focus(slot: u32) {
    with(|s| s.focus(slot));
}

/// Ends a presenter (the screen's own settings).
#[no_mangle]
pub extern "C" fn tz_end(slot: u32) {
    with(|s| s.end(slot));
}

/// Asks for the event `timing` of a computer showing (Screen::say_timing).
#[no_mangle]
pub extern "C" fn tz_timing(slot: u32, now_ms: f64) {
    with(|s| s.say_timing(slot, now_ms));
}

/// Moves a computer's sound (ms) and says whether it keeps in step with other screens (Screen::set_timing).
#[no_mangle]
pub extern "C" fn tz_set_timing(slot: u32, later_ms: i32, live: u32, now_ms: f64) {
    with(|s| s.set_timing(slot, later_ms as i64, live != 0, now_ms));
}

/// The remote's pointer, 0..65535 across the focused computer's picture (see Screen::pointer).
#[no_mangle]
pub extern "C" fn tz_pointer(x: u32, y: u32, buttons: u32, wheel: i32, now_ms: f64) {
    with(|s| s.pointer(x.min(65535) as u16, y.min(65535) as u16, buttons as u8, wheel.clamp(-32768, 32767) as i16, now_ms));
}

/// A game controller's whole state (odp::input::Pad), from the page's Gamepad polling.
#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub extern "C" fn tz_pad(index: u32, buttons: u32, lt: u32, rt: u32, lx: i32, ly: i32, rx: i32, ry: i32, now_ms: f64) {
    let pad = odp::input::Pad { index: index.min(3) as u8, buttons: buttons as u16, lt: lt.min(255) as u8, rt: rt.min(255) as u8, lx: lx as i16, ly: ly as i16, rx: rx as i16, ry: ry as i16 };
    with(|s| s.pad(pad, now_ms));
}

#[no_mangle]
pub extern "C" fn tz_rename(ptr: *const u8, len: usize) {
    let name = text(ptr, len);
    with(|s| s.rename(&name));
}

#[no_mangle]
pub extern "C" fn tz_forget_all() {
    with(|s| s.forget_all());
}

/// The records since the last call; valid until the next call into the module.
#[no_mangle]
pub extern "C" fn tz_out() -> *const u8 {
    let taken = OUT.with(|o| std::mem::take(&mut *o.borrow_mut()));
    LAST.with(|l| {
        *l.borrow_mut() = taken;
        l.borrow().as_ptr()
    })
}

#[no_mangle]
pub extern "C" fn tz_out_len() -> usize {
    LAST.with(|l| l.borrow().len())
}
