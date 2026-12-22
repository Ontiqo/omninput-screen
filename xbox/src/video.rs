// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! The picture: a computer's H.264 or HEVC decoded on the graphics hardware (Media Foundation with a DXGI device
//! manager), scaled into the swap chain by the video processor (bars kept), and the resting screen drawn with
//! Direct2D and DirectWrite when nothing shows.

use windows::core::{Interface, PCWSTR};
use windows::Win32::Foundation::{HMODULE, RECT};
use windows::Win32::Graphics::Direct2D::Common::*;
use windows::Win32::Graphics::Direct2D::*;
use windows::Win32::Graphics::Direct3D::D3D_DRIVER_TYPE_HARDWARE;
use windows::Win32::Graphics::Direct3D11::*;
use windows::Win32::Graphics::DirectWrite::*;
use windows::Win32::Graphics::Dxgi::Common::*;
use windows::Win32::Graphics::Dxgi::*;
use windows::Win32::Media::MediaFoundation::*;

pub type R<T> = Result<T, String>;

fn e(what: &'static str) -> impl Fn(windows::core::Error) -> String {
    move |err| format!("{what}: {err}")
}

/// Where the picture goes: a CoreWindow (the Xbox app) or a desktop window (checks on a PC).
pub enum Target<'a> {
    Core(&'a windows::UI::Core::CoreWindow),
    Hwnd(windows::Win32::Foundation::HWND),
}

pub struct Video {
    _device: ID3D11Device,
    _context: ID3D11DeviceContext,
    /// The video processor's device (absent on graphics without video processing: the resting screen still shows).
    video: Option<(ID3D11VideoDevice, ID3D11VideoContext)>,
    swap: IDXGISwapChain1,
    manager: IMFDXGIDeviceManager,
    d2d: ID2D1DeviceContext,
    write: IDWriteFactory,
    /// The text's font: the first of the wanted ones the system has (the console may not have Segoe UI).
    family: Vec<u16>,
    /// The swap chain's size.
    pub size: (u32, u32),
    /// Where the picture shown sits in the window (0..1: left, top, width, height), for the mouse.
    pub picture: (f32, f32, f32, f32),
    decoder: Option<Decoder>,
    processor: Option<(ID3D11VideoProcessorEnumerator, ID3D11VideoProcessor, (u32, u32))>,
    /// What goes over the picture, and the picture on screen (to draw again when that changes).
    pub over: Option<Over>,
    last: Option<(ID3D11Texture2D, u32)>,
    /// Checks (--save): the next resting screen and the next picture shown, written as BMP files.
    pub save_rest: Option<std::path::PathBuf>,
    pub save_show: Option<std::path::PathBuf>,
}

/// What goes over a computer's picture: this screen's panel with the line chosen, or how to open it.
pub enum Over {
    Panel(crate::Panel, usize),
    Hint(String),
}

/// Where the panel's parts are, in the 1280 x 720 layout: its left, top, width and height, its first line's top, the
/// lines' size of text, height and step, and the sentence's height.
struct Place {
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    at: f32,
    size: f32,
    row: f32,
    step: f32,
    text_h: f32,
}

const PAD: f32 = 28.0;

/// The panel in the middle (over the resting screen), or at the top (over a picture).
fn place(p: &crate::Panel, top: bool) -> Place {
    let (size, step) = if p.lines.len() > 7 { (19.0, 42.0) } else { (24.0, 60.0) };
    let text_lines = p.text.as_ref().map_or(0.0, |t| (t.chars().count() as f32 / 46.0).ceil());
    let text_h = if text_lines > 0.0 { text_lines * 27.0 + 10.0 } else { 0.0 };
    let h = PAD + 36.0 + 18.0 + text_h + p.lines.len() as f32 * step - 8.0 + 14.0 + 24.0 + PAD;
    // At the top, clear of the edge a TV may cut off.
    let y = if top { 40.0 } else { ((720.0 - h) / 2.0).max(16.0) };
    Place { x: 360.0, y, w: 560.0, h, at: y + PAD + 36.0 + 18.0 + text_h, size, row: step - 8.0, step, text_h }
}

const INK: u32 = 0xE9F1F5;
const MUTED: u32 = 0xA3B3BD;
const GREEN: u32 = 0x2EE0A4;

fn colour(rgb: u32) -> D2D1_COLOR_F {
    rgba(rgb, 1.0)
}

fn rgba(rgb: u32, a: f32) -> D2D1_COLOR_F {
    D2D1_COLOR_F { r: ((rgb >> 16) & 255) as f32 / 255.0, g: ((rgb >> 8) & 255) as f32 / 255.0, b: (rgb & 255) as f32 / 255.0, a }
}

const STRAIGHT: windows_numerics::Matrix3x2 = windows_numerics::Matrix3x2 { M11: 1.0, M12: 0.0, M21: 0.0, M22: 1.0, M31: 0.0, M32: 0.0 };

/// What the resting screen says.
pub struct Resting<'a> {
    pub name: &'a str,
    pub pin: Option<&'a str>,
    pub address: &'a str,
    pub problem: Option<&'a str>,
    /// Against burn-in: the layout's drift (in the 1280 x 720 layout's units), and dimmed after a quiet spell.
    pub shift: (f32, f32),
    pub dim: bool,
    /// The settings panel, when open: its page and the line chosen.
    pub menu: Option<(&'a crate::Panel, usize)>,
    /// A meeting room's screen: anyone in the room may show on it with the PIN.
    pub room: bool,
}

impl Video {
    pub fn new(target: Target) -> R<Video> {
        unsafe {
            MFStartup(MF_VERSION, MFSTARTUP_FULL).map_err(e("Media Foundation"))?;
            let mut device = None;
            let mut context = None;
            // Acting as an original Xbox One (checks): apps there get Direct3D 11 at feature level 10_0.
            let one_levels = [windows::Win32::Graphics::Direct3D::D3D_FEATURE_LEVEL_10_0];
            let levels = crate::as_xbox_one().then_some(&one_levels[..]);
            let mut reached = windows::Win32::Graphics::Direct3D::D3D_FEATURE_LEVEL::default();
            D3D11CreateDevice(None, D3D_DRIVER_TYPE_HARDWARE, HMODULE::default(), D3D11_CREATE_DEVICE_BGRA_SUPPORT | D3D11_CREATE_DEVICE_VIDEO_SUPPORT, levels, D3D11_SDK_VERSION, Some(&mut device), Some(&mut reached), Some(&mut context))
                .map_err(e("Direct3D"))?;
            crate::log(&format!("Direct3D feature level {:#x}", reached.0));
            let (device, context): (ID3D11Device, ID3D11DeviceContext) = (device.ok_or("no device")?, context.ok_or("no context")?);
            // The decoder works on its own thread with the same device.
            if let Ok(mt) = device.cast::<ID3D11Multithread>() {
                let _ = mt.SetMultithreadProtected(true);
            }
            let video = device.cast::<ID3D11VideoDevice>().ok().zip(context.cast::<ID3D11VideoContext>().ok());
            let dxgi: IDXGIDevice = device.cast().map_err(e("DXGI device"))?;
            let factory: IDXGIFactory2 = dxgi.GetAdapter().map_err(e("adapter"))?.GetParent().map_err(e("DXGI factory"))?;
            // The console's window can be tiny when this starts, and a swap chain sized from it (0 x 0) was drawn small and
            // stretched to the TV, blurred (Xbox Series X, 2026-11-27): there, the display's own pixels, 1080p if unknown.
            let (sw, sh) = match &target {
                Target::Core(_) => windows::Graphics::Display::DisplayInformation::GetForCurrentView()
                    .and_then(|d| Ok((d.ScreenWidthInRawPixels()?, d.ScreenHeightInRawPixels()?)))
                    .ok()
                    .filter(|(w, h)| *w >= 1280 && *h >= 720)
                    .unwrap_or((1920, 1080)),
                Target::Hwnd(_) => (0, 0),
            };
            let desc = DXGI_SWAP_CHAIN_DESC1 {
                Width: sw,
                Height: sh,
                Format: DXGI_FORMAT_B8G8R8A8_UNORM,
                SampleDesc: DXGI_SAMPLE_DESC { Count: 1, Quality: 0 },
                BufferUsage: DXGI_USAGE_RENDER_TARGET_OUTPUT,
                BufferCount: 2,
                Scaling: DXGI_SCALING_STRETCH,
                SwapEffect: DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL,
                AlphaMode: DXGI_ALPHA_MODE_IGNORE,
                Flags: 0,
                Stereo: false.into(),
            };
            let swap = match target {
                Target::Core(w) => factory.CreateSwapChainForCoreWindow(&device, &w.cast::<windows::core::IUnknown>().map_err(e("window"))?, &desc, None),
                Target::Hwnd(h) => factory.CreateSwapChainForHwnd(&device, h, &desc, None, None),
            }
            .map_err(e("swap chain"))?;
            let sd = swap.GetDesc1().map_err(e("swap chain size"))?;
            crate::log(&format!("swap chain {}x{}", sd.Width, sd.Height));
            let mut token = 0u32;
            let mut manager = None;
            MFCreateDXGIDeviceManager(&mut token, &mut manager).map_err(e("device manager"))?;
            let manager: IMFDXGIDeviceManager = manager.ok_or("no device manager")?;
            manager.ResetDevice(&device, token).map_err(e("device manager"))?;
            let d2f: ID2D1Factory1 = D2D1CreateFactory(D2D1_FACTORY_TYPE_MULTI_THREADED, None).map_err(e("Direct2D"))?;
            let d2d = d2f.CreateDevice(&dxgi).map_err(e("Direct2D device"))?.CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE).map_err(e("Direct2D context"))?;
            let write: IDWriteFactory = DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED).map_err(e("DirectWrite"))?;
            let (family, fonts) = font_family(&write);
            crate::log(&format!("fonts: {fonts}; text in {}", String::from_utf16_lossy(&family[..family.len().saturating_sub(1)])));
            Ok(Video { over: None, last: None, save_rest: None, save_show: None, _device: device, _context: context, video, swap, manager, d2d, write, family, size: (sd.Width, sd.Height), picture: (0.0, 0.0, 1.0, 1.0), decoder: None, processor: None })
        }
    }

    /// A new picture stream in `codec` ("h264" or "hevc").
    pub fn start(&mut self, codec: &str) -> R<()> {
        self.decoder = Some(Decoder::new(codec, &self.manager)?);
        Ok(())
    }

    /// The picture on screen once more (what goes over it changed).
    pub fn again(&mut self) -> R<()> {
        match self.last.clone() {
            Some((texture, index)) => self.show(&texture, index),
            None => Ok(()),
        }
    }

    pub fn stop(&mut self) {
        self.last = None;
        self.decoder = None;
    }

    /// Decodes an access unit and shows any picture it makes. Ok(false): it needs a key frame first.
    pub fn frame(&mut self, au: &[u8]) -> R<bool> {
        let Some(dec) = self.decoder.as_mut() else { return Ok(false) };
        let pictures = dec.decode(au)?;
        for (texture, index) in pictures {
            self.show(&texture, index)?;
            self.last = Some((texture, index));
        }
        Ok(true)
    }

    /// One decoded picture (a texture array slice) scaled into the back buffer, bars kept, and presented.
    fn show(&mut self, texture: &ID3D11Texture2D, index: u32) -> R<()> {
        let Some((video_device, video_context)) = self.video.clone() else { return Err("this graphics hardware has no video processor".into()) };
        unsafe {
            let mut td = D3D11_TEXTURE2D_DESC::default();
            texture.GetDesc(&mut td);
            let (sw, sh) = self.size;
            let fresh = self.processor.as_ref().is_none_or(|(_, _, s)| *s != (td.Width, td.Height));
            if fresh {
                let cd = D3D11_VIDEO_PROCESSOR_CONTENT_DESC {
                    InputFrameFormat: D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE,
                    InputFrameRate: DXGI_RATIONAL { Numerator: 60, Denominator: 1 },
                    InputWidth: td.Width,
                    InputHeight: td.Height,
                    OutputFrameRate: DXGI_RATIONAL { Numerator: 60, Denominator: 1 },
                    OutputWidth: sw,
                    OutputHeight: sh,
                    Usage: D3D11_VIDEO_USAGE_PLAYBACK_NORMAL,
                };
                let en = video_device.CreateVideoProcessorEnumerator(&cd).map_err(e("video processor"))?;
                let vp = video_device.CreateVideoProcessor(&en, 0).map_err(e("video processor"))?;
                self.processor = Some((en, vp, (td.Width, td.Height)));
            }
            let (en, vp, _) = self.processor.as_ref().unwrap();
            let ivd = D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC {
                FourCC: 0,
                ViewDimension: D3D11_VPIV_DIMENSION_TEXTURE2D,
                Anonymous: D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC_0 { Texture2D: D3D11_TEX2D_VPIV { MipSlice: 0, ArraySlice: index } },
            };
            let mut input = None;
            video_device.CreateVideoProcessorInputView(texture, en, &ivd, Some(&mut input)).map_err(e("input view"))?;
            let back: ID3D11Texture2D = self.swap.GetBuffer(0).map_err(e("back buffer"))?;
            let ovd = D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC {
                ViewDimension: D3D11_VPOV_DIMENSION_TEXTURE2D,
                Anonymous: D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC_0 { Texture2D: D3D11_TEX2D_VPOV { MipSlice: 0 } },
            };
            let mut output = None;
            video_device.CreateVideoProcessorOutputView(&back, en, &ovd, Some(&mut output)).map_err(e("output view"))?;
            // Bars kept: the picture at its own shape, centred.
            let scale = (sw as f64 / td.Width as f64).min(sh as f64 / td.Height as f64);
            let (dw, dh) = ((td.Width as f64 * scale) as i32, (td.Height as f64 * scale) as i32);
            let dest = RECT { left: (sw as i32 - dw) / 2, top: (sh as i32 - dh) / 2, right: (sw as i32 + dw) / 2, bottom: (sh as i32 + dh) / 2 };
            self.picture = (dest.left as f32 / sw as f32, dest.top as f32 / sh as f32, dw as f32 / sw as f32, dh as f32 / sh as f32);
            let black = D3D11_VIDEO_COLOR { Anonymous: D3D11_VIDEO_COLOR_0 { RGBA: D3D11_VIDEO_COLOR_RGBA { R: 0.0, G: 0.0, B: 0.0, A: 1.0 } } };
            video_context.VideoProcessorSetOutputBackgroundColor(vp, false, &black);
            // The whole screen is the output (the bars filled black) and the picture goes in its place: with the output
            // limited to the picture, the bars kept the resting screen's words (seen on an Xbox with a 21:9 desktop).
            video_context.VideoProcessorSetOutputTargetRect(vp, false, None);
            video_context.VideoProcessorSetStreamDestRect(vp, 0, true, Some(&dest));
            let stream = D3D11_VIDEO_PROCESSOR_STREAM { Enable: true.into(), pInputSurface: std::mem::ManuallyDrop::new(input), ..Default::default() };
            let r = video_context.VideoProcessorBlt(vp, output.as_ref().ok_or("no output view")?, 0, &[stream]);
            r.map_err(e("video processor"))?;
            if self.over.is_some() {
                self.draw_over(&back)?;
            }
            if let Some(path) = self.save_show.take() {
                self.save(&back, &path)?;
            }
            self.swap.Present(1, DXGI_PRESENT(0)).ok().map_err(e("present"))?;
            Ok(())
        }
    }

    /// Direct2D draws on the back buffer.
    fn draw_on(&self, back: &IDXGISurface) -> R<()> {
        let props = D2D1_BITMAP_PROPERTIES1 {
            pixelFormat: D2D1_PIXEL_FORMAT { format: DXGI_FORMAT_B8G8R8A8_UNORM, alphaMode: D2D1_ALPHA_MODE_IGNORE },
            dpiX: 96.0,
            dpiY: 96.0,
            bitmapOptions: D2D1_BITMAP_OPTIONS_TARGET | D2D1_BITMAP_OPTIONS_CANNOT_DRAW,
            colorContext: std::mem::ManuallyDrop::new(None),
        };
        unsafe {
            let bitmap = self.d2d.CreateBitmapFromDxgiSurface(back, Some(&props)).map_err(e("Direct2D target"))?;
            self.d2d.SetTarget(&bitmap);
        }
        Ok(())
    }

    /// How many pixels a unit of the 1280 x 720 layout is.
    fn unit(&self) -> f32 {
        self.size.0 as f32 / 1280.0
    }

    fn format(&self, size: f32, bold: bool) -> R<IDWriteTextFormat> {
        let locale: Vec<u16> = "en-us".encode_utf16().chain([0]).collect();
        unsafe {
            self.write
                .CreateTextFormat(PCWSTR(self.family.as_ptr()), None, if bold { DWRITE_FONT_WEIGHT_BOLD } else { DWRITE_FONT_WEIGHT_NORMAL }, DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL, size * self.unit(), PCWSTR(locale.as_ptr()))
                .map_err(e("font"))
        }
    }

    /// Text at its place in the layout, wrapped within `width` (0: to the right margin).
    #[allow(clippy::too_many_arguments)]
    fn words(&self, s: &str, x: f32, y: f32, size: f32, bold: bool, rgb: u32, width: f32, right_aligned: bool) -> R<()> {
        let k = self.unit();
        let format = self.format(size, bold)?;
        let words: Vec<u16> = s.encode_utf16().collect();
        let right = if width > 0.0 { (x + width) * k } else { self.size.0 as f32 - 72.0 * k };
        let rect = D2D_RECT_F { left: x * k, top: y * k, right, bottom: self.size.1 as f32 };
        unsafe {
            if right_aligned {
                let _ = format.SetTextAlignment(DWRITE_TEXT_ALIGNMENT_TRAILING);
            }
            let brush = self.d2d.CreateSolidColorBrush(&colour(rgb), None).map_err(e("brush"))?;
            self.d2d.DrawText(&words, &format, &rect, &brush, D2D1_DRAW_TEXT_OPTIONS_NONE, DWRITE_MEASURING_MODE_NATURAL);
        }
        Ok(())
    }

    /// A rounded shape in the layout, filled and with its edge drawn.
    fn rounded(&self, x: f32, y: f32, w: f32, h: f32, radius: f32, fill: D2D1_COLOR_F, edge: D2D1_COLOR_F, thick: f32) -> R<()> {
        let k = self.unit();
        let shape = D2D1_ROUNDED_RECT { rect: D2D_RECT_F { left: x * k, top: y * k, right: (x + w) * k, bottom: (y + h) * k }, radiusX: radius * k, radiusY: radius * k };
        unsafe {
            let fill = self.d2d.CreateSolidColorBrush(&fill, None).map_err(e("brush"))?;
            let edge = self.d2d.CreateSolidColorBrush(&edge, None).map_err(e("brush"))?;
            self.d2d.FillRoundedRectangle(&shape, &fill);
            self.d2d.DrawRoundedRectangle(&shape, &edge, thick * k.max(1.0), None);
        }
        Ok(())
    }

    /// The panel (omninput-screen SCREENS.md): 560 wide, its title, a sentence, the lines (the chosen one outlined in
    /// green) and the hint.
    fn draw_panel(&self, p: &crate::Panel, chosen: usize, top: bool) -> R<()> {
        let b = place(p, top);
        self.rounded(b.x, b.y, b.w, b.h, 18.0, colour(0x121C25), colour(0x22303B), 1.0)?;
        let inner = b.w - 2.0 * PAD;
        let title_size = (inner / (p.title.chars().count().max(1) as f32 * 0.6)).clamp(20.0, 30.0);
        self.words(&p.title, b.x + PAD, b.y + PAD + (30.0 - title_size) * 0.6, title_size, true, INK, inner, false)?;
        if let Some(t) = &p.text {
            self.words(t, b.x + PAD + 18.0, b.at - b.text_h, 20.0, false, MUTED, inner - 18.0, false)?;
        }
        for (i, line) in p.lines.iter().enumerate() {
            let y = b.at + i as f32 * b.step;
            if i == chosen {
                self.rounded(b.x + PAD, y, inner, b.row, 12.0, rgba(GREEN, 0.12), colour(GREEN), 2.0)?;
            }
            self.words(line, b.x + PAD + 18.0, y + (b.row - b.size * 1.33) / 2.0, b.size, false, INK, inner - 36.0, false)?;
        }
        self.words(&p.hint, b.x + PAD, b.at + p.lines.len() as f32 * b.step - 8.0 + 14.0, 18.0, false, MUTED, inner, false)
    }

    /// The line of the panel over the picture at a point of the window (0..1), and whether in its right half. A gap
    /// between two lines is the nearer one's; the rest of the panel is its first or last line's. None: outside it.
    pub fn over_line(&self, x: f32, y: f32) -> Option<(usize, bool)> {
        let Some(Over::Panel(p, _)) = &self.over else { return None };
        let b = place(p, true);
        let (x, y) = (x * 1280.0, y * self.size.1 as f32 / self.unit());
        if !(b.x..b.x + b.w).contains(&x) || !(b.y..b.y + b.h).contains(&y) {
            return None;
        }
        let i = ((y - b.at + (b.step - b.row) / 2.0) / b.step).floor();
        // The title and the hint do nothing.
        let i = if (0.0..p.lines.len() as f32).contains(&i) { i as usize } else { usize::MAX };
        Some((i, x > b.x + b.w / 2.0))
    }

    /// What goes over the picture, on the back buffer before it is presented.
    fn draw_over(&self, back: &ID3D11Texture2D) -> R<()> {
        let surface: IDXGISurface = back.cast().map_err(e("back buffer"))?;
        self.draw_on(&surface)?;
        unsafe {
            self.d2d.BeginDraw();
            self.d2d.SetTransform(&STRAIGHT);
        }
        let drawn = match &self.over {
            Some(Over::Panel(p, chosen)) => self.draw_panel(p, *chosen, true),
            Some(Over::Hint(t)) => self.draw_hint(t),
            None => Ok(()),
        };
        unsafe {
            self.d2d.EndDraw(None, None).map_err(e("draw"))?;
            self.d2d.SetTarget(None);
        }
        drawn
    }

    /// A short line at the middle of the top.
    fn draw_hint(&self, t: &str) -> R<()> {
        let k = self.unit();
        let words: Vec<u16> = t.encode_utf16().collect();
        let mut m = DWRITE_TEXT_METRICS::default();
        unsafe {
            let layout = self.write.CreateTextLayout(&words, &self.format(20.0, false)?, 1200.0 * k, 100.0 * k).map_err(e("text"))?;
            layout.GetMetrics(&mut m).map_err(e("text"))?;
        }
        let w = m.width / k + 40.0;
        self.rounded((1280.0 - w) / 2.0, 40.0, w, 44.0, 12.0, rgba(0x121C25, 0.87), rgba(0x22303B, 0.87), 1.0)?;
        self.words(t, (1280.0 - w) / 2.0 + 20.0, 40.0 + (44.0 - 26.6) / 2.0, 20.0, false, INK, w, false)
    }

    /// The resting screen: Omninput, this screen's name large, how to connect, and the PIN when one is open.
    pub fn rest(&mut self, r: &Resting) -> R<()> {
        unsafe {
            self.processor = None;
            let back: IDXGISurface = self.swap.GetBuffer(0).map_err(e("back buffer"))?;
            self.draw_on(&back)?;
            let (w, h) = (self.size.0 as f32, self.size.1 as f32);
            let k = w / 1280.0;
            self.d2d.BeginDraw();
            // As the TV apps draw it (Android's Resting.kt): night, a green glow top left and a blue one bottom right.
            self.d2d.Clear(Some(&colour(0x0A1016)));
            for (cx, cy, radius, rgb, a) in [(0.18, 0.2, 0.6, 0x15C98F, 41.0 / 255.0), (0.85, 0.9, 0.65, 0x3B6EF0, 56.0 / 255.0)] {
                let stops = [D2D1_GRADIENT_STOP { position: 0.0, color: rgba(rgb, a) }, D2D1_GRADIENT_STOP { position: 1.0, color: rgba(rgb, 0.0) }];
                let base: &ID2D1RenderTarget = &self.d2d;
                let collection = base.CreateGradientStopCollection(&stops, D2D1_GAMMA_2_2, D2D1_EXTEND_MODE_CLAMP).map_err(e("glow"))?;
                let props = D2D1_RADIAL_GRADIENT_BRUSH_PROPERTIES {
                    center: windows_numerics::Vector2 { X: w * cx, Y: h * cy },
                    gradientOriginOffset: windows_numerics::Vector2 { X: 0.0, Y: 0.0 },
                    radiusX: w * radius,
                    radiusY: w * radius,
                };
                let glow = self.d2d.CreateRadialGradientBrush(&props, None, &collection).map_err(e("glow"))?;
                self.d2d.FillRectangle(&D2D_RECT_F { left: 0.0, top: 0.0, right: w, bottom: h }, &glow);
            }
            // Everything over the background drifts a little (against burn-in).
            self.d2d.SetTransform(&windows_numerics::Matrix3x2 { M11: 1.0, M12: 0.0, M21: 0.0, M22: 1.0, M31: r.shift.0 * k, M32: r.shift.1 * k });
            // Each piece of text at its place in the 1280 x 720 layout, wrapped within `width` (0: to the right margin).
            let text = |s: &str, x: f32, y: f32, size: f32, bold: bool, rgb: u32, width: f32, right_aligned: bool| self.words(s, x, y, size, bold, rgb, width, right_aligned);
            // A card: rounded, nearly opaque, a fine edge.
            let card = |x: f32, y: f32, cw: f32, ch: f32| -> R<()> {
                let shape = D2D1_ROUNDED_RECT { rect: D2D_RECT_F { left: x * k, top: y * k, right: (x + cw) * k, bottom: (y + ch) * k }, radiusX: 18.0 * k, radiusY: 18.0 * k };
                let fill = self.d2d.CreateSolidColorBrush(&rgba(0x121C25, 209.0 / 255.0), None).map_err(e("brush"))?;
                let edge = self.d2d.CreateSolidColorBrush(&colour(0x22303B), None).map_err(e("brush"))?;
                self.d2d.FillRoundedRectangle(&shape, &fill);
                self.d2d.DrawRoundedRectangle(&shape, &edge, k.max(1.0), None);
                Ok(())
            };
            let (ink, muted, green, link) = (INK, MUTED, GREEN, 0x6CC9EA);
            // Omninput's icon (tools/make-icons.py: the teal-to-blue tile with the white screen), 40 by 40.
            {
                const TILE: &[u8] = include_bytes!("omninput-tile.bgra");
                let props = D2D1_BITMAP_PROPERTIES1 {
                    pixelFormat: D2D1_PIXEL_FORMAT { format: DXGI_FORMAT_B8G8R8A8_UNORM, alphaMode: D2D1_ALPHA_MODE_PREMULTIPLIED },
                    dpiX: 96.0,
                    dpiY: 96.0,
                    bitmapOptions: D2D1_BITMAP_OPTIONS_NONE,
                    colorContext: std::mem::ManuallyDrop::new(None),
                };
                let icon = self.d2d.CreateBitmap(D2D_SIZE_U { width: 128, height: 128 }, Some(TILE.as_ptr() as *const _), 128 * 4, &props).map_err(e("icon"))?;
                let place = D2D_RECT_F { left: 72.0 * k, top: 56.0 * k, right: 112.0 * k, bottom: 96.0 * k };
                self.d2d.DrawBitmap(&icon, Some(&place), 1.0, D2D1_INTERPOLATION_MODE_HIGH_QUALITY_CUBIC, None, None);
            }
            text("Omninput", 126.0, 59.0, 26.0, true, ink, 0.0, false)?;
            // The time, top right.
            let now = windows::Win32::System::SystemInformation::GetLocalTime();
            let hour = if now.wHour % 12 == 0 { 12 } else { now.wHour % 12 };
            text(&format!("{hour}:{:02} {}", now.wMinute, if now.wHour < 12 { "am" } else { "pm" }), 900.0, 62.0, 26.0, false, muted, 308.0, true)?;
            text(if r.room { "Meeting room" } else { "This screen is" }, 72.0, 196.0, 22.0, false, muted, 0.0, false)?;
            // The name as large as fits (Segoe UI Bold: about 0.6 of its size a character), 84 at most.
            let size = (1136.0 / (r.name.chars().count().max(1) as f32 * 0.6)).clamp(40.0, 84.0);
            text(r.name, 72.0, 222.0 + (84.0 - size) * 0.5, size, true, ink, 1136.0, false)?;
            if let Some(p) = r.problem {
                text(p, 72.0, 340.0, 20.0, false, 0xF5C26B, 1136.0, false)?;
            }
            // Two cards for the steps, and one on the right for getting Omninput.
            card(72.0, 420.0, 300.0, 212.0)?;
            text("1", 94.0, 442.0, 34.0, true, green, 0.0, false)?;
            text("On your computer, open Omninput, then Screens.", 94.0, 490.0, 22.0, false, ink, 256.0, false)?;
            card(394.0, 420.0, 300.0, 212.0)?;
            text("2", 416.0, 442.0, 34.0, true, green, 0.0, false)?;
            match r.pin {
                Some(pin) => {
                    text("Type this PIN on the computer:", 416.0, 490.0, 22.0, false, ink, 256.0, false)?;
                    text(&format!("{} {}", &pin[..pin.len().min(3)], &pin[pin.len().min(3)..]), 416.0, 548.0, 52.0, true, green, 0.0, false)?;
                }
                None => text(&format!("Choose {}. Press A here if it asks for a PIN.", r.name), 416.0, 490.0, 22.0, false, ink, 256.0, false)?,
            }
            card(908.0, 420.0, 300.0, 96.0)?;
            text("No Omninput yet?", 930.0, 440.0, 19.0, false, ink, 256.0, false)?;
            text("omninput.app/get", 930.0, 466.0, 19.0, false, link, 256.0, false)?;
            let footer = "Press ▼ for this screen's settings";
            if r.address.is_empty() {
                text(footer, 72.0, 654.0, 18.0, false, muted, 0.0, false)?;
            } else {
                text(&format!("Not listed? Add it by address: {} · {footer}", r.address), 72.0, 654.0, 18.0, false, muted, 0.0, false)?;
            }
            // The settings panel (omninput-screen SCREENS.md): the resting screen darkened, a 560-wide panel centred on
            // it with its title, a sentence, the lines (the chosen one outlined in green) and the hint.
            if let Some((p, chosen)) = r.menu {
                self.d2d.SetTransform(&STRAIGHT);
                let shade = self.d2d.CreateSolidColorBrush(&rgba(0x000000, 0.6), None).map_err(e("brush"))?;
                self.d2d.FillRectangle(&D2D_RECT_F { left: 0.0, top: 0.0, right: w, bottom: h }, &shade);
                self.draw_panel(p, chosen, false)?;
            }
            self.d2d.SetTransform(&STRAIGHT);
            // After a quiet spell: dimmed, still readable (a button brings it back).
            if r.dim {
                let shade = self.d2d.CreateSolidColorBrush(&rgba(0x000000, 0.55), None).map_err(e("brush"))?;
                self.d2d.FillRectangle(&D2D_RECT_F { left: 0.0, top: 0.0, right: w, bottom: h }, &shade);
            }
            self.d2d.EndDraw(None, None).map_err(e("draw"))?;
            self.d2d.SetTarget(None);
            if let Some(path) = self.save_rest.take() {
                let tex: ID3D11Texture2D = back.cast().map_err(e("back buffer"))?;
                self.save(&tex, &path)?;
            }
            self.swap.Present(1, DXGI_PRESENT(0)).ok().map_err(e("present"))?;
            Ok(())
        }
    }
}

/// The first of the fonts the resting screen wants that this system has (Segoe UI on Windows; the console's own
/// otherwise), as a NUL-ended name, and how many families the system lists.
fn font_family(write: &IDWriteFactory) -> (Vec<u16>, u32) {
    let wanted = ["Segoe UI", "Segoe UI Variable Text", "Segoe Xbox Regular", "Bahnschrift", "Arial"];
    let fallback = || "Segoe UI".encode_utf16().chain([0]).collect::<Vec<u16>>();
    unsafe {
        let mut collection = None;
        if write.GetSystemFontCollection(&mut collection, false).is_err() {
            return (fallback(), 0);
        }
        let Some(c) = collection else { return (fallback(), 0) };
        let count = c.GetFontFamilyCount();
        for name in wanted {
            let w: Vec<u16> = name.encode_utf16().chain([0]).collect();
            let (mut index, mut exists) = (0u32, windows::core::BOOL(0));
            if c.FindFamilyName(PCWSTR(w.as_ptr()), &mut index, &mut exists).is_ok() && exists.as_bool() {
                return (w, count);
            }
        }
        // None of them: the system's first family, by its own name.
        if let Ok(names) = c.GetFontFamily(0).and_then(|f| f.GetFamilyNames()) {
            let len = names.GetStringLength(0).unwrap_or(0);
            let mut buf = vec![0u16; len as usize + 1];
            if names.GetString(0, &mut buf).is_ok() {
                return (buf, count);
            }
        }
        (fallback(), count)
    }
}

impl Video {
    /// The back buffer as a BMP file (checks).
    fn save(&self, back: &ID3D11Texture2D, path: &std::path::Path) -> R<()> {
        unsafe {
            let mut d = D3D11_TEXTURE2D_DESC::default();
            back.GetDesc(&mut d);
            d.Usage = D3D11_USAGE_STAGING;
            d.BindFlags = 0;
            d.CPUAccessFlags = D3D11_CPU_ACCESS_READ.0 as u32;
            d.MiscFlags = 0;
            let mut staging = None;
            self._device.CreateTexture2D(&d, None, Some(&mut staging)).map_err(e("staging"))?;
            let staging = staging.ok_or("no staging")?;
            self._context.CopyResource(&staging, back);
            let mut m = D3D11_MAPPED_SUBRESOURCE::default();
            self._context.Map(&staging, 0, D3D11_MAP_READ, 0, Some(&mut m)).map_err(e("map"))?;
            let (w, h) = (d.Width as usize, d.Height as usize);
            let mut f = Vec::with_capacity(54 + w * h * 4);
            let size = (54 + w * h * 4) as u32;
            f.extend_from_slice(b"BM");
            f.extend_from_slice(&size.to_le_bytes());
            f.extend_from_slice(&[0, 0, 0, 0, 54, 0, 0, 0, 40, 0, 0, 0]);
            f.extend_from_slice(&(w as i32).to_le_bytes());
            f.extend_from_slice(&(-(h as i32)).to_le_bytes());
            f.extend_from_slice(&[1, 0, 32, 0, 0, 0, 0, 0]);
            f.extend_from_slice(&((w * h * 4) as u32).to_le_bytes());
            f.extend_from_slice(&[0; 16]);
            for y in 0..h {
                let row = std::slice::from_raw_parts((m.pData as *const u8).add(y * m.RowPitch as usize), w * 4);
                f.extend_from_slice(row);
            }
            self._context.Unmap(&staging, 0);
            std::fs::write(path, f).map_err(|err| format!("{}: {err}", path.display()))
        }
    }
}

/// Media Foundation's AV1 decoder (Windows' AV1 Video Extension; on the graphics hardware where it decodes AV1:
/// Xbox Series, recent PCs). Found by its formats: it has no fixed class id.
fn av1_decoder() -> Option<IMFTransform> {
    unsafe {
        let input = MFT_REGISTER_TYPE_INFO { guidMajorType: MFMediaType_Video, guidSubtype: MFVideoFormat_AV1 };
        let output = MFT_REGISTER_TYPE_INFO { guidMajorType: MFMediaType_Video, guidSubtype: MFVideoFormat_NV12 };
        let mut list: *mut Option<IMFActivate> = std::ptr::null_mut();
        let mut count = 0u32;
        MFTEnumEx(MFT_CATEGORY_VIDEO_DECODER, MFT_ENUM_FLAG_SYNCMFT | MFT_ENUM_FLAG_LOCALMFT | MFT_ENUM_FLAG_SORTANDFILTER, Some(&input), Some(&output), &mut list, &mut count).ok()?;
        let found: Vec<IMFActivate> = (0..count as usize).filter_map(|i| (*list.add(i)).take()).collect();
        if !list.is_null() {
            windows::Win32::System::Com::CoTaskMemFree(Some(list as *const _));
        }
        found.iter().find_map(|a| a.ActivateObject::<IMFTransform>().ok())
    }
}

/// Whether this device decodes AV1 (offered to computers only then).
pub fn decodes_av1() -> bool {
    // What the system lists for AV1, by kind (synchronous, asynchronous hardware), for the app's log.
    unsafe {
        let input = MFT_REGISTER_TYPE_INFO { guidMajorType: MFMediaType_Video, guidSubtype: MFVideoFormat_AV1 };
        for (what, flags) in [("sync", MFT_ENUM_FLAG_SYNCMFT | MFT_ENUM_FLAG_LOCALMFT), ("hardware", MFT_ENUM_FLAG_HARDWARE | MFT_ENUM_FLAG_ASYNCMFT), ("all", MFT_ENUM_FLAG_ALL)] {
            let mut list: *mut Option<IMFActivate> = std::ptr::null_mut();
            let mut count = 0u32;
            let ok = MFTEnumEx(MFT_CATEGORY_VIDEO_DECODER, flags, Some(&input), None, &mut list, &mut count).is_ok();
            if !list.is_null() {
                for i in 0..count as usize {
                    drop((*list.add(i)).take());
                }
                windows::Win32::System::Com::CoTaskMemFree(Some(list as *const _));
            }
            crate::log(&format!("AV1 decoders ({what}): {} {count}", if ok { "found" } else { "enumeration failed," }));
        }
    }
    av1_decoder().is_some()
}

/// Whether this device decodes HEVC in hardware (Xbox One S, One X and Series do; an original Xbox One doesn't, though
/// Windows' software decoder may still be there: offering that would invite a stream the console can't keep up with).
pub fn decodes_hevc(video: &Video) -> bool {
    if crate::as_xbox_one() {
        return false;
    }
    let hardware = video.hardware_decodes(&D3D11_DECODER_PROFILE_HEVC_VLD_MAIN, 1920, 1080);
    let decoder = unsafe { windows::Win32::System::Com::CoCreateInstance::<_, IMFTransform>(&CLSID_MSH265DecoderMFT, None, windows::Win32::System::Com::CLSCTX_INPROC_SERVER) };
    crate::log(&format!("HEVC: hardware profile {hardware}, decoder {}", match &decoder { Ok(_) => "present".to_string(), Err(e) => format!("missing ({e})") }));
    hardware && decoder.is_ok()
}

impl Video {
    /// Whether the graphics hardware decodes `profile` at `w` x `h` into NV12 (the decoder's own word, not a guess).
    pub fn hardware_decodes(&self, profile: &windows::core::GUID, w: u32, h: u32) -> bool {
        let Some((vd, _)) = &self.video else { return false };
        unsafe {
            let count = vd.GetVideoDecoderProfileCount();
            let listed = (0..count).any(|i| vd.GetVideoDecoderProfile(i).is_ok_and(|g| g == *profile));
            if !listed {
                return false;
            }
            let desc = D3D11_VIDEO_DECODER_DESC { Guid: *profile, SampleWidth: w, SampleHeight: h, OutputFormat: DXGI_FORMAT_NV12 };
            vd.GetVideoDecoderConfigCount(&desc).is_ok_and(|n| n > 0)
        }
    }

    /// The largest picture to ask computers for with `profile`: 4K where the hardware takes it (and this isn't acting as
    /// an original Xbox One), else 1080p.
    pub fn largest(&self, profile: &windows::core::GUID) -> (u32, u32) {
        if !crate::as_xbox_one() && self.hardware_decodes(profile, 3840, 2160) {
            (3840, 2160)
        } else {
            (1920, 1080)
        }
    }
}

/// Media Foundation's decoder for the stream, giving Direct3D textures.
struct Decoder {
    mft: IMFTransform,
    frame: i64,
}

impl Decoder {
    fn new(codec: &str, manager: &IMFDXGIDeviceManager) -> R<Decoder> {
        unsafe {
            let (mft, subtype): (IMFTransform, _) = match codec {
                "av1" => (av1_decoder().ok_or("no AV1 decoder here")?, MFVideoFormat_AV1),
                "hevc" => (windows::Win32::System::Com::CoCreateInstance(&CLSID_MSH265DecoderMFT, None, windows::Win32::System::Com::CLSCTX_INPROC_SERVER).map_err(e("decoder"))?, MFVideoFormat_HEVC),
                _ => (windows::Win32::System::Com::CoCreateInstance(&CLSID_MSH264DecoderMFT, None, windows::Win32::System::Com::CLSCTX_INPROC_SERVER).map_err(e("decoder"))?, MFVideoFormat_H264),
            };
            if let Ok(attrs) = mft.GetAttributes() {
                let _ = attrs.SetUINT32(&MF_LOW_LATENCY, 1);
            }
            mft.ProcessMessage(MFT_MESSAGE_SET_D3D_MANAGER, manager.as_raw() as usize).map_err(e("hardware decoding"))?;
            let input = MFCreateMediaType().map_err(e("media type"))?;
            input.SetGUID(&MF_MT_MAJOR_TYPE, &MFMediaType_Video).map_err(e("media type"))?;
            input.SetGUID(&MF_MT_SUBTYPE, &subtype).map_err(e("media type"))?;
            // A size to start from (the stream's own follows as a stream change): AV1's decoder offers no output
            // type without one.
            // The console's HEVC decoder too ("decoder output: the requested attribute was not found", Xbox Series X,
            // 2026-11-27).
            if codec == "av1" || codec == "hevc" {
                let _ = input.SetUINT64(&MF_MT_FRAME_SIZE, (1920u64 << 32) | 1080);
            }
            mft.SetInputType(0, &input, 0).map_err(e("decoder input"))?;
            let mut d = Decoder { mft, frame: 0 };
            d.pick_output()?;
            d.mft.ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0).map_err(e("begin"))?;
            d.mft.ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0).map_err(e("start"))?;
            Ok(d)
        }
    }

    fn pick_output(&mut self) -> R<()> {
        unsafe {
            for i in 0.. {
                let Ok(t) = self.mft.GetOutputAvailableType(0, i) else { break };
                if t.GetGUID(&MF_MT_SUBTYPE).ok() == Some(MFVideoFormat_NV12) {
                    return self.mft.SetOutputType(0, &t, 0).map_err(e("decoder output"));
                }
            }
            Ok(())
        }
    }

    /// The pictures this access unit completes: each a texture and its array slice.
    fn decode(&mut self, au: &[u8]) -> R<Vec<(ID3D11Texture2D, u32)>> {
        unsafe {
            let buffer = MFCreateMemoryBuffer(au.len() as u32).map_err(e("buffer"))?;
            let mut p = std::ptr::null_mut();
            buffer.Lock(&mut p, None, None).map_err(e("buffer"))?;
            std::ptr::copy_nonoverlapping(au.as_ptr(), p, au.len());
            buffer.Unlock().map_err(e("buffer"))?;
            buffer.SetCurrentLength(au.len() as u32).map_err(e("buffer"))?;
            let sample = MFCreateSample().map_err(e("sample"))?;
            sample.AddBuffer(&buffer).map_err(e("sample"))?;
            sample.SetSampleTime(self.frame * 166_666).map_err(e("sample"))?;
            self.frame += 1;
            self.mft.ProcessInput(0, &sample, 0).map_err(e("decode"))?;
            let mut out = Vec::new();
            loop {
                let mut o = [MFT_OUTPUT_DATA_BUFFER::default()];
                let mut status = 0u32;
                match self.mft.ProcessOutput(0, &mut o, &mut status) {
                    Ok(()) => {
                        if let Some(s) = o[0].pSample.take() {
                            let b = s.GetBufferByIndex(0).map_err(e("picture"))?;
                            let dx: IMFDXGIBuffer = b.cast().map_err(e("picture"))?;
                            let mut tex: Option<ID3D11Texture2D> = None;
                            dx.GetResource(&ID3D11Texture2D::IID, &mut tex as *mut _ as *mut _).map_err(e("picture"))?;
                            let index = dx.GetSubresourceIndex().map_err(e("picture"))?;
                            if let Some(t) = tex {
                                out.push((t, index));
                            }
                        }
                        let _ = std::mem::ManuallyDrop::into_inner(std::mem::replace(&mut o[0].pEvents, std::mem::ManuallyDrop::new(None)));
                    }
                    Err(err) if err.code() == MF_E_TRANSFORM_NEED_MORE_INPUT => break,
                    Err(err) if err.code() == MF_E_TRANSFORM_STREAM_CHANGE => self.pick_output()?,
                    Err(err) => return Err(format!("decode: {err}")),
                }
            }
            Ok(out)
        }
    }
}
