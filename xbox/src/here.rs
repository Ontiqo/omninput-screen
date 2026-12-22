// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! This screen's panel over a computer's picture (omninput-screen SCREENS.md, "The panel over a picture"): the sound's
//! timing, in step with other screens or not, and stop. View and Menu held together on a controller open it (B is held
//! in games, and a controller's buttons go straight to the computer), Back held on a remote, the mouse held at the
//! middle of the top edge, Ctrl+Alt+Home on a keyboard.

use crate::{input, pad, App, Panel};
use std::collections::BTreeSet;
use std::time::{Duration, Instant};

/// How long a button is held to open it.
const HOLD: Duration = Duration::from_millis(800);
/// It goes by itself this long after the last press.
const GOES: Duration = Duration::from_secs(20);
/// How long the hint stays when a computer starts to show.
const HINT: Duration = Duration::from_secs(5);
/// Left or Right held: on again after this, then this often.
const AGAIN: Duration = Duration::from_millis(500);
const EVERY: Duration = Duration::from_millis(100);

const HINT_TEXT: &str = "Hold View and Menu for this screen's sound and stop";

#[derive(Default)]
pub struct Here {
    /// The line chosen, while it is open.
    chosen: Option<usize>,
    /// When it goes by itself.
    until: Option<Instant>,
    /// When the hint goes.
    hint: Option<Instant>,
    /// Left or Right held: which way, and when it next moves.
    turning: Option<(i64, Instant)>,
    /// The keys down at the computer now.
    down: BTreeSet<u16>,
    /// View and Menu held together on a controller, since when.
    both: Option<Instant>,
    /// View or Menu pressed: its key goes to the computer when it is let go (held together they are this panel's).
    waiting: BTreeSet<u16>,
    /// A remote's Back pressed, since when.
    back: Option<Instant>,
    /// The mouse's left button held at the top edge, since when.
    mouse: Option<Instant>,
    /// The mouse's buttons, last seen.
    buttons: u8,
    /// Controllers are at rest for the computer until every button is let go (the press that closed the panel).
    quiet: bool,
}

/// What a line of the panel is.
#[derive(Clone, Copy, PartialEq, Debug)]
enum Line {
    Timing,
    InStep,
    Stop,
    Close,
}

fn says(later: i64) -> String {
    match later {
        0 => "normal".into(),
        l if l > 0 => format!("{l} ms later"),
        l => format!("{} ms earlier", -l),
    }
}

impl App {
    pub fn here_open(&self) -> bool {
        self.here.chosen.is_some()
    }

    fn here_lines(&self) -> Vec<(Line, String)> {
        let Some(slot) = self.showing else { return Vec::new() };
        let t = self.receiver.timing(slot).unwrap_or_default();
        let name = self.started.iter().find(|s| s.0 == slot).map_or("", |s| s.2.as_str());
        let mut lines = vec![(Line::Timing, format!("◀  Sound timing: {}  ▶", says(t.choice.later_ms)))];
        if t.grouped {
            lines.push((Line::InStep, format!("In step with other screens: {}", if t.choice.live { "off" } else { "on" })));
        }
        lines.push((Line::Stop, if name.is_empty() { "Stop showing".into() } else { format!("Stop showing {name}") }));
        lines.push((Line::Close, "Close".into()));
        lines
    }

    /// Draws what goes over the picture now: the panel, or the hint, or nothing.
    fn here_draw(&mut self) {
        self.video.over = match self.here.chosen {
            Some(i) => Some(crate::video::Over::Panel(
                Panel { title: "This screen".into(), text: None, lines: self.here_lines().into_iter().map(|l| l.1).collect(), hint: "◀ ▶ change · A chooses · B closes".into() },
                i,
            )),
            None => self.here.hint.map(|_| crate::video::Over::Hint(HINT_TEXT.into())),
        };
        if let Err(e) = self.video.again() {
            crate::log(&e);
        }
    }

    /// A computer started to show: the hint, for a while.
    pub fn here_started(&mut self) {
        self.here.chosen = None;
        self.here.hint = Some(Instant::now() + HINT);
        self.here_draw();
    }

    /// The picture on screen went.
    pub fn here_gone(&mut self) {
        let quiet = self.here.quiet || self.here_open();
        self.here = Here { quiet, buttons: self.here.buttons, ..Default::default() };
        self.video.over = None;
    }

    fn here_show(&mut self) {
        if self.showing.is_none() || self.here_open() {
            return;
        }
        // What is held comes up at the computer: its own let go is the panel's.
        for u in std::mem::take(&mut self.here.down) {
            self.receiver.key(u, false, 0);
        }
        self.receiver.pointer(0x7FFF, 0, 0, 0);
        self.here.waiting.clear();
        self.here.quiet = true;
        // A meeting room: on Stop, so the next press sends the presenter away.
        let lines = self.here_lines();
        self.here.chosen = Some(if self.receiver.room() { lines.len() - 2 } else { 0 });
        self.here.hint = None;
        self.here.until = Some(Instant::now() + GOES);
        self.here_draw();
    }

    fn here_close(&mut self) {
        self.here.chosen = None;
        self.here.turning = None;
        self.here_draw();
    }

    fn here_turn(&mut self, line: Line, way: i64) {
        let Some(slot) = self.showing else { return };
        let Some(t) = self.receiver.timing(slot) else { return };
        match line {
            Line::Timing => {
                self.receiver.set_later(slot, t.choice.later_ms + way * 5);
            }
            Line::InStep => self.receiver.set_in_step(slot, t.choice.live),
            _ => return,
        }
        self.here_draw();
    }

    fn here_choose(&mut self, line: Line) {
        let Some(slot) = self.showing else { return };
        match line {
            Line::Timing => {
                self.receiver.set_later(slot, 0);
                self.here_draw();
            }
            Line::InStep => self.here_turn(line, 1),
            Line::Stop => {
                self.here_close();
                self.receiver.end(slot);
            }
            Line::Close => self.here_close(),
        }
    }

    /// A key while the panel is open.
    fn here_key(&mut self, usage: u16, down: bool) {
        let Some(i) = self.here.chosen else { return };
        if !down {
            if matches!(usage, 0x50 | 0x4F) {
                self.here.turning = None;
            }
            return;
        }
        self.here.until = Some(Instant::now() + GOES);
        let lines = self.here_lines();
        let i = i.min(lines.len() - 1);
        match usage {
            0x52 | 0x51 | 0x2B => {
                self.here.turning = None;
                self.here.chosen = Some(if usage == 0x52 { i + lines.len() - 1 } else { i + 1 } % lines.len());
                self.here_draw();
            }
            0x50 | 0x4F => {
                let way = if usage == 0x50 { -1 } else { 1 };
                // A keyboard repeats a held key by itself: one of the two is enough.
                if self.here.turning.is_none_or(|t| t.0 != way) {
                    self.here.turning = (lines[i].0 == Line::Timing).then(|| (way, Instant::now() + AGAIN));
                    self.here_turn(lines[i].0, way);
                }
            }
            0x28 | 0x2C => self.here_choose(lines[i].0),
            0x29 | 0x65 => self.here_close(),
            _ => {}
        }
    }

    /// A controller's button (as its key) while a computer shows. `as_pad`: the computer takes the controller itself.
    pub fn here_button(&mut self, usage: u16, down: bool, as_pad: bool) {
        if self.here_open() {
            self.here_key(usage, down);
        } else if as_pad {
        } else if matches!(usage, 0x2B | 0x65) {
            // View and Menu held together are this panel's: each goes to the computer when it is let go alone.
            if down {
                self.here.waiting.insert(usage);
            } else if self.here.waiting.remove(&usage) {
                self.receiver.key(usage, true, 0);
                self.receiver.key(usage, false, 0);
            }
        } else {
            self.here_send(usage, down, 0);
        }
    }

    /// A key to the computer: let go only when it went down there.
    fn here_send(&mut self, usage: u16, down: bool, modifiers: u8) {
        if down {
            self.here.down.insert(usage);
        } else if !self.here.down.remove(&usage) {
            return;
        }
        self.receiver.key(usage, down, modifiers);
    }

    /// A keyboard's key or a remote's button while a computer shows.
    pub fn here_typed(&mut self, usage: u16, down: bool, remote: bool) {
        const CTRL: u8 = 0x11;
        const ALT: u8 = 0x44;
        if self.here_open() {
            self.here_key(usage, down);
        } else if remote && usage == 0x29 {
            // A remote's Back: held, this panel; pressed, the computer's when it is let go.
            if down {
                self.here.back.get_or_insert_with(Instant::now);
            } else if self.here.back.take().is_some() {
                self.receiver.key(usage, true, 0);
                self.receiver.key(usage, false, 0);
            }
        } else if down && ((remote && usage == 0x65) || (usage == 0x4A && self.modifiers & CTRL != 0 && self.modifiers & ALT != 0)) {
            self.here_show();
        } else {
            self.here_send(usage, down, self.modifiers);
        }
    }

    /// The mouse while a computer shows (`x`, `y`: 0..1 across the window).
    pub fn here_mouse(&mut self, x: f32, y: f32, buttons: u8, wheel: i16) {
        let left = odp::input::buttons::LEFT;
        let pressed = buttons & left != 0 && self.here.buttons & left == 0;
        self.here.buttons = buttons;
        if self.here_open() {
            if pressed {
                self.here.until = Some(Instant::now() + GOES);
                match self.video.over_line(x, y) {
                    None => self.here_close(),
                    Some((i, right)) => {
                        let lines = self.here_lines();
                        let Some(&(line, _)) = lines.get(i) else { return };
                        self.here.chosen = Some(i);
                        // The timing: its left half is Left, its right half Right.
                        if line == Line::Timing { self.here_turn(line, if right { 1 } else { -1 }) } else { self.here_choose(line) }
                    }
                }
            }
            return;
        }
        let top = y < 1.0 / 12.0 && (0.25..0.75).contains(&x);
        if pressed && top {
            self.here.mouse = Some(Instant::now());
        } else if buttons & left == 0 || !top {
            self.here.mouse = None;
        }
        // The press that closed the panel stays the panel's until it is let go.
        if self.here.quiet && buttons != 0 {
            return;
        }
        if let Some((px, py)) = input::on_picture(x, y, self.video.picture) {
            self.receiver.pointer(px, py, buttons, wheel);
        }
    }

    /// The controllers, to a computer that takes them: at rest while the panel is open and until its buttons are up.
    pub fn here_pads(&mut self) {
        for p in pad::states() {
            self.receiver.pad(if self.here.quiet { odp::input::Pad { index: p.index, ..Default::default() } } else { p });
        }
    }

    /// Each turn while a computer shows: what is held long enough, what goes by itself.
    pub fn here_turned(&mut self) {
        let now = Instant::now();
        let both = pad::both();
        self.here.both = if both { self.here.both.or(Some(now)) } else { None };
        if !self.here_open() {
            let held = |since: Option<Instant>| since.is_some_and(|t| now - t >= HOLD);
            if held(self.here.both) || held(self.here.back) || held(self.here.mouse) {
                self.here.back = None;
                self.here.mouse = None;
                // Once for each time they are held.
                if !self.here.quiet {
                    self.here_show();
                }
            } else if self.here.quiet && pad::at_rest() && self.here.buttons == 0 {
                self.here.quiet = false;
            }
        } else if self.here.until.is_some_and(|t| now >= t) {
            self.here_close();
        } else if let Some((way, at)) = self.here.turning.filter(|t| now >= t.1) {
            self.here.turning = Some((way, at.max(now - EVERY) + EVERY));
            self.here.until = Some(now + GOES);
            self.here_turn(Line::Timing, way);
        }
        if self.here.hint.is_some_and(|t| now >= t) {
            self.here.hint = None;
            self.here_draw();
        }
    }
}
