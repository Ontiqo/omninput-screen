// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! The controller: its buttons as keys for the computer showing (odp L6, USB HID usages), and A at rest to ask for a
//! PIN. Polled each frame (Windows.Gaming.Input).

use windows::Gaming::Input::{Gamepad, GamepadButtons};

/// Buttons and the keys they send: A Enter, B Escape, X Backspace, Y Space, the d-pad arrows, View Tab, Menu the
/// menu key, the bumpers Page Up and Down.
pub const KEYS: [(GamepadButtons, u16); 12] = [
    (GamepadButtons::A, 0x28),
    (GamepadButtons::B, 0x29),
    (GamepadButtons::X, 0x2A),
    (GamepadButtons::Y, 0x2C),
    (GamepadButtons::DPadUp, 0x52),
    (GamepadButtons::DPadDown, 0x51),
    (GamepadButtons::DPadLeft, 0x50),
    (GamepadButtons::DPadRight, 0x4F),
    (GamepadButtons::View, 0x2B),
    (GamepadButtons::Menu, 0x65),
    (GamepadButtons::LeftShoulder, 0x4B),
    (GamepadButtons::RightShoulder, 0x4E),
];

#[derive(Default)]
pub struct Pad {
    last: u32,
    /// The left stick as an arrow key: the one held, since when, and when it last repeated.
    stick: Option<(u16, std::time::Instant, std::time::Instant)>,
}

/// How far the stick goes before it counts as an arrow, and back before it lets go (so it doesn't flicker).
const PUSH: f64 = 0.6;
const LET_GO: f64 = 0.35;

/// The arrow (USB HID usage) the left stick points at, if it's pushed far enough (`threshold`); the larger axis wins.
pub fn stick_arrow(x: f64, y: f64, threshold: f64) -> Option<u16> {
    if x.abs().max(y.abs()) < threshold {
        return None;
    }
    Some(if y.abs() >= x.abs() {
        if y > 0.0 { 0x52 } else { 0x51 }
    } else if x > 0.0 {
        0x4F
    } else {
        0x50
    })
}

impl Pad {
    /// Buttons pressed and let go since the last poll: (usage, down) for each change. The left stick counts as the
    /// arrows (as on the console's own menus), repeating while it's held.
    pub fn changes(&mut self) -> Vec<(u16, bool)> {
        let reading = Gamepad::Gamepads().ok().and_then(|all| all.GetAt(0).ok()).and_then(|g| g.GetCurrentReading().ok());
        let now = reading.as_ref().map_or(0, |r| r.Buttons.0);
        let mut out = Vec::new();
        for (b, usage) in KEYS {
            let (was, is) = (self.last & b.0 != 0, now & b.0 != 0);
            if was != is {
                out.push((usage, is));
            }
        }
        self.last = now;
        let (x, y) = reading.map_or((0.0, 0.0), |r| (r.LeftThumbstickX, r.LeftThumbstickY));
        let t = std::time::Instant::now();
        match self.stick {
            Some((held, since, repeated)) => match stick_arrow(x, y, LET_GO) {
                Some(a) if a == held => {
                    // Held: again after half a second, then five times a second.
                    if since.elapsed() > std::time::Duration::from_millis(500) && repeated.elapsed() > std::time::Duration::from_millis(200) {
                        out.push((held, false));
                        out.push((held, true));
                        self.stick = Some((held, since, t));
                    }
                }
                other => {
                    out.push((held, false));
                    self.stick = None;
                    if let Some(a) = other.and(stick_arrow(x, y, PUSH)) {
                        out.push((a, true));
                        self.stick = Some((a, t, t));
                    }
                }
            },
            None => {
                if let Some(a) = stick_arrow(x, y, PUSH) {
                    out.push((a, true));
                    self.stick = Some((a, t, t));
                }
            }
        }
        out
    }
}

/// Windows' controller buttons and ODP's (`odp::input::pad`).
const PAD_BUTTONS: [(GamepadButtons, u16); 14] = [
    (GamepadButtons::A, odp::input::pad::A),
    (GamepadButtons::B, odp::input::pad::B),
    (GamepadButtons::X, odp::input::pad::X),
    (GamepadButtons::Y, odp::input::pad::Y),
    (GamepadButtons::LeftShoulder, odp::input::pad::LEFT_SHOULDER),
    (GamepadButtons::RightShoulder, odp::input::pad::RIGHT_SHOULDER),
    (GamepadButtons::View, odp::input::pad::VIEW),
    (GamepadButtons::Menu, odp::input::pad::MENU),
    (GamepadButtons::LeftThumbstick, odp::input::pad::LEFT_STICK),
    (GamepadButtons::RightThumbstick, odp::input::pad::RIGHT_STICK),
    (GamepadButtons::DPadUp, odp::input::pad::UP),
    (GamepadButtons::DPadDown, odp::input::pad::DOWN),
    (GamepadButtons::DPadLeft, odp::input::pad::LEFT),
    (GamepadButtons::DPadRight, odp::input::pad::RIGHT),
];

/// Every controller's whole state now (up to four), for a computer that takes them as controllers (ODP 1.1).
pub fn states() -> Vec<odp::input::Pad> {
    let Ok(all) = Gamepad::Gamepads() else { return Vec::new() };
    let n = all.Size().unwrap_or(0).min(4);
    (0..n)
        .filter_map(|i| {
            let r = all.GetAt(i).ok()?.GetCurrentReading().ok()?;
            let axis = |v: f64| (v.clamp(-1.0, 1.0) * 32767.0) as i16;
            let trigger = |v: f64| (v.clamp(0.0, 1.0) * 255.0) as u8;
            let buttons = PAD_BUTTONS.iter().filter(|(b, _)| r.Buttons.0 & b.0 != 0).fold(0u16, |acc, (_, bit)| acc | bit);
            Some(odp::input::Pad {
                index: i as u8,
                buttons,
                lt: trigger(r.LeftTrigger),
                rt: trigger(r.RightTrigger),
                lx: axis(r.LeftThumbstickX),
                ly: axis(r.LeftThumbstickY),
                rx: axis(r.RightThumbstickX),
                ry: axis(r.RightThumbstickY),
            })
        })
        .collect()
}

/// Whether View and Menu are held together on any controller.
pub fn both() -> bool {
    let b = odp::input::pad::VIEW | odp::input::pad::MENU;
    states().iter().any(|p| p.buttons & b == b)
}

/// Whether no controller has a button down.
pub fn at_rest() -> bool {
    states().iter().all(|p| p.buttons == 0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_stick_points_at_an_arrow() {
        assert_eq!(stick_arrow(0.0, 0.9, PUSH), Some(0x52));
        assert_eq!(stick_arrow(0.1, -0.8, PUSH), Some(0x51));
        assert_eq!(stick_arrow(-0.9, 0.2, PUSH), Some(0x50));
        assert_eq!(stick_arrow(0.3, 0.2, PUSH), None);
        // Between letting go and pushing: still held, not a new press.
        assert_eq!(stick_arrow(0.0, 0.45, LET_GO), Some(0x52));
        assert_eq!(stick_arrow(0.0, 0.45, PUSH), None);
    }

    #[test]
    fn each_button_sends_its_own_key() {
        let mut usages: Vec<u16> = KEYS.iter().map(|k| k.1).collect();
        usages.sort();
        usages.dedup();
        assert_eq!(usages.len(), KEYS.len());
        assert_eq!(KEYS[0], (GamepadButtons::A, 0x28));
    }
}
