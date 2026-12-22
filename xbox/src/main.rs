// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Omninput Screen for Xbox: the console shows computers' screens on its TV (an ODP receiver, odp-receiver). A UWP
//! app (CoreApplication) on the console; `--window` runs the same in a desktop window, for checks on a PC.
//!
//! At rest it shows its name and, when A is pressed, a PIN to pair with; a computer showing is decoded on the
//! console's video hardware (H.264, or HEVC where it has the decoder), its sound plays, and the controller's buttons
//! go back to it as keys (or as a controller, to a computer that takes them); a keyboard, a mouse or a media remote on
//! the console works too. A paired computer may rename the console (it is a screen nobody sits at).
#![windows_subsystem = "windows"]

mod audio;
mod here;
mod input;
mod pad;
mod playout;
mod text;
mod video;

use odp_receiver::{Config, Event, Receiver};
use std::sync::mpsc;
use std::sync::Mutex;
use std::time::{Duration, Instant};

/// The resting screen dims after this long with nothing done here (against burn-in; a button brings it back).
const DIM_AFTER: Duration = Duration::from_secs(600);

/// The resting screen's drift against burn-in: a new place each minute, round a small circle of eight (layout units).
fn drift() -> (f32, f32) {
    const PLACES: [(f32, f32); 8] = [(0.0, 0.0), (10.0, 4.0), (14.0, -6.0), (4.0, -12.0), (-8.0, -10.0), (-14.0, 0.0), (-10.0, 10.0), (2.0, 12.0)];
    let minute = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs() / 60).unwrap_or(0);
    PLACES[(minute % 8) as usize]
}

/// Acting as an original Xbox One (checks on a Series X or a PC): `--as-xbox-one`, or a file named `as-xbox-one` in the
/// app's LocalState folder (a console app takes no arguments): no HEVC or AV1, 1080p at most, Direct3D feature level 10_0.
pub fn as_xbox_one() -> bool {
    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *ON.get_or_init(|| {
        std::env::args().any(|a| a == "--as-xbox-one")
            || windows::Storage::ApplicationData::Current()
                .and_then(|d| d.LocalFolder())
                .and_then(|f| f.Path())
                .is_ok_and(|p| std::path::Path::new(&p.to_string()).join("as-xbox-one").exists())
    })
}

/// A line in the app's own log (LocalState\omninput-screen.log on the console, read through Device Portal), or on
/// standard error in a desktop window.
pub fn log(line: &str) {
    let folder = windows::Storage::ApplicationData::Current().and_then(|d| d.LocalFolder()).and_then(|f| f.Path());
    match folder {
        Ok(p) => {
            use std::io::Write;
            if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(std::path::Path::new(&p.to_string()).join("omninput-screen.log")) {
                let _ = writeln!(f, "{line}");
            }
        }
        Err(_) => eprintln!("{line}"),
    }
}

/// The app's state between frames, whichever window it draws in.
struct App {
    receiver: Receiver,
    events: mpsc::Receiver<Event>,
    video: video::Video,
    sound: Option<audio::Sound>,
    pad: pad::Pad,
    /// The keyboard, mouse and remote (input.rs), filled by the window's events.
    input: input::Queue,
    /// Modifier keys held on the keyboard (odp's bits).
    modifiers: u8,
    name: String,
    pin: Option<String>,
    address: String,
    /// Something to say on the resting screen, and since when: it goes after a minute, or once a computer pairs or shows.
    problem: Option<(String, Instant)>,
    /// The computer showing now (its slot), and whether the decoder needs a key frame.
    showing: Option<u32>,
    /// This screen's panel over the picture (here.rs).
    here: here::Here,
    /// Every computer showing here (slot, codec, its name), in the order they started: when the one on screen stops, the one
    /// before it shows again.
    started: Vec<(u32, String, String)>,
    drawn_rest: Option<Instant>,
    /// When someone last did something here (a button, a cast ending): the resting screen dims after a quiet spell.
    active: Instant,
    /// When this app last opened pairing by itself.
    opened: Option<Instant>,
    /// The settings menu at rest: open, and the line chosen.
    menu: Option<usize>,
    /// The settings' page (omninput-screen SCREENS.md): the list, About, or "Forget the computers paired here?".
    page: Page,
    /// A name being typed on the console's keyboard (Rename this screen), and what it showed last.
    naming: Option<text::Entry>,
    naming_shown: String,
    /// The keyboard closed with this typed: the first line asks whether to keep it.
    keep_name: Option<String>,
    /// The DNS-SD registration (kept while the app runs).
    _announced: Option<windows::Networking::Sockets::StreamSocketListener>,
}

fn data_dir() -> std::path::PathBuf {
    windows::Storage::ApplicationData::Current()
        .and_then(|d| d.LocalFolder())
        .and_then(|f| f.Path())
        .map(|p| std::path::PathBuf::from(p.to_string()))
        .unwrap_or_else(|_| std::env::temp_dir().join("omninput-screen-xbox"))
        .join("odp")
}

fn device_name() -> String {
    windows::Security::ExchangeActiveSyncProvisioning::EasClientDeviceInformation::new()
        .and_then(|d| d.FriendlyName())
        .map(|n| n.to_string())
        .ok()
        .filter(|n| !n.trim().is_empty())
        .unwrap_or_else(|| "Xbox".into())
}

/// Computers find the console on the network (DNS-SD `_odp-receiver._tcp`, as the TV apps announce themselves): its
/// name, port and fingerprint (`fp`), through Windows' own DNS-SD. The registration lasts while the result lives.
fn announce(name: &str, port: u16, fingerprint: &str) -> windows::core::Result<windows::Networking::Sockets::StreamSocketListener> {
    use windows::core::HSTRING;
    use windows::Networking::Connectivity::NetworkInformation;
    use windows::Networking::{HostName, HostNameType};
    let host = NetworkInformation::GetHostNames()?
        .into_iter()
        .find(|h| h.Type().ok() == Some(HostNameType::DomainName))
        .and_then(|h| h.CanonicalName().ok())
        .map(|n| n.to_string())
        .unwrap_or_else(|| "xbox".into());
    let host = if host.contains('.') { host } else { format!("{host}.local") };
    let instance = windows::Networking::ServiceDiscovery::Dnssd::DnssdServiceInstance::Create(&HSTRING::from(format!("{name}._odp-receiver._tcp.local")), &HostName::CreateHostName(&HSTRING::from(host))?, port)?;
    let txt = instance.TextAttributes()?;
    txt.Insert(&HSTRING::from("name"), &HSTRING::from(name))?;
    txt.Insert(&HSTRING::from("fp"), &HSTRING::from(fingerprint))?;
    txt.Insert(&HSTRING::from("v"), &HSTRING::from("1.0"))?;
    txt.Insert(&HSTRING::from("role"), &HSTRING::from("receiver"))?;
    // How someone here brings up the PIN (odp 1.3): A on the controller.
    txt.Insert(&HSTRING::from("pin"), &HSTRING::from("pad"))?;
    // DNS-SD registers against a listener of the app's; the receiver itself listens on `port`.
    let listener = windows::Networking::Sockets::StreamSocketListener::new()?;
    listener.BindServiceNameAsync(&HSTRING::new())?.get()?;
    instance.RegisterStreamSocketListenerAsync(&listener)?.get()?;
    Ok(listener)
}

/// This console's address on the network (where computers can add it by hand).
fn local_ip() -> Option<std::net::IpAddr> {
    let s = std::net::UdpSocket::bind("0.0.0.0:0").ok()?;
    s.connect("192.0.2.1:9").ok()?; // nothing is sent: it only picks the route
    s.local_addr().ok().map(|a| a.ip())
}

impl App {
    fn new(target: video::Target) -> Result<App, String> {
        let mut video = video::Video::new(target)?;
        // Checks: --save <prefix> writes <prefix>-rest.bmp and <prefix>-show.bmp from the swap chain.
        let arg = |name: &str| { let a: Vec<String> = std::env::args().collect(); a.iter().position(|x| x == name).and_then(|i| a.get(i + 1).cloned()) };
        if let Some(prefix) = arg("--save") {
            video.save_rest = Some(format!("{prefix}-rest.bmp").into());
            video.save_show = Some(format!("{prefix}-show.bmp").into());
        }
        // What this console decodes in hardware, and how big (an original Xbox One: H.264 at 1080p only).
        use windows::Win32::Graphics::Direct3D11::{D3D11_DECODER_PROFILE_H264_VLD_NOFGT, D3D11_DECODER_PROFILE_HEVC_VLD_MAIN};
        // H.264 at 4K: the hardware's own answer for H.264 isn't reliable (a Series X says 1080p, yet showed a 4K H.264
        // stream), so it goes by the console: every Xbox with HEVC hardware (One S, One X, Series) takes 4K H.264; an
        // original One (no HEVC hardware) 1080p.
        let hevc = video::decodes_hevc(&video);
        let (hw, hh) = if hevc { (3840, 2160) } else { video.largest(&D3D11_DECODER_PROFILE_H264_VLD_NOFGT) };
        let mut decode = vec![odp::control::Decode { codec: "h264".into(), max_w: hw, max_h: hh, max_fps: 60, hw: true }];
        if hevc {
            let (w, h) = video.largest(&D3D11_DECODER_PROFILE_HEVC_VLD_MAIN);
            decode.push(odp::control::Decode { codec: "hevc".into(), max_w: w, max_h: h, max_fps: 60, hw: true });
        }
        if !as_xbox_one() && video::decodes_av1() {
            decode.push(odp::control::Decode { codec: "av1".into(), max_w: 3840, max_h: 2160, max_fps: 60, hw: true });
        }
        log(&format!("decodes: {}", decode.iter().map(|d| format!("{} {}x{}", d.codec, d.max_w, d.max_h)).collect::<Vec<_>>().join(", ")));
        let caps = odp::control::Caps {
            decode,
            display: Some(odp::control::Display { w: video.size.0, h: video.size.1, refresh: vec![60], ..Default::default() }),
            audio_channels: 2,
            keyboard: true,
            // Its controllers go as controllers to a computer that takes them (ODP 1.1), else as keys.
            controllers: 4,
            // The monitor's other inputs, listed by a computer on the same monitor, to switch to (ODP 1.2).
            inputs: true,
            // One computer's picture at a time (ODP 1.5): more computers than that get combined into one by one of them.
            streams: 1,
            ..Default::default()
        };
        let (tx, events) = mpsc::channel();
        let tx = Mutex::new(tx);
        // Checks (--window): what happens, PIN included, in omninput-screen-xbox.log beside the executable.
        let log = std::env::args().any(|a| a == "--window").then(|| std::env::current_exe().ok().map(|p| p.with_file_name("omninput-screen-xbox.log"))).flatten();
        let dir = data_dir();
        let _ = std::fs::create_dir_all(&dir);
        let receiver = Receiver::start(Config { dir, name: device_name(), port: 0, caps, kiosk: true, bind: if std::env::args().any(|a| a == "--local") { std::net::IpAddr::from([127, 0, 0, 1]) } else { std::net::IpAddr::from([0, 0, 0, 0]) } }, move |e| {
            if let Some(path) = &log {
                let line = match &e {
                    Event::Frame { slot, data, key, .. } => format!("frame slot {slot} {} bytes key {key}", data.len()),
                    Event::Audio { .. } => String::new(),
                    other => format!("{other:?}"),
                };
                if !line.is_empty() {
                    use std::io::Write;
                    if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(path) {
                        let _ = writeln!(f, "{line}");
                    }
                }
            }
            let _ = tx.lock().unwrap().send(e);
        })?;
        let address = local_ip().map(|ip| format!("{ip}:{}", receiver.port())).unwrap_or_default();
        let name = receiver.name();
        // --local (checks): loopback only, so not announced either (announcing listens on the network).
        let local = std::env::args().any(|a| a == "--local");
        let announced = if local { None } else { announce(&name, receiver.port(), &receiver.fingerprint()).map_err(|e| eprintln!("announce: {e}")).ok() };
        // Checks (--save) run on someone's PC: silent.
        let sound = if arg("--save").is_some() { None } else { audio::Sound::new().map_err(|e| eprintln!("{e}")).ok() };
        // A meeting room's screen, as it was left (its own switch, in the settings).
        if std::fs::read_to_string(data_dir().join("room")).is_ok_and(|s| s.trim() == "on") {
            receiver.set_room(true);
        }
        // Checks: --menu opens the settings at once, --room turns the meeting room on (no controller here).
        if std::env::args().any(|a| a == "--room") {
            receiver.set_room(true);
        }
        // Checks: --pair opens pairing at once (no controller to press A with).
        if std::env::args().any(|a| a == "--pair") {
            receiver.pairing(true);
        }
        Ok(App { receiver, events, video, sound, pad: pad::Pad::default(), input: Default::default(), modifiers: 0, menu: std::env::args().any(|a| a == "--menu").then_some(0), page: Page::Main, naming: None, naming_shown: String::new(), keep_name: None, name, pin: None, address, problem: None, showing: None, here: Default::default(), started: Vec::new(), drawn_rest: None, active: Instant::now(), opened: None, _announced: announced })
    }

    /// The settings panel's page (omninput-screen SCREENS.md, "The settings panel"): title, a sentence, lines and hint.
    fn panel(&self) -> Panel {
        self.panel_for(self.page)
    }

    fn panel_for(&self, page: Page) -> Panel {
        let n = self.receiver.hosts().len();
        match page {
            Page::Main => {
                let first = match (&self.keep_name, &self.naming) {
                    (Some(t), _) => format!("Keep the name {t}? A keeps it, B leaves it"),
                    (None, Some(e)) => format!("Name: {}_", e.text()),
                    (None, None) => "Rename this screen…".to_string(),
                };
                let room = if self.receiver.room() { "Stop being a meeting room's screen" } else { "Make this a meeting room's screen" };
                let mut lines = vec![first, room.to_string()];
                // The monitor's other inputs (a computer on the same monitor lists them): the monitor goes there.
                lines.extend(self.receiver.monitor_inputs().into_iter().map(|(_, name)| format!("Switch to {name}")));
                // Once a computer is paired here (a console given away or moved).
                if n > 0 {
                    lines.push("Forget the computers paired here…".into());
                }
                lines.push("About this screen".into());
                lines.push("Close".into());
                Panel { title: "This screen".into(), text: None, lines, hint: "A chooses · B closes".into() }
            }
            Page::About => Panel {
                title: "About this screen".into(),
                text: None,
                lines: vec![
                    format!("Name: {}", self.name),
                    format!("Address: {}", if self.address.is_empty() { "not on a network" } else { &self.address }),
                    format!("Omninput Screen {}", version()),
                    "Back".into(),
                ],
                hint: "A chooses · B goes back".into(),
            },
            Page::Forget => Panel {
                title: if n == 1 { "Forget the computer paired here?".into() } else { format!("Forget the {n} computers paired here?") },
                text: Some("To show here again, each needs the PIN this screen shows.".into()),
                lines: vec!["Forget".into(), "Cancel".into()],
                hint: "A chooses · B goes back".into(),
            },
        }
    }

    /// The list's line for an item, by what it is (the lines before it vary).
    fn main_line(&self, item: &str) -> usize {
        let lines = self.panel_for(Page::Main).lines;
        lines.iter().position(|l| l == item).unwrap_or(0)
    }

    /// A key (or button, as its key) at rest: A or Enter asks for a PIN; Menu or ▼ opens the settings, whose lines the
    /// d-pad or arrows choose, A or Enter does, and B or Escape goes back (Menu closes).
    fn at_rest(&mut self, usage: u16) {
        self.drawn_rest = None;
        let Some(chosen) = self.menu else {
            match usage {
                0x65 | 0x51 => {
                    self.page = Page::Main;
                    self.menu = Some(0);
                }
                0x28 => self.receiver.pairing(true),
                _ => {}
            }
            return;
        };
        // While the console's keyboard is up, it has the controller.
        if self.naming.is_some() {
            return;
        }
        let count = self.panel().lines.len();
        // A name typed and the keyboard closed: A keeps it, B (or moving away) leaves it.
        if let Some(t) = self.keep_name.take() {
            if chosen == 0 && matches!(usage, 0x28 | 0x2C) {
                self.receiver.rename(&t);
                log(&format!("renamed: {t}"));
                return;
            }
            if matches!(usage, 0x29 | 0x65) {
                return;
            }
        }
        match usage {
            0x52 => self.menu = Some((chosen + count - 1) % count),
            0x51 | 0x2B => self.menu = Some((chosen + 1) % count),
            0x65 => self.menu = None,
            // B or Escape: back to the list from a page, else closed.
            0x29 => match self.page {
                Page::Main => self.menu = None,
                Page::About => {
                    self.page = Page::Main;
                    self.menu = Some(self.main_line("About this screen"));
                }
                Page::Forget => {
                    self.page = Page::Main;
                    self.menu = Some(self.main_line("Forget the computers paired here…"));
                }
            },
            0x28 | 0x2C => match self.page {
                Page::About => {
                    self.page = Page::Main;
                    self.menu = Some(self.main_line("About this screen"));
                }
                Page::Forget => {
                    if chosen == 0 {
                        for (id, _) in self.receiver.hosts() {
                            self.receiver.forget(&id);
                        }
                        log("forgot the computers paired here");
                        self.page = Page::Main;
                        self.menu = None;
                    } else {
                        self.page = Page::Main;
                        self.menu = Some(self.main_line("Forget the computers paired here…"));
                    }
                }
                Page::Main => {
                    let lines = self.panel().lines;
                    let line = lines.get(chosen).cloned().unwrap_or_default();
                    let inputs = self.receiver.monitor_inputs();
                    if line == "Forget the computers paired here…" {
                        self.page = Page::Forget;
                        // Cancel first: forgetting can't be undone.
                        self.menu = Some(1);
                    } else if line == "About this screen" {
                        self.page = Page::About;
                        self.menu = Some(3);
                    } else if chosen == 0 {
                        // Rename: the console's keyboard opens with the name in it.
                        match text::Entry::start(&self.name) {
                            Ok(e) => {
                                self.naming_shown = e.text();
                                self.naming = Some(e);
                            }
                            Err(e) => {
                                log(&format!("keyboard: {e}"));
                                self.problem = Some(("The console's keyboard didn't open. Rename this screen from a computer: Omninput, Screens.".into(), Instant::now()));
                            }
                        }
                    } else if chosen == 1 {
                        let on = !self.receiver.room();
                        self.receiver.set_room(on);
                        let _ = std::fs::write(data_dir().join("room"), if on { "on" } else { "off" });
                    } else if chosen >= 2 && chosen - 2 < inputs.len() {
                        // Said on the resting screen for a minute: the monitor stays here when the computer can't be
                        // reached, and a request the computer took but didn't carry out shouldn't look like nothing.
                        let (id, input) = &inputs[chosen - 2];
                        let owner = self.receiver.input_owner(id);
                        let line = match (self.receiver.switch_input(id), owner) {
                            (true, Some(o)) => format!("Asked {o} to switch to {input}. Still here? Check Omninput on {o}."),
                            (true, None) => format!("Asked for the switch to {input}."),
                            (false, Some(o)) => format!("Couldn't reach {o} to switch to {input}."),
                            (false, None) => format!("Couldn't reach the computer that switches to {input}."),
                        };
                        log(&line);
                        self.problem = Some((line, Instant::now()));
                        self.menu = None;
                    } else {
                        self.menu = None;
                    }
                }
            },
            _ => {}
        }
    }

    /// Puts `slot`'s picture on screen, from its next key frame; a codec this console can't decode ends that computer's
    /// link (it hears the cast stopped) and the resting screen says why.
    fn show(&mut self, slot: u32, codec: &str) {
        if let Some(s) = self.sound.as_mut() {
            s.stop();
        }
        self.video.stop();
        match self.video.start(codec) {
            Ok(()) => {
                self.showing = Some(slot);
                self.receiver.focus(slot);
                self.receiver.decoder_failed(slot); // starts from a key frame
            }
            Err(err) => {
                log(&format!("can't decode {codec}: {err}"));
                self.showing = None;
                self.started.retain(|s| s.0 != slot);
                self.receiver.end(slot);
                self.problem = Some((format!("This console can't show this computer's picture ({codec})."), Instant::now()));
                self.drawn_rest = None;
            }
        }
    }

    /// One turn: what the receiver said, the controller, and the picture. Returns quickly.
    fn step(&mut self) {
        // A name being typed: drawn as it changes; once the keyboard closes, the menu asks whether to keep it.
        if let Some(e) = &self.naming {
            let typed = e.text();
            if e.closed() {
                let t = typed.trim().to_string();
                self.naming = None;
                if !t.is_empty() && t != self.name {
                    self.keep_name = Some(t);
                }
                self.menu = Some(0);
                self.drawn_rest = None;
            } else if typed != self.naming_shown {
                self.naming_shown = typed;
                self.drawn_rest = None;
            }
        }
        let mut busy = false;
        while let Ok(e) = self.events.recv_timeout(Duration::from_millis(if busy { 0 } else { 8 })) {
            busy = true;
            match e {
                Event::Pin(p) => {
                    self.pin = p;
                    self.drawn_rest = None;
                }
                Event::Renamed { name } => {
                    self.name = name;
                    self.drawn_rest = None;
                }
                Event::Inputs => self.drawn_rest = None,
                // The computer's answer to "Switch to" (ODP 1.3): when it didn't switch, its reason replaces "Asked …".
                Event::Switched { id, ok, text } => {
                    log(&format!("switch to {id}: {}", if ok { "done" } else { &text }));
                    if !ok && !text.is_empty() {
                        self.problem = Some((text, Instant::now()));
                        self.drawn_rest = None;
                    }
                }
                Event::Problem(p) => {
                    // A computer that tried to pair while no PIN showed: say what to do here.
                    let p = if p.contains("no PIN was showing") { format!("{} Press A to show a PIN, then try again.", p.trim_end_matches('.')) } else { p };
                    self.problem = Some((p, Instant::now()));
                    self.drawn_rest = None;
                }
                Event::Paired { .. } => {
                    self.problem = None;
                    self.drawn_rest = None;
                }
                Event::Started { slot, codec, host, .. } => {
                    self.problem = None;
                    // The settings close: the picture has the screen and the controller.
                    self.menu = None;
                    self.started.retain(|s| s.0 != slot);
                    self.started.push((slot, codec.clone(), host));
                    // The newest computer shows (several at once: the last to start; the TV apps split the screen).
                    self.here_gone();
                    self.show(slot, &codec);
                    if self.showing.is_some() {
                        self.here_started();
                    }
                }
                Event::Frame { slot, data, .. } if Some(slot) == self.showing => match self.video.frame(&data) {
                    Ok(true) => {}
                    _ => self.receiver.decoder_failed(slot),
                },
                Event::Audio { slot, data, play_at_us } if Some(slot) == self.showing => {
                    if let Some(s) = self.sound.as_mut() {
                        s.play(data, play_at_us);
                    }
                }
                Event::Stopped { slot, .. } => {
                    self.started.retain(|s| s.0 != slot);
                    if Some(slot) == self.showing {
                        self.active = Instant::now();
                        self.here_gone();
                        self.showing = None;
                        self.video.stop();
                        self.drawn_rest = None;
                        // Another computer still showing here comes back on screen (it never stopped sending).
                        if let Some((s, codec, _)) = self.started.last().cloned() {
                            self.show(s, &codec);
                        }
                    }
                }
                _ => {}
            }
            if busy && self.events.try_recv().is_err() {
                break;
            }
        }
        // Showing a computer that takes game controllers: they go as controllers (each change, repeated by the library).
        let as_controllers = self.showing.is_some() && self.receiver.controllers_taken();
        if as_controllers {
            self.here_pads();
        }
        for (usage, down) in self.pad.changes() {
            // A button wakes a dimmed resting screen.
            if self.active.elapsed() > DIM_AFTER {
                self.drawn_rest = None;
            }
            self.active = Instant::now();
            if self.showing.is_some() {
                self.here_button(usage, down, as_controllers);
            } else if down {
                self.at_rest(usage);
            }
        }
        // The keyboard, mouse and remote: to the computer showing; at rest, Enter or a click asks for a PIN, as A does.
        let heard: Vec<input::Input> = std::mem::take(&mut *self.input.lock().unwrap());
        for i in heard {
            if self.active.elapsed() > DIM_AFTER {
                self.drawn_rest = None;
            }
            self.active = Instant::now();
            match i {
                input::Input::Key { usage, down, remote } => {
                    let bit = input::modifier(usage);
                    self.modifiers = if down { self.modifiers | bit } else { self.modifiers & !bit };
                    if self.showing.is_some() {
                        self.here_typed(usage, down, remote);
                    } else if down {
                        self.at_rest(usage);
                    }
                }
                input::Input::Pointer { x, y, buttons, wheel } => {
                    if self.showing.is_some() {
                        self.here_mouse(x, y, buttons, wheel);
                    } else if buttons & odp::input::buttons::LEFT != 0 && self.menu.is_none() {
                        self.receiver.pairing(true);
                    }
                }
            }
        }
        if self.showing.is_some() {
            self.here_turned();
        }
        // Nothing paired yet (first use): a PIN shows by itself, a new one when it runs out (no need to press A first).
        if self.showing.is_none() && self.pin.is_none() && self.receiver.hosts().is_empty() && self.opened.is_none_or(|t| t.elapsed() > Duration::from_secs(10)) {
            self.receiver.pairing(true);
            self.opened = Some(Instant::now());
        }
        // At rest: the resting screen, redrawn when it changes and every few seconds.
        if self.showing.is_none() && self.drawn_rest.is_none_or(|t| t.elapsed() > Duration::from_secs(5)) {
            let panel = self.panel();
            let r = video::Resting {
                name: &self.name,
                pin: self.pin.as_deref(),
                address: &self.address,
                problem: self.problem.as_ref().filter(|(_, at)| at.elapsed() < Duration::from_secs(60)).map(|(p, _)| p.as_str()),
                shift: drift(),
                dim: self.active.elapsed() > DIM_AFTER,
                menu: self.menu.map(|i| (&panel, i)),
                room: self.receiver.room(),
            };
            if let Err(err) = self.video.rest(&r) {
                eprintln!("{err}");
            }
            self.drawn_rest = Some(Instant::now());
        }
    }
}

/// The settings' pages (omninput-screen SCREENS.md).
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Page {
    Main,
    About,
    Forget,
}

/// A page of the settings as drawn: its title, a sentence under it, its lines and the hint.
pub struct Panel {
    pub title: String,
    pub text: Option<String>,
    pub lines: Vec<String>,
    pub hint: String,
}

/// This app's version, as its package says it (build.ps1 sets it), without a last ".0".
fn version() -> String {
    let v = option_env!("OMNINPUT_SCREEN_VERSION").unwrap_or(env!("CARGO_PKG_VERSION"));
    v.strip_suffix(".0").filter(|s| s.matches('.').count() >= 2).unwrap_or(v).to_string()
}

fn main() {
    unsafe {
        let _ = windows::Win32::System::Com::CoInitializeEx(None, windows::Win32::System::Com::COINIT_MULTITHREADED);
    }
    if std::env::args().any(|a| a == "--window") {
        desktop::run();
    } else {
        core_app::run();
    }
}

/// The Xbox (and any UWP host): a CoreApplication view whose window the picture fills.
mod core_app {
    use super::App;
    use windows::core::{implement, Result, HSTRING};
    use windows::ApplicationModel::Core::{CoreApplication, CoreApplicationView, IFrameworkView, IFrameworkViewSource, IFrameworkViewSource_Impl, IFrameworkView_Impl};
    use windows::UI::Core::{CoreProcessEventsOption, CoreWindow};

    #[implement(IFrameworkViewSource)]
    struct Source;

    impl IFrameworkViewSource_Impl for Source_Impl {
        fn CreateView(&self) -> Result<IFrameworkView> {
            Ok(View::default().into())
        }
    }

    #[implement(IFrameworkView)]
    #[derive(Default)]
    struct View {
        window: std::cell::RefCell<Option<CoreWindow>>,
    }

    impl IFrameworkView_Impl for View_Impl {
        fn Initialize(&self, _: windows::core::Ref<CoreApplicationView>) -> Result<()> {
            Ok(())
        }
        fn SetWindow(&self, window: windows::core::Ref<CoreWindow>) -> Result<()> {
            *self.window.borrow_mut() = window.clone();
            Ok(())
        }
        fn Load(&self, _: &HSTRING) -> Result<()> {
            Ok(())
        }
        fn Run(&self) -> Result<()> {
            let window = self.window.borrow().clone().ok_or_else(|| windows::core::Error::from_hresult(windows::Win32::Foundation::E_FAIL))?;
            window.Activate()?;
            // B is the console's Back: unhandled, it leaves the app (seen on a Series X, 2026-11-27, mid-cast). B belongs to
            // the computer shown (as a key or a controller's button); the Xbox button still leaves.
            if let Ok(nav) = windows::UI::Core::SystemNavigationManager::GetForCurrentView() {
                let _ = nav.BackRequested(&windows::Foundation::EventHandler::new(|_, args: windows::core::Ref<windows::UI::Core::BackRequestedEventArgs>| {
                    if let Some(a) = args.as_ref() {
                        let _ = a.SetHandled(true);
                    }
                    Ok(())
                }));
            }
            let dispatcher = window.Dispatcher()?;
            let mut app = match App::new(crate::video::Target::Core(&window)) {
                Ok(a) => a,
                Err(e) => {
                    eprintln!("{e}");
                    return Ok(());
                }
            };
            if let Err(e) = crate::input::attach(&window, &app.input) {
                crate::log(&format!("keyboard and mouse: {e}"));
            }
            loop {
                dispatcher.ProcessEvents(CoreProcessEventsOption::ProcessAllIfPresent)?;
                if !window.Visible().unwrap_or(true) && window.Bounds().map(|b| b.Width == 0.0).unwrap_or(false) {
                    break;
                }
                app.step();
            }
            Ok(())
        }
        fn Uninitialize(&self) -> Result<()> {
            Ok(())
        }
    }

    pub fn run() {
        let source: IFrameworkViewSource = Source.into();
        let _ = CoreApplication::Run(&source);
    }
}

/// Checks on a PC: the same app in a 1280x720 desktop window.
mod desktop {
    use super::App;
    use windows::core::w;
    use windows::Win32::Foundation::{HWND, LPARAM, LRESULT, WPARAM};
    use windows::Win32::System::LibraryLoader::GetModuleHandleW;
    use windows::Win32::UI::WindowsAndMessaging::*;

    extern "system" fn proc(h: HWND, m: u32, w: WPARAM, l: LPARAM) -> LRESULT {
        unsafe {
            if m == WM_DESTROY {
                PostQuitMessage(0);
                return LRESULT(0);
            }
            DefWindowProcW(h, m, w, l)
        }
    }

    /// The window's keys and mouse, as the console's window gives them (input.rs).
    fn hear(msg: &MSG, app: &App, remote: &mut u32) {
        let push = |i| app.input.lock().unwrap().push(i);
        match msg.message {
            WM_KEYDOWN | WM_KEYUP | WM_SYSKEYDOWN | WM_SYSKEYUP => {
                let (vk, down) = (msg.wParam.0 as i32, matches!(msg.message, WM_KEYDOWN | WM_SYSKEYDOWN));
                if let Some(usage) = crate::input::key_for(vk, down, remote) {
                    push(crate::input::Input::Key { usage, down, remote: crate::input::gamepad_button(vk).is_some() });
                }
            }
            WM_MOUSEMOVE | WM_LBUTTONDOWN | WM_LBUTTONUP | WM_RBUTTONDOWN | WM_RBUTTONUP => {
                let mut r = windows::Win32::Foundation::RECT::default();
                let _ = unsafe { GetClientRect(msg.hwnd, &mut r) };
                let (x, y) = ((msg.lParam.0 & 0xFFFF) as i16 as f32, (msg.lParam.0 >> 16 & 0xFFFF) as i16 as f32);
                push(crate::input::Input::Pointer { x: x / r.right.max(1) as f32, y: y / r.bottom.max(1) as f32, buttons: (msg.wParam.0 & 3) as u8, wheel: 0 });
            }
            _ => {}
        }
    }

    pub fn run() {
        unsafe {
            let instance = GetModuleHandleW(None).unwrap_or_default();
            let class = WNDCLASSW { lpfnWndProc: Some(proc), hInstance: instance.into(), lpszClassName: w!("OmninputScreenXbox"), hCursor: LoadCursorW(None, IDC_ARROW).unwrap_or_default(), ..Default::default() };
            RegisterClassW(&class);
            let Ok(hwnd) = CreateWindowExW(Default::default(), w!("OmninputScreenXbox"), w!("Omninput Screen (Xbox)"), WS_OVERLAPPEDWINDOW | WS_VISIBLE, if std::env::args().any(|a| a == "--save") { -4000 } else { 40 }, 40, 1296, 759, None, None, Some(instance.into()), None) else { return };
            let mut app = match App::new(crate::video::Target::Hwnd(hwnd)) {
                Ok(a) => a,
                Err(e) => {
                    if let Ok(p) = std::env::current_exe() {
                        let _ = std::fs::write(p.with_file_name("omninput-screen-xbox.log"), format!("didn't start: {e}
"));
                    }
                    return;
                }
            };
            let mut msg = MSG::default();
            let mut remote = 0u32;
            loop {
                while PeekMessageW(&mut msg, None, 0, 0, PM_REMOVE).as_bool() {
                    if msg.message == WM_QUIT {
                        return;
                    }
                    hear(&msg, &app, &mut remote);
                    let _ = TranslateMessage(&msg);
                    DispatchMessageW(&msg);
                }
                app.step();
            }
        }
    }
}
