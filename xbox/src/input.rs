// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! A keyboard, a mouse and a media remote on the console, besides the controller: the window's key and pointer events
//! as keys (USB HID usages) and the pointer for the computer showing, and at rest Enter or a click asks for a PIN as A
//! does. A remote's buttons come as the controller's keys (Windows' gamepad virtual keys) with no controller behind
//! them: those count as the remote's; a controller's own buttons are read by pad.rs instead.

use std::sync::{Arc, Mutex};

/// What the window heard since the last turn.
#[derive(Debug, Clone, PartialEq)]
pub enum Input {
    /// `remote`: a media remote's button, not a keyboard's key.
    Key { usage: u16, down: bool, remote: bool },
    /// Where the pointer is (0..1 across the window), its buttons (odp::input::buttons) and the wheel (notches, + up).
    Pointer { x: f32, y: f32, buttons: u8, wheel: i16 },
}

pub type Queue = Arc<Mutex<Vec<Input>>>;

/// Windows' virtual key as a USB HID usage (page 7). None: not a key a computer is sent.
pub fn usage(vk: i32) -> Option<u16> {
    Some(match vk {
        0x41..=0x5A => 0x04 + (vk - 0x41) as u16,
        0x31..=0x39 => 0x1E + (vk - 0x31) as u16,
        0x30 => 0x27,
        0x0D => 0x28,
        0x1B => 0x29,
        0x08 => 0x2A,
        0x09 => 0x2B,
        0x20 => 0x2C,
        0xBD => 0x2D,
        0xBB => 0x2E,
        0xDB => 0x2F,
        0xDD => 0x30,
        0xDC => 0x31,
        0xBA => 0x33,
        0xDE => 0x34,
        0xC0 => 0x35,
        0xBC => 0x36,
        0xBE => 0x37,
        0xBF => 0x38,
        0x14 => 0x39,
        0x70..=0x7B => 0x3A + (vk - 0x70) as u16,
        0x2C => 0x46,
        0x91 => 0x47,
        0x13 => 0x48,
        0x2D => 0x49,
        0x24 => 0x4A,
        0x21 => 0x4B,
        0x2E => 0x4C,
        0x23 => 0x4D,
        0x22 => 0x4E,
        0x27 => 0x4F,
        0x25 => 0x50,
        0x28 => 0x51,
        0x26 => 0x52,
        0x90 => 0x53,
        0x6F => 0x54,
        0x6A => 0x55,
        0x6D => 0x56,
        0x6B => 0x57,
        0x61..=0x69 => 0x59 + (vk - 0x61) as u16,
        0x60 => 0x62,
        0x6E => 0x63,
        0x5D => 0x65,
        // Modifiers: Windows gives the generic ones (Shift, Control, Alt) to a CoreWindow, as the left-hand keys.
        0x11 | 0xA2 => 0xE0,
        0x10 | 0xA0 => 0xE1,
        0x12 | 0xA4 => 0xE2,
        0x5B => 0xE3,
        0xA3 => 0xE4,
        0xA1 => 0xE5,
        0xA5 => 0xE6,
        0x5C => 0xE7,
        // A remote's play/pause: Space, which plays and pauses in most players.
        0xB3 | 0xFA => 0x2C,
        _ => return None,
    })
}

/// The modifier bit (odp's key modifiers, as USB HID's) of a modifier key's usage.
pub fn modifier(usage: u16) -> u8 {
    if (0xE0..=0xE7).contains(&usage) {
        1 << (usage - 0xE0)
    } else {
        0
    }
}

/// A gamepad virtual key (a remote's, or a controller's echoed as keys) and the controller button it stands for.
pub fn gamepad_button(vk: i32) -> Option<windows::Gaming::Input::GamepadButtons> {
    use windows::Gaming::Input::GamepadButtons as B;
    Some(match vk {
        0xC3 => B::A,
        0xC4 => B::B,
        0xC5 => B::X,
        0xC6 => B::Y,
        0xC7 => B::RightShoulder,
        0xC8 => B::LeftShoulder,
        0xCB => B::DPadUp,
        0xCC => B::DPadDown,
        0xCD => B::DPadLeft,
        0xCE => B::DPadRight,
        0xCF => B::Menu,
        0xD0 => B::View,
        _ => return None,
    })
}

/// Whether a controller has `button` held now (so its virtual key is the controller's, not a remote's).
fn held(button: windows::Gaming::Input::GamepadButtons) -> bool {
    windows::Gaming::Input::Gamepad::Gamepads()
        .map(|all| all.into_iter().any(|g| g.GetCurrentReading().is_ok_and(|r| r.Buttons.0 & button.0 != 0)))
        .unwrap_or(false)
}

/// The key a window's virtual key sends: a keyboard's own, or a remote's button as the controller's key for it.
pub fn key_for(vk: i32, down: bool, remote_down: &mut u32) -> Option<u16> {
    if let Some(b) = gamepad_button(vk) {
        // A controller's buttons are pad.rs's; a button no controller holds is a remote's. Let go: whatever went down.
        let is_remote = if down { !held(b) } else { *remote_down & b.0 != 0 };
        if !is_remote {
            return None;
        }
        if down {
            *remote_down |= b.0;
        } else {
            *remote_down &= !b.0;
        }
        return crate::pad::KEYS.iter().find(|(k, _)| *k == b).map(|(_, u)| *u);
    }
    usage(vk)
}

/// Listens to the console window's keys and pointer, into `queue`.
pub fn attach(window: &windows::UI::Core::CoreWindow, queue: &Queue) -> windows::core::Result<()> {
    use windows::Foundation::TypedEventHandler;
    use windows::UI::Core::{CoreWindow, KeyEventArgs, PointerEventArgs};
    let remote = Arc::new(Mutex::new(0u32));
    for down in [true, false] {
        let (q, remote) = (queue.clone(), remote.clone());
        let handler = TypedEventHandler::new(move |_: windows::core::Ref<CoreWindow>, args: windows::core::Ref<KeyEventArgs>| {
            if let Some(a) = args.as_ref() {
                let vk = a.VirtualKey()?.0;
                if let Some(usage) = key_for(vk, down, &mut remote.lock().unwrap()) {
                    q.lock().unwrap().push(Input::Key { usage, down, remote: gamepad_button(vk).is_some() });
                    a.SetHandled(true)?;
                }
            }
            Ok(())
        });
        if down {
            window.KeyDown(&handler)?;
        } else {
            window.KeyUp(&handler)?;
        }
    }
    let size = window.Bounds()?;
    let bounds = Arc::new(Mutex::new((size.Width, size.Height)));
    {
        let b = bounds.clone();
        window.SizeChanged(&TypedEventHandler::new(move |w: windows::core::Ref<CoreWindow>, _| {
            if let Some(w) = w.as_ref() {
                let r = w.Bounds()?;
                *b.lock().unwrap() = (r.Width, r.Height);
            }
            Ok(())
        }))?;
    }
    let pointer = move |q: Queue, b: Arc<Mutex<(f32, f32)>>| {
        TypedEventHandler::new(move |_: windows::core::Ref<CoreWindow>, args: windows::core::Ref<PointerEventArgs>| {
            let Some(a) = args.as_ref() else { return Ok(()) };
            let point = a.CurrentPoint()?;
            // The mouse only: touch and pen have no part on a console.
            if point.PointerDevice()?.PointerDeviceType()? != windows::Devices::Input::PointerDeviceType::Mouse {
                return Ok(());
            }
            let p = point.Position()?;
            let props = point.Properties()?;
            let mut buttons = 0u8;
            if props.IsLeftButtonPressed()? {
                buttons |= odp::input::buttons::LEFT;
            }
            if props.IsRightButtonPressed()? {
                buttons |= odp::input::buttons::RIGHT;
            }
            if props.IsMiddleButtonPressed()? {
                buttons |= odp::input::buttons::MIDDLE;
            }
            let wheel = if props.IsHorizontalMouseWheel()? { 0 } else { (props.MouseWheelDelta()? / 120) as i16 };
            let (w, h) = *b.lock().unwrap();
            q.lock().unwrap().push(Input::Pointer { x: p.X / w.max(1.0), y: p.Y / h.max(1.0), buttons, wheel });
            a.SetHandled(true)?;
            Ok(())
        })
    };
    window.PointerMoved(&pointer(queue.clone(), bounds.clone()))?;
    window.PointerPressed(&pointer(queue.clone(), bounds.clone()))?;
    window.PointerReleased(&pointer(queue.clone(), bounds.clone()))?;
    window.PointerWheelChanged(&pointer(queue.clone(), bounds))?;
    Ok(())
}

/// Where a point of the window (0..1) falls on the picture (`picture`: its place in the window, 0..1, left, top,
/// width, height), as odp's 0..65535; None outside it (in the bars).
pub fn on_picture(x: f32, y: f32, picture: (f32, f32, f32, f32)) -> Option<(u16, u16)> {
    let (l, t, w, h) = picture;
    let (u, v) = ((x - l) / w.max(1e-6), (y - t) / h.max(1e-6));
    ((0.0..=1.0).contains(&u) && (0.0..=1.0).contains(&v)).then(|| ((u * 65535.0).round() as u16, (v * 65535.0).round() as u16))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keys_map_as_a_usb_keyboard_does() {
        assert_eq!(usage(0x41), Some(0x04)); // A
        assert_eq!(usage(0x5A), Some(0x1D)); // Z
        assert_eq!(usage(0x31), Some(0x1E)); // 1
        assert_eq!(usage(0x30), Some(0x27)); // 0
        assert_eq!(usage(0x0D), Some(0x28)); // Enter
        assert_eq!(usage(0x26), Some(0x52)); // Up
        assert_eq!(usage(0x7B), Some(0x45)); // F12
        assert_eq!(usage(0x10), Some(0xE1)); // Shift
        assert_eq!(modifier(0xE1), 2);
        assert_eq!(usage(0xC3), None); // a gamepad key is never a keyboard key
        assert_eq!(gamepad_button(0xC3), Some(windows::Gaming::Input::GamepadButtons::A));
    }

    #[test]
    fn the_pointer_is_placed_on_the_picture_not_the_bars() {
        // A 4:3 picture in a 16:9 window: bars left and right.
        let pic = (0.125, 0.0, 0.75, 1.0);
        assert_eq!(on_picture(0.5, 0.5, pic), Some((32768, 32768)));
        assert_eq!(on_picture(0.125, 0.0, pic), Some((0, 0)));
        assert_eq!(on_picture(0.05, 0.5, pic), None);
    }
}
