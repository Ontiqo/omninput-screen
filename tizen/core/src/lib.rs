//! Omninput Screen for Samsung TVs (Tizen): the screen's receiver, as WebAssembly. It runs odp's web receiver
//! (`odp-web`: pairing, encryption, the shared clock, frames) once for each computer connected, over the TV's own
//! sockets: the app listens on 54330 (or the next free port) and takes media on UDP, as every ODP screen does, so
//! nothing on the computer changes for a Samsung TV.
//!
//! What this adds to odp-web is the screen's part: one PIN for every connection, which runs out after five minutes;
//! one computer showing at a time (a new one takes over); a computer that stops answering taken off the screen; the
//! problems said in plain words; and the DNS-SD announcement ([`mdns`]).
//!
//! Sans I/O, as odp-web: the app's sockets hand over what arrives ([`Screen::control`], [`Screen::media`],
//! [`Screen::mdns`]) and do what comes back ([`Act`]). `wasm` exports it to JavaScript.

pub mod mdns;
pub mod wasm;

use odp::control::Caps;
use odp::keys::Identity;
use odp::link::{b64, unb64};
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
    /// An encoded frame of the computer showing (H.264 or HEVC, Annex B): when to show it and when it was captured, on
    /// this TV's clock (microseconds since 1970; 0 while the clock is being measured).
    Frame { data: Vec<u8>, show_at_us: i64, captured_us: i64, key: bool },
    /// 10 ms of sound (16-bit PCM, 48 kHz stereo), and when to play it (0: now).
    Audio { data: Vec<u8>, play_at_us: i64 },
    /// An mDNS packet: to 224.0.0.251:5353 (`to` None), or to one asker.
    Mdns { to: Option<([u8; 4], u16)>, bytes: Vec<u8> },
}

struct Link {
    conn: u32,
    web: Web,
    /// The computer's address, for what the screen says.
    from: String,
    host: String,
    showing: bool,
    /// When the computer was last heard from (media or clock), while showing.
    heard_ms: f64,
}

pub struct Screen {
    name: String,
    caps: Caps,
    secret: [u8; 32],
    id: String,
    fingerprint: String,
    known: Vec<(String, [u8; 32])>,
    links: Vec<Link>,
    /// The PIN on offer and when it was opened.
    pin: Option<(String, f64)>,
    announce: Option<mdns::Announce>,
    /// The connection showing now, and its computer's name.
    showing: Option<(u32, String)>,
    out: Vec<Act>,
}

impl Screen {
    /// `secret`: this screen's identity key from before (None: a new one; [`Screen::secret`] to keep it).
    pub fn new(name: &str, caps: Caps, secret: Option<[u8; 32]>) -> Screen {
        let identity = secret.map(|s| Identity::from_secret(&s)).unwrap_or_else(Identity::generate);
        Screen {
            name: name.into(),
            caps,
            secret: identity.secret(),
            id: identity.fingerprint().replace('-', "").to_lowercase(),
            fingerprint: identity.fingerprint(),
            known: Vec::new(),
            links: Vec::new(),
            pin: None,
            announce: None,
            showing: None,
            out: Vec::new(),
        }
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

    /// Forgets every computer paired with this screen; their connections close.
    pub fn forget_all(&mut self) {
        self.known.clear();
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
        web.set_pin(self.pin.as_ref().map(|(p, _)| p.clone()));
        web.connected();
        self.links.push(Link { conn, web, from: from.into(), host: String::new(), showing: false, heard_ms: 0.0 });
    }

    /// The connection closed (the computer went, or the network).
    pub fn closed(&mut self, conn: u32) {
        let lost = self.links.iter().find(|l| l.conn == conn).filter(|l| l.showing).map(|l| format!("The connection to {} was lost.", l.host));
        self.links.retain(|l| l.conn != conn);
        self.after_close(conn, lost, false);
    }

    fn drop_link(&mut self, conn: u32, problem: Option<String>) {
        if !self.links.iter().any(|l| l.conn == conn) {
            return;
        }
        self.links.retain(|l| l.conn != conn);
        self.after_close(conn, problem, true);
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

    /// Says "stopped" when the computer showing went away without saying so.
    fn showing_changed(&mut self, gone: u32) {
        if self.shown() == Some(gone) {
            let host = self.showing.take().map(|(_, h)| h).unwrap_or_default();
            self.event(json!({"t": "stopped", "host": host}));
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
        if self.pin.as_ref().is_some_and(|(_, at)| now_ms - at >= PIN_LIFE_MS) {
            self.pairing(false, now_ms);
        }
        let quiet = self.links.iter().find(|l| l.showing && now_ms - l.heard_ms > SILENT_MS).map(|l| (l.conn, l.host.clone()));
        if let Some((conn, host)) = quiet {
            self.drop_link(conn, Some(format!("{host} stopped answering, so its picture was taken off this screen.")));
        }
        if let Some(conn) = self.shown() {
            self.with(conn, now_ms, |w, now_us| w.ping(now_us));
        }
    }

    /// A key on the remote, as a USB HID usage, to the computer showing.
    pub fn key(&mut self, usage: u16, down: bool, modifiers: u8, now_ms: f64) {
        if let Some(conn) = self.shown() {
            self.with(conn, now_ms, |w, _| w.key(usage, down, modifiers));
        }
    }

    /// This screen's delay from capture to picture, measured (sync.latency).
    pub fn latency(&mut self, video_us: i64, now_ms: f64) {
        if let Some(conn) = self.shown() {
            self.with(conn, now_ms, |w, _| w.latency(video_us));
        }
    }

    /// The decoder couldn't use a frame: the next is a key frame.
    pub fn decoder_failed(&mut self, now_ms: f64) {
        if let Some(conn) = self.shown() {
            self.with(conn, now_ms, |w, _| w.decoder_failed());
        }
    }

    fn shown(&self) -> Option<u32> {
        self.showing.as_ref().map(|(c, _)| *c)
    }

    pub fn showing(&self) -> bool {
        self.showing.is_some()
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
                    if self.shown() == Some(conn) {
                        self.out.push(Act::Frame { data, show_at_us, captured_us, key });
                    }
                }
                Out::Audio { data, play_at_us } => {
                    if self.shown() == Some(conn) {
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
                }
                // The PIN is used: it leaves the screen.
                self.pairing(false, now_ms);
                self.reannounce();
                self.event(json!({"t": "paired", "host": host, "id": id, "key": b64(&key)}));
            }
            "started" => {
                let host = v["host"].as_str().unwrap_or("").to_string();
                // One computer shows at a time: a new one takes over from the one before.
                if let Some(before) = self.shown().filter(|c| *c != conn) {
                    if let Some(l) = self.links.iter_mut().find(|l| l.conn == before) {
                        l.showing = false;
                    }
                    self.showing = None;
                    self.out.push(Act::Close { conn: before });
                    self.links.retain(|l| l.conn != before);
                }
                if let Some(l) = self.links.iter_mut().find(|l| l.conn == conn) {
                    l.host = host.clone();
                    l.showing = true;
                    l.heard_ms = now_ms;
                }
                self.showing = Some((conn, host));
                self.out.push(Act::Event(e.to_string()));
            }
            "stopped" => {
                if let Some(l) = self.links.iter_mut().find(|l| l.conn == conn) {
                    l.showing = false;
                }
                if self.shown() == Some(conn) {
                    self.showing = None;
                    self.out.push(Act::Event(e.to_string()));
                }
            }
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

        // A second paired computer starts showing: it takes over, the first one's link closes.
        s.pairing(true, 2000.0);
        let pin2 = events(&s.take()).iter().find_map(|e| e["pin"].as_str().map(str::to_string)).unwrap();
        let (r, _) = host_link(&mut s, 4, 9, None, Some(pin2), |_| Vec::new());
        let key2 = r.unwrap();
        s.closed(4);
        let (_, acts) = host_link(&mut s, 5, 9, Some(key2), None, start_cast);
        assert!(acts.contains(&Act::Close { conn: 3 }));
        assert!(events(&acts).iter().any(|e| e["t"] == "started" && e["host"] == "Laptop 9"));
        assert!(acts.iter().any(|a| matches!(a, Act::Frame { .. })));

        // It goes quiet: after 20 s its picture goes, said on the screen.
        s.tick(1000.0 + SILENT_MS + 1.0);
        let ev = events(&s.take());
        assert!(ev.iter().any(|e| e["t"] == "stopped"));
        assert!(ev.iter().any(|e| e["text"].as_str().is_some_and(|t| t.contains("stopped answering"))));
        assert!(!s.showing());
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
