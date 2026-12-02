// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Omninput Screen for Vega OS: what the app's Turbo Module links (as a static library) besides odp's reference
//! receiver (`odp_receiver_*`, which listens, pairs, keeps the clock and hands over frames, PCM and input):
//!
//! - the DNS-SD announcement (`_odp-receiver._tcp`) on multicast DNS, answered here as on Samsung TVs (the same
//!   `mdns.rs`): Vega has no DNS-SD service an app can publish to;
//! - each access unit as fragmented MP4 for Vega's Media Source ([`mux`]);
//! - this TV's address, for the resting screen.

#[path = "../../../tizen/core/src/mdns.rs"]
pub mod mdns;
pub mod mux;

// The receiver's C interface goes into the same library.
pub use odp_receiver::ffi as receiver;

use std::ffi::{c_char, CStr};
use std::net::{Ipv4Addr, SocketAddrV4, UdpSocket};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

const GROUP: Ipv4Addr = Ipv4Addr::new(224, 0, 0, 251);

/// This TV's IPv4 address: the one its sockets would send to the mDNS group from (no packet is sent).
pub fn address() -> Option<Ipv4Addr> {
    let s = UdpSocket::bind("0.0.0.0:0").ok()?;
    s.connect((GROUP, 5353)).ok()?;
    match s.local_addr().ok()?.ip() {
        std::net::IpAddr::V4(a) if !a.is_unspecified() => Some(a),
        _ => None,
    }
}

/// 5353, shared with any other responder on the TV (SO_REUSEADDR and SO_REUSEPORT before the bind), in the group.
fn mdns_socket() -> std::io::Result<UdpSocket> {
    use std::os::fd::FromRawFd;
    unsafe {
        let fd = libc::socket(libc::AF_INET, libc::SOCK_DGRAM | libc::SOCK_CLOEXEC, 0);
        if fd < 0 {
            return Err(std::io::Error::last_os_error());
        }
        let s = UdpSocket::from_raw_fd(fd);
        let one: libc::c_int = 1;
        let size = std::mem::size_of::<libc::c_int>() as libc::socklen_t;
        libc::setsockopt(fd, libc::SOL_SOCKET, libc::SO_REUSEADDR, &one as *const _ as *const libc::c_void, size);
        libc::setsockopt(fd, libc::SOL_SOCKET, libc::SO_REUSEPORT, &one as *const _ as *const libc::c_void, size);
        let addr = libc::sockaddr_in {
            sin_family: libc::AF_INET as libc::sa_family_t,
            sin_port: 5353u16.to_be(),
            sin_addr: libc::in_addr { s_addr: 0 },
            sin_zero: [0; 8],
        };
        if libc::bind(fd, &addr as *const _ as *const libc::sockaddr, std::mem::size_of::<libc::sockaddr_in>() as libc::socklen_t) != 0 {
            return Err(std::io::Error::last_os_error());
        }
        s.join_multicast_v4(&GROUP, &Ipv4Addr::UNSPECIFIED)?;
        s.set_multicast_ttl_v4(255)?;
        s.set_read_timeout(Some(Duration::from_millis(500)))?;
        Ok(s)
    }
}

struct Announcer {
    now: Mutex<Option<mdns::Announce>>,
    /// Announcements to send (an announcement or a goodbye), and when to repeat the current one.
    pending: Mutex<Vec<Vec<u8>>>,
    again: Mutex<Vec<Instant>>,
}

static ANNOUNCER: OnceLock<Option<Arc<Announcer>>> = OnceLock::new();

fn announcer() -> Option<Arc<Announcer>> {
    ANNOUNCER
        .get_or_init(|| {
            let socket = mdns_socket().ok()?;
            let a = Arc::new(Announcer { now: Mutex::new(None), pending: Mutex::new(Vec::new()), again: Mutex::new(Vec::new()) });
            let me = a.clone();
            std::thread::Builder::new()
                .name("mdns".into())
                .spawn(move || {
                    let group = SocketAddrV4::new(GROUP, 5353);
                    let mut buf = vec![0u8; 9000];
                    loop {
                        for bytes in std::mem::take(&mut *me.pending.lock().unwrap()) {
                            let _ = socket.send_to(&bytes, group);
                        }
                        let due = {
                            let mut again = me.again.lock().unwrap();
                            let n = again.len();
                            again.retain(|t| *t > Instant::now());
                            n != again.len()
                        };
                        if due {
                            if let Some(a) = me.now.lock().unwrap().as_ref() {
                                let _ = socket.send_to(&a.announcement(false), group);
                            }
                        }
                        let Ok((n, from)) = socket.recv_from(&mut buf) else { continue };
                        let std::net::SocketAddr::V4(from) = from else { continue };
                        let answer = me.now.lock().unwrap().as_ref().and_then(|a| a.answer(&buf[..n], from.port()));
                        if let Some(bytes) = answer {
                            // A one-shot query (not from 5353) is answered to the asker, the rest to the group.
                            let to = if from.port() == 5353 { group } else { from };
                            let _ = socket.send_to(&bytes, to);
                        }
                    }
                })
                .ok()?;
            Some(a)
        })
        .clone()
}

unsafe fn text(p: *const c_char) -> String {
    if p.is_null() {
        String::new()
    } else {
        CStr::from_ptr(p).to_string_lossy().into_owned()
    }
}

/// Announces this screen (again, after a rename or a pairing): `name`, the receiver's `fingerprint` and `port`, and
/// whether any computer is paired. False when multicast DNS isn't open to the app (computers then find the screen by
/// the address it shows).
///
/// # Safety
/// `name` and `fingerprint` are C strings.
#[no_mangle]
pub unsafe extern "C" fn vega_announce(name: *const c_char, fingerprint: *const c_char, port: u16, paired: bool) -> bool {
    let Some(a) = announcer() else { return false };
    let (name, fp) = (text(name), text(fingerprint));
    let id: String = fp.replace('-', "").to_lowercase();
    if id.len() < 8 {
        return false;
    }
    let next = mdns::Announce {
        instance: format!("{} ({})", name, &id[..4]),
        host: format!("omninput-screen-{}", &id[..8]),
        ip: address().map(|a| a.octets()).unwrap_or([0, 0, 0, 0]),
        port,
        txt: vec![
            "v=1.0".into(),
            format!("id={id}"),
            format!("fp={fp}"),
            format!("name={name}"),
            format!("paired={}", if paired { 1 } else { 0 }),
            "role=receiver".into(),
            // How someone here brings up the PIN (odp 1.3): OK on the TV's remote.
            "pin=remote".into(),
        ],
    };
    let mut now = a.now.lock().unwrap();
    let mut pending = a.pending.lock().unwrap();
    if let Some(old) = now.as_ref() {
        if old.instance != next.instance {
            pending.push(old.announcement(true));
        }
    }
    pending.push(next.announcement(false));
    *now = Some(next);
    // Again a second and three seconds later (RFC 6762 8.3).
    *a.again.lock().unwrap() = vec![Instant::now() + Duration::from_secs(1), Instant::now() + Duration::from_secs(3)];
    true
}

/// The goodbye (the app is closing).
#[no_mangle]
pub extern "C" fn vega_announce_stop() {
    if let Some(a) = ANNOUNCER.get().cloned().flatten() {
        if let Some(old) = a.now.lock().unwrap().take() {
            let bytes = old.announcement(true);
            if let Ok(s) = UdpSocket::bind("0.0.0.0:0") {
                let _ = s.send_to(&bytes, (GROUP, 5353));
            }
        }
    }
}

/// This TV's IPv4 address into `buf` (a C string; empty when there's no network). Returns its length.
///
/// # Safety
/// `buf` has room for `len` bytes.
#[no_mangle]
pub unsafe extern "C" fn vega_address(buf: *mut c_char, len: usize) -> usize {
    let s = address().map(|a| a.to_string()).unwrap_or_default();
    if buf.is_null() || len == 0 {
        return 0;
    }
    let n = s.len().min(len - 1);
    std::ptr::copy_nonoverlapping(s.as_ptr(), buf as *mut u8, n);
    *buf.add(n) = 0;
    n
}

/// A muxer for one tile (`hevc`: H.265, else H.264).
#[no_mangle]
pub extern "C" fn vega_mux_new(hevc: bool) -> *mut mux::Muxer {
    Box::into_raw(Box::new(mux::Muxer::new(if hevc { mux::Codec::Hevc } else { mux::Codec::H264 })))
}

/// # Safety
/// `m` comes from `vega_mux_new` and is freed once.
#[no_mangle]
pub unsafe extern "C" fn vega_mux_free(m: *mut mux::Muxer) {
    if !m.is_null() {
        drop(Box::from_raw(m));
    }
}

/// What `vega_mux_frame` made: `bytes`/`len` to append (valid until the next call with the same muxer; `len` 0 while
/// waiting for a key frame), `codec` a C string when they start with a new init segment (else empty), `t0_us` where
/// media time 0 is on this TV's clock.
#[repr(C)]
pub struct VegaSegment {
    pub bytes: *const u8,
    pub len: usize,
    pub codec: [c_char; 48],
    pub t0_us: i64,
}

thread_local! {
    static LAST: std::cell::RefCell<Vec<u8>> = const { std::cell::RefCell::new(Vec::new()) };
}

/// One access unit (Annex B) due at `show_at_us` (0: now). False: it can't be played (ask for a key frame or give up).
///
/// # Safety
/// `m` comes from `vega_mux_new`; `au` has `len` bytes; `out` is writable. The bytes it points to live on this thread
/// until its next call.
#[no_mangle]
pub unsafe extern "C" fn vega_mux_frame(m: *mut mux::Muxer, au: *const u8, len: usize, key: bool, w: u16, h: u16, show_at_us: i64, out: *mut VegaSegment) -> bool {
    let (Some(m), Some(out)) = (m.as_mut(), out.as_mut()) else { return false };
    if au.is_null() {
        return false;
    }
    let now = odp_receiver::now_us();
    let Some(seg) = m.frame(std::slice::from_raw_parts(au, len), key, w, h, show_at_us, now) else { return false };
    out.codec = [0; 48];
    if let Some(c) = &seg.codec {
        for (i, b) in c.bytes().take(47).enumerate() {
            out.codec[i] = b as c_char;
        }
    }
    out.t0_us = seg.t0_us;
    LAST.with(|l| {
        *l.borrow_mut() = seg.bytes;
        let l = l.borrow();
        out.bytes = l.as_ptr();
        out.len = l.len();
    });
    true
}
