// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Omninput Screen for Samsung TVs (Tizen): the screen's receiver, as WebAssembly. It runs odp's web receiver
//! (`odp-web`: pairing, encryption, the shared clock, frames) once for each computer connected, over the TV's own
//! sockets: the app listens on 54330 (or the next free port) and takes media on UDP, as every ODP screen does, so
//! nothing on the computer changes for a Samsung TV.
//!
//! What this adds to odp-web is the screen's part: one PIN for every connection, which runs out after five minutes;
//! several computers showing side by side (each in its slot, the newest focused, as many as the TV can play: a new one
//! past that takes over from the oldest); a meeting room (a PIN always open, each guest forgotten when it leaves);
//! owners watching and ending who shows (ODP 1.1 `room.*`); game controllers to the focused computer (input kind 4);
//! a computer that stops answering taken off the screen; the problems said in plain words; and the DNS-SD
//! announcement ([`mdns`]).
//!
//! Sans I/O, as odp-web: the app's sockets hand over what arrives ([`Screen::control`], [`Screen::media`],
//! [`Screen::mdns`]) and do what comes back ([`Act`]). `wasm` exports it to JavaScript.

pub mod mdns;
pub mod wasm;

use odp::control::Caps;
use odp::keys::Identity;
use odp::link::{b64, unb64};
use odp::timing::Choice;
use odp_web::{Out, Web};
use serde_json::{json, Value};

/// How long a pairing PIN stays on screen (as the reference receiver).
pub const PIN_LIFE_MS: f64 = 300_000.0;
/// A computer showing here that sends nothing for this long is taken off the screen.
pub const SILENT_MS: f64 = 20_000.0;

/// What the app does next.
#[derive(Debug, PartialEq)]
pub enum Act {
    /// Bytes for a connection's control stream.
    Send { conn: u32, bytes: Vec<u8> },
    /// A datagram from the connection's media socket to the computer's (clock pings, NACKs go on control).
    Media { conn: u32, bytes: Vec<u8> },
    /// Close the connection (and its media socket).
    Close { conn: u32 },
    /// Something to show or keep, JSON (`t`: pin, paired, started, stopped, problem, cinema.*).
    Event(String),
    /// An encoded frame of a computer showing, in its `slot` (its connection) (H.264 or HEVC, Annex B): when to show it
    /// and when it was captured, on this TV's clock (microseconds since 1970; 0 while the clock is being measured).
    Frame { slot: u32, data: Vec<u8>, show_at_us: i64, captured_us: i64, key: bool },
    /// 10 ms of sound (16-bit PCM, 48 kHz stereo) from the focused computer, and when to play it (0: now).
    Audio { data: Vec<u8>, play_at_us: i64 },
    /// An mDNS packet: to 224.0.0.251:5353 (`to` None), or to one asker.
    Mdns { to: Option<([u8; 4], u16)>, bytes: Vec<u8> },
}

struct Link {
    conn: u32,
    web: Web,
    /// The computer's address, for what the screen says.
    from: String,
    /// Its id and name, once it has paired.
    id: String,
    host: String,
    showing: bool,
    /// It showed here at least once (a meeting room forgets such a guest when it goes).
    showed: bool,
    /// An owner asked for the presenters (room.watch).
    watching: bool,
    /// When the computer was last heard from (media or clock), while showing.
    heard_ms: f64,
}

/// A controller's state last sent, how many more times it goes at rest, and when it last went.
#[derive(Clone, Copy)]
struct PadSent {
    pad: odp::input::Pad,
    rest_left: u8,
    at_ms: f64,
}

pub struct Screen {
    name: String,
    caps: Caps,
    secret: [u8; 32],
    id: String,
    fingerprint: String,
    known: Vec<(String, [u8; 32])>,
    /// What the person here chose for each computer's sound (the app keeps it: the event `timing`).
    choices: Vec<(String, Choice)>,
    links: Vec<Link>,
    /// The PIN on offer and when it was opened.
    pin: Option<(String, f64)>,
    announce: Option<mdns::Announce>,
    /// The connections showing now, in the order they started, with their computers' names.
    showing: Vec<(u32, String)>,
    /// The one the remote's keys, the sound and the controllers go to.
    focus: Option<u32>,
    /// How many computers the TV shows at once (its players; the app lowers it when the TV refuses another).
    tiles: usize,
    /// A meeting room's screen: a PIN always open; computers that pair now are guests, forgotten when they leave.
    room: bool,
    guests: Vec<String>,
    pads: [Option<PadSent>; 4],
    out: Vec<Act>,
}

/// The most computers side by side (as the other screen apps).
pub const MAX_TILES: usize = 4;

impl Screen {
    /// `secret`: this screen's identity key from before (None: a new one; [`Screen::secret`] to keep it).
    pub fn new(name: &str, caps: Caps, secret: Option<[u8; 32]>) -> Screen {
        // Owners may watch and end who shows (room.*, ODP 1.1), as on the other screens.
        let caps = Caps { room: true, ..caps };
        let identity = secret.map(|s| Identity::from_secret(&s)).unwrap_or_else(Identity::generate);
        Screen {
            name: name.into(),
            caps,
            secret: identity.secret(),
            id: identity.fingerprint().replace('-', "").to_lowercase(),
            fingerprint: identity.fingerprint(),
            known: Vec::new(),
            choices: Vec::new(),
            links: Vec::new(),
            pin: None,
            announce: None,
            showing: Vec::new(),
            focus: None,
            tiles: MAX_TILES,
            room: false,
            guests: Vec::new(),
            pads: [None; 4],
            out: Vec::new(),
        }
    }

    /// How many computers this TV can show at once (1 to [`MAX_TILES`]): the app says so when the TV refuses another
    /// player. Past it, a computer that starts showing takes over from the one showing longest.
    pub fn set_tiles(&mut self, n: usize) {
        self.tiles = n.clamp(1, MAX_TILES);
        // Said in the next hello (ODP 1.5 caps.streams): more computers than this get combined into one picture.
        self.caps.streams = self.tiles as u8;
        while self.showing.len() > self.tiles {
            let (oldest, _) = self.showing[0].clone();
            self.take_off(oldest);
        }
    }

    /// A meeting room's screen, or not: on, a PIN shows at once and stays (a new one when it is used or runs out), and
    /// each computer that pairs while it is on is a guest: never an owner, and forgotten once it has shown and left.
    pub fn set_room(&mut self, on: bool, now_ms: f64) {
        if self.room == on {
            return;
        }
        self.room = on;
        self.pairing(on, now_ms);
        self.event(json!({"t": "room", "on": on}));
    }

    pub fn room(&self) -> bool {
        self.room
    }

    /// The slot the remote's keys, the sound and the controllers go to.
    pub fn focus(&mut self, slot: u32) {
        if self.showing.iter().any(|(c, _)| *c == slot) && self.focus != Some(slot) {
            self.focus = Some(slot);
            self.event(json!({"t": "focus", "slot": slot}));
        }
    }

    /// The slots showing now, in the order they started (the app lays them out side by side).
    pub fn slots(&self) -> Vec<u32> {
        self.showing.iter().map(|(c, _)| *c).collect()
    }

    /// Whether `id` is an owner here (paired outside a meeting room).
    fn owner(&self, id: &str) -> bool {
        !id.is_empty() && !self.guests.iter().any(|g| g == id)
    }

    pub fn secret(&self) -> [u8; 32] {
        self.secret
    }
    pub fn id(&self) -> &str {
        &self.id
    }
    pub fn fingerprint(&self) -> &str {
        &self.fingerprint
    }
    pub fn name(&self) -> &str {
        &self.name
    }

    /// A computer paired before (kept by the app).
    pub fn know(&mut self, id: &str, key: [u8; 32]) {
        self.known.retain(|(i, _)| i != id);
        self.known.push((id.into(), key));
        for l in &mut self.links {
            l.web.know(id, key);
        }
    }

    /// What was chosen for a computer's sound before (kept by the app).
    pub fn chosen(&mut self, id: &str, choice: Choice) {
        self.choices.retain(|(i, _)| i != id);
        self.choices.push((id.into(), choice));
    }

    /// Says when `slot`'s sound plays: the event `timing`, `{slot, host_id, later_ms, live, grouped, earliest_ms}`.
    pub fn say_timing(&mut self, slot: u32, now_ms: f64) {
        self.with(slot, now_ms, |w, _| w.say_timing());
    }

    /// The person here moves `slot`'s sound (ms, below zero earlier) or takes it in or out of step with other screens;
    /// the event `timing` says what it became.
    pub fn set_timing(&mut self, slot: u32, later_ms: i64, live: bool, now_ms: f64) {
        self.with(slot, now_ms, |w, _| w.set_timing(later_ms, live));
    }

    /// Forgets every computer paired with this screen; their connections close.
    pub fn forget_all(&mut self) {
        self.known.clear();
        self.choices.clear();
        let conns: Vec<u32> = self.links.iter().map(|l| l.conn).collect();
        for c in conns {
            self.drop_link(c, None);
        }
        self.reannounce();
    }

    pub fn take(&mut self) -> Vec<Act> {
        std::mem::take(&mut self.out)
    }

    fn event(&mut self, v: Value) {
        self.out.push(Act::Event(v.to_string()));
    }

    /// The app listens on `port`; `ip` is the TV's address (for the announcement and for typing it in).
    pub fn listening(&mut self, port: u16, ip: [u8; 4]) {
        if let Some(old) = self.announce.take() {
            self.out.push(Act::Mdns { to: None, bytes: old.announcement(true) });
        }
        self.announce = Some(mdns::Announce {
            instance: format!("{} ({})", self.name, &self.id[..4]),
            host: format!("omninput-screen-{}", &self.id[..8]),
            ip,
            port,
            txt: Vec::new(),
        });
        self.reannounce();
    }

    /// The announcement again, as it is now (after a rename or a pairing).
    fn reannounce(&mut self) {
        let txt = vec![
            "v=1.0".to_string(),
            format!("id={}", self.id),
            format!("fp={}", self.fingerprint),
            format!("name={}", self.name),
            format!("paired={}", if self.known.is_empty() { 0 } else { 1 }),
            "role=receiver".to_string(),
            // How someone here brings up the PIN (odp 1.3): OK on the TV's remote.
            "pin=remote".to_string(),
        ];
        let instance = format!("{} ({})", self.name, &self.id[..4]);
        if let Some(a) = self.announce.as_mut() {
            if a.instance != instance {
                let old = a.announcement(true);
                self.out.push(Act::Mdns { to: None, bytes: old });
            }
            let a = self.announce.as_mut().unwrap();
            a.instance = instance;
            a.txt = txt;
            let now = a.announcement(false);
            self.out.push(Act::Mdns { to: None, bytes: now });
        }
    }

    /// The announcement, to send again a second and a few seconds after start (RFC 6762 8.3).
    pub fn announce_again(&mut self) {
        if let Some(a) = &self.announce {
            let bytes = a.announcement(false);
            self.out.push(Act::Mdns { to: None, bytes });
        }
    }

    /// The goodbye (the app is closing).
    pub fn goodbye(&mut self) {
        if let Some(a) = &self.announce {
            let bytes = a.announcement(true);
            self.out.push(Act::Mdns { to: None, bytes });
        }
    }

    /// A packet heard on 5353 from `from`.
    pub fn mdns(&mut self, packet: &[u8], from: [u8; 4], from_port: u16) {
        let Some(a) = &self.announce else { return };
        if let Some(bytes) = a.answer(packet, from_port) {
            let to = (from_port != 5353).then_some((from, from_port));
            self.out.push(Act::Mdns { to, bytes });
        }
    }

    /// Renames the screen: computers see the new name in the announcement and in the next connection's hello.
    pub fn rename(&mut self, name: &str) {
        let name = name.trim();
        if name.is_empty() || name == self.name {
            return;
        }
        self.name = name.into();
        self.reannounce();
    }

    /// Opens pairing with a new PIN, shown for [`PIN_LIFE_MS`], or closes it.
    pub fn pairing(&mut self, open: bool, now_ms: f64) {
        self.pin = open.then(|| (odp::pair::new_pin(), now_ms));
        let pin = self.pin.as_ref().map(|(p, _)| p.clone());
        for l in &mut self.links {
            l.web.set_pin(pin.clone());
        }
        self.event(json!({"t": "pin", "pin": pin}));
    }

    /// A computer connected (`from` its address) and the app opened a media socket for it on `udp_port`.
    pub fn accepted(&mut self, conn: u32, from: &str, udp_port: u16) {
        let mut web = Web::new(&self.name, self.caps.clone(), Some(self.secret));
        web.udp_port = udp_port;
        for (id, key) in &self.known {
            web.know(id, *key);
        }
        for (id, c) in &self.choices {
            web.chosen(id, *c);
        }
        web.set_pin(self.pin.as_ref().map(|(p, _)| p.clone()));
        web.connected();
        self.links.push(Link { conn, web, from: from.into(), id: String::new(), host: String::new(), showing: false, showed: false, watching: false, heard_ms: 0.0 });
    }

    /// The connection closed (the computer went, or the network).
    pub fn closed(&mut self, conn: u32) {
        let lost = self.links.iter().find(|l| l.conn == conn).filter(|l| l.showing).map(|l| format!("The connection to {} was lost.", l.host));
        self.remove_link(conn);
        self.after_close(conn, lost, false);
    }

    fn drop_link(&mut self, conn: u32, problem: Option<String>) {
        if !self.links.iter().any(|l| l.conn == conn) {
            return;
        }
        self.remove_link(conn);
        self.after_close(conn, problem, true);
    }

    /// The link goes; a meeting room's guest that showed here is forgotten with it (the next person pairs afresh).
    fn remove_link(&mut self, conn: u32) {
        let gone = self.links.iter().find(|l| l.conn == conn).map(|l| (l.web.host_id().to_string(), l.showed));
        self.links.retain(|l| l.conn != conn);
        if let Some((id, true)) = gone {
            if self.guests.contains(&id) && !self.links.iter().any(|l| l.web.host_id() == id) {
                self.known.retain(|(i, _)| *i != id);
                self.guests.retain(|g| *g != id);
                self.event(json!({"t": "forget", "id": id}));
                self.reannounce();
            }
        }
    }

    /// Whatever a closed link leaves behind: its picture goes, and the app closes the socket if this side closed it.
    fn after_close(&mut self, conn: u32, problem: Option<String>, close: bool) {
        if close {
            self.out.push(Act::Close { conn });
        }
        if let Some(text) = problem {
            self.event(json!({"t": "problem", "text": text}));
        }
        self.showing_changed(conn);
    }

    /// Says "stopped" when a computer showing went away without saying so; the focus moves to the newest left.
    fn showing_changed(&mut self, gone: u32) {
        let Some(i) = self.showing.iter().position(|(c, _)| *c == gone) else { return };
        let (_, host) = self.showing.remove(i);
        self.event(json!({"t": "stopped", "slot": gone, "host": host}));
        self.refocus(gone);
        self.tell_presenters(0.0);
    }

    fn refocus(&mut self, gone: u32) {
        if self.focus == Some(gone) {
            self.focus = self.showing.last().map(|(c, _)| *c);
            if let Some(f) = self.focus {
                self.event(json!({"t": "focus", "slot": f}));
            }
        }
    }

    pub fn control(&mut self, conn: u32, bytes: &[u8], now_ms: f64) {
        self.with(conn, now_ms, |w, now_us| w.control(bytes, now_us));
    }

    pub fn media(&mut self, conn: u32, datagram: &[u8], now_ms: f64) {
        if let Some(l) = self.links.iter_mut().find(|l| l.conn == conn) {
            l.heard_ms = now_ms;
        }
        self.with(conn, now_ms, |w, now_us| w.media(datagram, now_us));
    }

    /// Once a second or so: clock pings to the computer showing, a PIN that ran out, a computer gone quiet.
    pub fn tick(&mut self, now_ms: f64) {
        // A PIN that ran out goes; a meeting room's is renewed.
        if self.pin.as_ref().is_some_and(|(_, at)| now_ms - at >= PIN_LIFE_MS) {
            self.pairing(self.room, now_ms);
        }
        let quiet: Vec<(u32, String)> = self.links.iter().filter(|l| l.showing && now_ms - l.heard_ms > SILENT_MS).map(|l| (l.conn, l.host.clone())).collect();
        for (conn, host) in quiet {
            self.drop_link(conn, Some(format!("{host} stopped answering, so its picture was taken off this screen.")));
        }
        for conn in self.slots() {
            self.with(conn, now_ms, |w, now_us| w.ping(now_us));
        }
    }

    /// A game controller's whole state (index 0..3), from the app's polling (each frame is fine): to the focused
    /// computer when it takes controllers, when it changes, again every 100 ms while held and three times at rest.
    pub fn pad(&mut self, pad: odp::input::Pad, now_ms: f64) {
        let Some(conn) = self.focus else { return };
        if !self.links.iter().any(|l| l.conn == conn && l.web.controllers()) {
            return;
        }
        let i = (pad.index as usize).min(3);
        let send = match self.pads[i] {
            Some(s) if s.pad == pad => now_ms - s.at_ms >= 100.0 && (!pad.at_rest() || s.rest_left > 0),
            _ => true,
        };
        if !send {
            return;
        }
        let rest_left = match self.pads[i] {
            Some(s) if s.pad == pad && pad.at_rest() => s.rest_left.saturating_sub(1),
            _ if pad.at_rest() => 2,
            _ => 0,
        };
        self.pads[i] = Some(PadSent { pad, rest_left, at_ms: now_ms });
        self.with(conn, now_ms, |w, _| w.pad(pad));
    }

    /// The remote's pointer (LG's Magic Remote), 0..65535 across the focused computer's picture, with its buttons
    /// (odp::input::buttons) and wheel (1/120 notches): to the focused computer.
    pub fn pointer(&mut self, x: u16, y: u16, buttons: u8, wheel: i16, now_ms: f64) {
        if let Some(conn) = self.focus {
            self.with(conn, now_ms, |w, _| w.pointer(x, y, buttons, wheel));
        }
    }

    /// A key on the remote, as a USB HID usage, to the focused computer.
    pub fn key(&mut self, usage: u16, down: bool, modifiers: u8, now_ms: f64) {
        if let Some(conn) = self.focus {
            self.with(conn, now_ms, |w, _| w.key(usage, down, modifiers));
        }
    }

    /// `slot`'s delay from capture to picture, measured (sync.latency).
    pub fn latency(&mut self, slot: u32, video_us: i64, now_ms: f64) {
        self.with(slot, now_ms, |w, _| w.latency(video_us));
    }

    /// `slot`'s decoder couldn't use a frame: its next is a key frame.
    pub fn decoder_failed(&mut self, slot: u32, now_ms: f64) {
        self.with(slot, now_ms, |w, _| w.decoder_failed());
    }

    /// An owner (or the screen's own settings) ends a presenter: its link closes and its picture goes; a meeting
    /// room's guest is forgotten with it.
    pub fn end(&mut self, slot: u32) {
        // It hears the screen is done with it, as from the other screens.
        self.with(slot, 0.0, |w, _| w.say(&odp::control::Message::Bye));
        self.drop_link(slot, None);
    }

    fn shown(&self, conn: u32) -> bool {
        self.showing.iter().any(|(c, _)| *c == conn)
    }

    pub fn showing(&self) -> bool {
        !self.showing.is_empty()
    }

    /// Takes a computer's picture off (another took its place): its link closes.
    fn take_off(&mut self, conn: u32) {
        if let Some(l) = self.links.iter_mut().find(|l| l.conn == conn) {
            l.showing = false;
        }
        self.drop_link(conn, None);
    }

    /// Who shows now, to each owner watching (room.presenters).
    fn tell_presenters(&mut self, now_ms: f64) {
        let list: Vec<odp::control::Presenter> = self.showing.iter().map(|(c, h)| odp::control::Presenter { slot: *c, name: h.clone(), id: None }).collect();
        let watchers: Vec<u32> = self.links.iter().filter(|l| l.watching).map(|l| l.conn).collect();
        for w in watchers {
            let m = odp::control::Message::RoomPresenters { list: list.clone() };
            self.with(w, now_ms, |web, _| web.say(&m));
        }
    }

    /// Runs `f` on one connection's receiver, then does what it asks.
    fn with(&mut self, conn: u32, now_ms: f64, f: impl FnOnce(&mut Web, i64)) {
        let Some(l) = self.links.iter_mut().find(|l| l.conn == conn) else { return };
        f(&mut l.web, (now_ms * 1000.0) as i64);
        let outs = l.web.take();
        for o in outs {
            match o {
                Out::Control(bytes) => self.out.push(Act::Send { conn, bytes }),
                Out::Media(bytes) => self.out.push(Act::Media { conn, bytes }),
                Out::Frame { data, show_at_us, captured_us, key } => {
                    if self.shown(conn) {
                        self.out.push(Act::Frame { slot: conn, data, show_at_us, captured_us, key });
                    }
                }
                Out::Audio { data, play_at_us } => {
                    if self.focus == Some(conn) {
                        self.out.push(Act::Audio { data, play_at_us });
                    }
                }
                Out::Event(e) => self.web_event(conn, &e, now_ms),
            }
        }
    }

    fn web_event(&mut self, conn: u32, e: &str, now_ms: f64) {
        let Ok(v) = serde_json::from_str::<Value>(e) else { return };
        match v["t"].as_str().unwrap_or("") {
            // The screen's PIN is this one's, not each link's.
            "pin" => {}
            "paired" => {
                let (Some(id), Some(key)) = (v["id"].as_str(), v["key"].as_str().and_then(unb64).and_then(|k| <[u8; 32]>::try_from(k).ok())) else { return };
                let host = v["host"].as_str().unwrap_or("").to_string();
                self.know(id, key);
                if let Some(l) = self.links.iter_mut().find(|l| l.conn == conn) {
                    l.host = host.clone();
                    l.id = id.to_string();
                }
                // A meeting room's: a guest (the app doesn't keep it) and the next person's PIN at once; otherwise the
                // PIN is used and leaves the screen.
                let guest = self.room;
                if guest && !self.guests.iter().any(|g| g == id) {
                    self.guests.push(id.to_string());
                }
                self.pairing(self.room, now_ms);
                self.reannounce();
                self.event(json!({"t": "paired", "host": host, "id": id, "key": b64(&key), "guest": guest}));
            }
            "started" => {
                let host = v["host"].as_str().unwrap_or("").to_string();
                // Side by side up to what the TV shows at once; past that, the one showing longest makes way.
                if !self.shown(conn) && self.showing.len() >= self.tiles {
                    let (oldest, _) = self.showing[0].clone();
                    self.take_off(oldest);
                }
                if let Some(l) = self.links.iter_mut().find(|l| l.conn == conn) {
                    l.host = host.clone();
                    l.showing = true;
                    l.showed = true;
                    l.heard_ms = now_ms;
                }
                if !self.shown(conn) {
                    self.showing.push((conn, host));
                }
                // The newest is focused (the remote's keys and the sound go to it).
                self.focus = Some(conn);
                let mut ev = v.clone();
                ev["slot"] = json!(conn);
                ev["slots"] = json!(self.slots());
                self.out.push(Act::Event(ev.to_string()));
                self.tell_presenters(now_ms);
            }
            "stopped" => {
                if let Some(l) = self.links.iter_mut().find(|l| l.conn == conn) {
                    l.showing = false;
                }
                if self.shown(conn) {
                    self.showing.retain(|(c, _)| *c != conn);
                    self.event(json!({"t": "stopped", "slot": conn, "host": v["host"]}));
                    self.refocus(conn);
                    self.tell_presenters(now_ms);
                }
            }
            // Moderating (ODP 1.1): an owner watches who shows, or ends a presenter; a guest is told no.
            "room.watch" | "room.end" => {
                let id = self.links.iter().find(|l| l.conn == conn).map(|l| l.web.host_id().to_string()).unwrap_or_default();
                if !self.owner(&id) {
                    let m = odp::control::Message::Error { id: None, code: "not_owner".into(), text: "Only a computer paired with this screen outside a meeting can see or end who shows.".into() };
                    self.with(conn, now_ms, |w, _| w.say(&m));
                    return;
                }
                if v["t"] == "room.watch" {
                    let on = v["on"].as_bool().unwrap_or(false);
                    if let Some(l) = self.links.iter_mut().find(|l| l.conn == conn) {
                        l.watching = on;
                    }
                    if on {
                        self.tell_presenters(now_ms);
                    }
                } else if let Some(slot) = v["slot"].as_u64() {
                    self.end(slot as u32);
                }
            }
            "timing" => {
                if let Some(id) = v["host_id"].as_str().filter(|i| !i.is_empty()) {
                    self.chosen(id, Choice { later_ms: v["later_ms"].as_i64().unwrap_or(0), live: v["live"].as_bool().unwrap_or(false) });
                }
                let mut ev = v.clone();
                ev["slot"] = json!(conn);
                self.event(ev);
            }
            "controllers" => {}
            "problem" => {
                let text = v["text"].as_str().unwrap_or("").to_string();
                let from = self.links.iter().find(|l| l.conn == conn).map(|l| l.from.clone()).unwrap_or_default();
                let said = plain(&from, &text);
                // The link can't go on: close it (its picture goes with it).
                self.drop_link(conn, said);
            }
            _ => self.out.push(Act::Event(e.to_string())),
        }
    }
}

/// What the screen says when a connection fails, in plain words (as the reference receiver says it).
fn plain(from: &str, e: &str) -> Option<String> {
    let who = if from.is_empty() { "A computer".to_string() } else { format!("A computer at {from}") };
    Some(match e {
        "not pairing" => format!("{who} tried to pair while no PIN was showing."),
        "the PIN doesn't match" => format!("{who} typed a PIN that doesn't match. Type the PIN shown here."),
        "an unpaired host that didn't start pairing" => format!("{who} isn't paired with this screen any more. Add it again with a PIN."),
        _ => format!("{who} couldn't connect ({e})."),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use odp::control::{self, Message};
    use odp::session::Channel;
    use std::io::{Read, Write};
    use std::net::{TcpListener, TcpStream};
    use std::time::Duration;

    fn caps() -> Caps {
        Caps { keyboard: true, audio_channels: 2, decode: vec![control::Decode { codec: "h264".into(), max_w: 1920, max_h: 1080, max_fps: 60, hw: true }], ..Default::default() }
    }

    fn events(acts: &[Act]) -> Vec<Value> {
        acts.iter().filter_map(|a| if let Act::Event(e) = a { serde_json::from_str(e).ok() } else { None }).collect()
    }

    /// A real host (odp::link::host) on a thread, connected through a socket this test pumps into the screen as
    /// connection `conn`; `then` runs on the host's link once it is up and returns datagrams for the screen.
    fn host_link(
        screen: &mut Screen,
        conn: u32,
        host_secret: u8,
        known: Option<[u8; 32]>,
        pin: Option<String>,
        then: impl FnOnce(&mut odp::link::Link<TcpStream>) -> Vec<Vec<u8>> + Send + 'static,
    ) -> (Result<[u8; 32], String>, Vec<Act>) {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let host = std::thread::spawn(move || {
            let id = Identity::from_secret(&[host_secret; 32]);
            let s = TcpStream::connect(addr).unwrap();
            let me = odp::link::Me { identity: &id, id: &format!("host{host_secret}"), name: &format!("Laptop {host_secret}"), caps: Caps::default() };
            let mut link = odp::link::host(s, me, known, pin.as_deref())?;
            let d = then(&mut link);
            Ok((link.peer_key, d))
        });
        let (mut sock, _) = listener.accept().unwrap();
        sock.set_read_timeout(Some(Duration::from_millis(100))).unwrap();
        screen.accepted(conn, "127.0.0.1", 40000 + conn as u16);
        let mut all = Vec::new();
        let mut buf = [0u8; 8192];
        loop {
            for a in screen.take() {
                match &a {
                    Act::Send { conn: c, bytes } if *c == conn => {
                        let _ = sock.write_all(bytes);
                    }
                    Act::Close { conn: c } if *c == conn => {
                        let _ = sock.shutdown(std::net::Shutdown::Both);
                    }
                    _ => {}
                }
                all.push(a);
            }
            if host.is_finished() {
                // What the host sent last (it may have gone already): read to the end.
                while let Ok(n) = sock.read(&mut buf) {
                    if n == 0 {
                        break;
                    }
                    screen.control(conn, &buf[..n], 1000.0);
                }
                for a in screen.take() {
                    if let Act::Send { conn: c, bytes } = &a {
                        if *c == conn {
                            let _ = sock.write_all(bytes);
                        }
                    }
                    all.push(a);
                }
                break;
            }
            match sock.read(&mut buf) {
                Ok(0) => break,
                Ok(n) => screen.control(conn, &buf[..n], 1000.0),
                Err(_) => {}
            }
        }
        let r: Result<([u8; 32], Vec<Vec<u8>>), String> = host.join().unwrap();
        match r {
            Ok((key, datagrams)) => {
                for d in &datagrams {
                    screen.media(conn, d, 1000.0);
                }
                all.extend(screen.take());
                (Ok(key), all)
            }
            Err(e) => (Err(e), all),
        }
    }

    fn start_cast(link: &mut odp::link::Link<TcpStream>) -> Vec<Vec<u8>> {
        link.send(&Message::SessionStart { id: 1, mode: control::Mode::Mirror, codec: "h264".into(), w: 1280, h: 720, fps: 30, bitrate_kbps: 1000, audio: false, audio_codec: None, group: None, region: None }).unwrap();
        assert!(matches!(link.recv().unwrap(), Some(Message::SessionOk { .. })));
        let (mut sealer, _) = link.session.channel_keys(Channel::Media).open(Channel::Media);
        odp::media::Packetizer::new(odp::media::Kind::Video, 0).frame(&[0, 0, 0, 1, 0x65, 1, 2, 3], 1, true, &mut sealer)
    }

    #[test]
    fn a_tv_that_refused_a_player_says_how_many_it_plays() {
        let mut s = Screen::new("TV", caps(), Some([7; 32]));
        assert_eq!(s.caps.streams, 0, "not said until the TV refuses one");
        s.set_tiles(1);
        assert_eq!(s.caps.streams, 1);
        s.set_tiles(9);
        assert_eq!(s.caps.streams, MAX_TILES as u8);
    }

    #[test]
    fn pairs_with_the_pin_on_screen_then_shows_and_a_second_computer_takes_over() {
        let mut s = Screen::new("Lounge TV", caps(), None);
        s.listening(54330, [192, 168, 1, 20]);
        s.pairing(true, 0.0);
        let pin = events(&s.take()).iter().find_map(|e| e["pin"].as_str().map(str::to_string)).unwrap();

        // A wrong PIN first: said in plain words, and the PIN stays.
        let wrong = if pin == "000000" { "111111" } else { "000000" }.to_string();
        let (r, acts) = host_link(&mut s, 1, 7, None, Some(wrong), |_| Vec::new());
        assert!(r.is_err());
        assert!(events(&acts).iter().any(|e| e["text"].as_str().is_some_and(|t| t.contains("doesn't match"))), "{acts:?}");
        assert!(acts.contains(&Act::Close { conn: 1 }));

        // The right PIN pairs; the PIN leaves the screen; the announcement says it's paired.
        let (r, acts) = host_link(&mut s, 2, 7, None, Some(pin.clone()), |_| Vec::new());
        let key = r.unwrap();
        assert_eq!(key, Identity::from_secret(&s.secret()).public());
        let ev = events(&acts);
        assert!(ev.iter().any(|e| e["t"] == "paired" && e["host"] == "Laptop 7"));
        assert!(ev.iter().any(|e| e["t"] == "pin" && e["pin"].is_null()));
        assert!(acts.iter().any(|a| matches!(a, Act::Mdns { bytes, .. } if String::from_utf8_lossy(bytes).contains("paired=1"))));
        s.closed(2);

        // Back as a paired computer: it shows, and its frame comes through.
        let (_, acts) = host_link(&mut s, 3, 7, Some(key), None, start_cast);
        assert!(events(&acts).iter().any(|e| e["t"] == "started" && e["host"] == "Laptop 7"));
        assert!(acts.iter().any(|a| matches!(a, Act::Frame { key: true, .. })), "{acts:?}");
        assert!(s.showing());

        // A second paired computer starts showing: side by side, each in its slot, the newest focused.
        s.pairing(true, 2000.0);
        let pin2 = events(&s.take()).iter().find_map(|e| e["pin"].as_str().map(str::to_string)).unwrap();
        let (r, _) = host_link(&mut s, 4, 9, None, Some(pin2), |_| Vec::new());
        let key2 = r.unwrap();
        s.closed(4);
        let (_, acts) = host_link(&mut s, 5, 9, Some(key2), None, start_cast);
        assert!(!acts.contains(&Act::Close { conn: 3 }), "both show");
        assert!(events(&acts).iter().any(|e| e["t"] == "started" && e["host"] == "Laptop 9" && e["slot"] == 5 && e["slots"] == json!([3, 5])));
        assert!(acts.iter().any(|a| matches!(a, Act::Frame { slot: 5, .. })));
        assert_eq!(s.slots(), vec![3, 5]);
        assert_eq!(s.focus, Some(5));
        s.focus(3);
        assert!(events(&s.take()).iter().any(|e| e["t"] == "focus" && e["slot"] == 3));

        // A TV that plays one picture at a time: the one showing longest makes way.
        s.set_tiles(1);
        let acts = s.take();
        assert!(acts.contains(&Act::Close { conn: 3 }));
        assert!(events(&acts).iter().any(|e| e["t"] == "stopped" && e["slot"] == 3));
        assert_eq!(s.slots(), vec![5]);
        assert_eq!(s.focus, Some(5));

        // It goes quiet: after 20 s its picture goes, said on the screen.
        s.tick(1000.0 + SILENT_MS + 1.0);
        let ev = events(&s.take());
        assert!(ev.iter().any(|e| e["t"] == "stopped"));
        assert!(ev.iter().any(|e| e["text"].as_str().is_some_and(|t| t.contains("stopped answering"))));
        assert!(!s.showing());
    }

    /// Pairs host `n` with the PIN on screen; returns its key and the events.
    fn pair(s: &mut Screen, conn: u32, n: u8, now: f64) -> ([u8; 32], Vec<Value>) {
        if s.pin.is_none() {
            s.pairing(true, now);
        }
        let pin = s.pin.clone().unwrap().0;
        s.take();
        let (r, acts) = host_link(s, conn, n, None, Some(pin), |_| Vec::new());
        s.closed(conn);
        (r.unwrap(), events(&acts))
    }

    #[test]
    fn a_meeting_room_keeps_a_pin_open_and_forgets_each_guest_after_it_showed() {
        let mut s = Screen::new("Boardroom", caps(), None);
        s.listening(54330, [10, 0, 0, 5]);
        // An owner paired beforehand.
        let (owner_key, _) = pair(&mut s, 1, 4, 0.0);
        s.set_room(true, 100.0);
        let ev = events(&s.take());
        assert!(ev.iter().any(|e| e["t"] == "room" && e["on"] == true));
        assert!(ev.iter().any(|e| e["t"] == "pin" && e["pin"].is_string()), "a PIN shows at once");

        // A guest pairs: told it's a guest, and the next person's PIN is there at once.
        let (guest_key, ev) = pair(&mut s, 2, 6, 200.0);
        assert!(ev.iter().any(|e| e["t"] == "paired" && e["guest"] == true));
        assert!(s.pin.is_some(), "the PIN stays open in a meeting room");

        // The guest may not watch who shows.
        let (_, acts) = host_link(&mut s, 3, 6, Some(guest_key), None, |link| {
            link.send(&Message::RoomWatch { on: true }).unwrap();
            let _ = link.stream().set_read_timeout(Some(Duration::from_secs(3)));
            match link.recv() {
                Ok(Some(Message::Error { code, .. })) => assert_eq!(code, "not_owner"),
                other => panic!("{other:?}"),
            }
            Vec::new()
        });
        let _ = acts;
        s.closed(3);

        // The owner watches, while the guest shows: it hears the presenters.
        let (_, _) = host_link(&mut s, 4, 6, Some(guest_key), None, start_cast);
        assert_eq!(s.slots(), vec![4]);
        let (_, _) = host_link(&mut s, 5, 4, Some(owner_key), None, |link| {
            link.send(&Message::RoomWatch { on: true }).unwrap();
            let _ = link.stream().set_read_timeout(Some(Duration::from_secs(3)));
            loop {
                match link.recv() {
                    Ok(Some(Message::RoomPresenters { list })) => {
                        assert_eq!(list.iter().map(|p| p.name.as_str()).collect::<Vec<_>>(), vec!["Laptop 6"]);
                        break;
                    }
                    Ok(Some(_)) => continue,
                    other => panic!("{other:?}"),
                }
            }
            link.send(&Message::RoomEnd { slot: 4 }).unwrap();
            Vec::new()
        });
        // Pump what the owner sent after the host thread finished.
        let acts = s.take();
        let _ = acts;
        // The owner's room.end reached the screen: the guest's link is closed and, having shown, the guest forgotten.
        let mut ended = false;
        for _ in 0..20 {
            if !s.slots().contains(&4) {
                ended = true;
                break;
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        assert!(ended, "the guest was ended");
        let ev = events(&s.take());
        let _ = ev;
        assert!(!s.known.iter().any(|(i, _)| i == "host6"), "the guest is forgotten after it showed and left");
        assert!(s.known.iter().any(|(i, _)| i == "host4"), "the owner stays");
    }

    #[test]
    fn controllers_go_to_the_focused_computer_when_it_takes_them() {
        let mut s = Screen::new("TV", caps(), None);
        let (key, _) = pair(&mut s, 1, 8, 0.0);
        let (_, _) = host_link(&mut s, 2, 8, Some(key), None, |link| {
            let d = start_cast(link);
            link.send(&Message::Controllers { on: true }).unwrap();
            d
        });
        // The controllers message may still be in the socket: the screen hears it on the next read.
        let a = odp::input::Pad { index: 0, buttons: odp::input::pad::A, ..Default::default() };
        let mut sent = Vec::new();
        for i in 0..40 {
            s.pad(a, 1000.0 + i as f64 * 20.0);
            sent.extend(s.take().into_iter().filter(|x| matches!(x, Act::Media { conn: 2, .. })));
        }
        // Held for 800 ms: the first state, then about every 100 ms.
        assert!(sent.len() >= 5 && sent.len() <= 10, "{}", sent.len());
        // At rest: three more, then nothing.
        let rest = odp::input::Pad::default();
        let mut after = 0;
        for i in 0..40 {
            s.pad(rest, 2000.0 + i as f64 * 20.0);
            after += s.take().into_iter().filter(|x| matches!(x, Act::Media { conn: 2, .. })).count();
        }
        assert_eq!(after, 3);
    }

    #[test]
    fn the_remotes_pointer_goes_to_the_focused_computer() {
        let mut s = Screen::new("TV", caps(), None);
        // Nothing showing: the pointer goes nowhere.
        s.pointer(100, 200, odp::input::buttons::LEFT, 0, 0.0);
        assert!(s.take().is_empty());
        let (key, _) = pair(&mut s, 1, 8, 0.0);
        let (_, _) = host_link(&mut s, 2, 8, Some(key), None, start_cast);
        s.take();
        s.pointer(32768, 16384, odp::input::buttons::LEFT, 0, 1000.0);
        s.pointer(32768, 16384, 0, -120, 1010.0);
        let sent = s.take().into_iter().filter(|x| matches!(x, Act::Media { conn: 2, .. })).count();
        assert_eq!(sent, 2, "each move, button or wheel change is one datagram to the computer showing");
    }

    #[test]
    fn a_computer_without_a_pin_on_screen_is_told_and_the_pin_runs_out() {
        let mut s = Screen::new("TV", caps(), None);
        let (r, acts) = host_link(&mut s, 1, 3, None, Some("123456".into()), |_| Vec::new());
        assert!(r.is_err());
        assert!(events(&acts).iter().any(|e| e["text"].as_str().is_some_and(|t| t.contains("no PIN was showing"))));
        s.pairing(true, 0.0);
        s.take();
        s.tick(PIN_LIFE_MS - 1.0);
        assert!(events(&s.take()).iter().all(|e| e["t"] != "pin"));
        s.tick(PIN_LIFE_MS);
        assert!(events(&s.take()).iter().any(|e| e["t"] == "pin" && e["pin"].is_null()));
    }

    #[test]
    fn a_rename_is_announced_with_a_goodbye_for_the_old_name() {
        let mut s = Screen::new("TV", caps(), Some([5; 32]));
        s.listening(54331, [10, 0, 0, 2]);
        s.take();
        s.rename("Kitchen");
        let acts = s.take();
        assert_eq!(acts.len(), 2);
        assert!(matches!(&acts[1], Act::Mdns { to: None, bytes } if String::from_utf8_lossy(bytes).contains("name=Kitchen")));
        assert_eq!(s.name(), "Kitchen");
    }
}
