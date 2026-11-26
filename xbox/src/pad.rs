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
