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
}

impl Pad {
    /// Buttons pressed and let go since the last poll: (usage, down) for each change.
    pub fn changes(&mut self) -> Vec<(u16, bool)> {
        let now = Gamepad::Gamepads()
            .ok()
            .and_then(|all| all.GetAt(0).ok())
            .and_then(|g| g.GetCurrentReading().ok())
            .map_or(0, |r| r.Buttons.0);
        let mut out = Vec::new();
        for (b, usage) in KEYS {
            let (was, is) = (self.last & b.0 != 0, now & b.0 != 0);
            if was != is {
                out.push((usage, is));
            }
        }
        self.last = now;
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn each_button_sends_its_own_key() {
        let mut usages: Vec<u16> = KEYS.iter().map(|k| k.1).collect();
        usages.sort();
        usages.dedup();
        assert_eq!(usages.len(), KEYS.len());
        assert_eq!(KEYS[0], (GamepadButtons::A, 0x28));
    }
}
