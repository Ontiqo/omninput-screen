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
    /// The swap chain's size.
    pub size: (u32, u32),
    decoder: Option<Decoder>,
    processor: Option<(ID3D11VideoProcessorEnumerator, ID3D11VideoProcessor, (u32, u32))>,
    /// Checks (--save): the next resting screen and the next picture shown, written as BMP files.
    pub save_rest: Option<std::path::PathBuf>,
    pub save_show: Option<std::path::PathBuf>,
}

/// What the resting screen says.
pub struct Resting<'a> {
    pub name: &'a str,
    pub pin: Option<&'a str>,
    pub address: &'a str,
    pub problem: Option<&'a str>,
}

impl Video {
    pub fn new(target: Target) -> R<Video> {
        unsafe {
            MFStartup(MF_VERSION, MFSTARTUP_FULL).map_err(e("Media Foundation"))?;
            let mut device = None;
            let mut context = None;
            D3D11CreateDevice(None, D3D_DRIVER_TYPE_HARDWARE, HMODULE::default(), D3D11_CREATE_DEVICE_BGRA_SUPPORT | D3D11_CREATE_DEVICE_VIDEO_SUPPORT, None, D3D11_SDK_VERSION, Some(&mut device), None, Some(&mut context))
                .map_err(e("Direct3D"))?;
            let (device, context): (ID3D11Device, ID3D11DeviceContext) = (device.ok_or("no device")?, context.ok_or("no context")?);
            // The decoder works on its own thread with the same device.
            if let Ok(mt) = device.cast::<ID3D11Multithread>() {
                let _ = mt.SetMultithreadProtected(true);
            }
            let video = device.cast::<ID3D11VideoDevice>().ok().zip(context.cast::<ID3D11VideoContext>().ok());
            let dxgi: IDXGIDevice = device.cast().map_err(e("DXGI device"))?;
            let factory: IDXGIFactory2 = dxgi.GetAdapter().map_err(e("adapter"))?.GetParent().map_err(e("DXGI factory"))?;
            let desc = DXGI_SWAP_CHAIN_DESC1 {
                Width: 0,
                Height: 0,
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
            let mut token = 0u32;
            let mut manager = None;
            MFCreateDXGIDeviceManager(&mut token, &mut manager).map_err(e("device manager"))?;
            let manager: IMFDXGIDeviceManager = manager.ok_or("no device manager")?;
            manager.ResetDevice(&device, token).map_err(e("device manager"))?;
            let d2f: ID2D1Factory1 = D2D1CreateFactory(D2D1_FACTORY_TYPE_MULTI_THREADED, None).map_err(e("Direct2D"))?;
            let d2d = d2f.CreateDevice(&dxgi).map_err(e("Direct2D device"))?.CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE).map_err(e("Direct2D context"))?;
            let write: IDWriteFactory = DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED).map_err(e("DirectWrite"))?;
            Ok(Video { save_rest: None, save_show: None, _device: device, _context: context, video, swap, manager, d2d, write, size: (sd.Width, sd.Height), decoder: None, processor: None })
        }
    }

    /// A new picture stream in `codec` ("h264" or "hevc").
    pub fn start(&mut self, codec: &str) -> R<()> {
        self.decoder = Some(Decoder::new(codec, &self.manager)?);
        Ok(())
    }

    pub fn stop(&mut self) {
        self.decoder = None;
    }

    /// Decodes an access unit and shows any picture it makes. Ok(false): it needs a key frame first.
    pub fn frame(&mut self, au: &[u8]) -> R<bool> {
        let Some(dec) = self.decoder.as_mut() else { return Ok(false) };
        let pictures = dec.decode(au)?;
        for (texture, index) in pictures {
            self.show(&texture, index)?;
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
            let black = D3D11_VIDEO_COLOR { Anonymous: D3D11_VIDEO_COLOR_0 { RGBA: D3D11_VIDEO_COLOR_RGBA { R: 0.0, G: 0.0, B: 0.0, A: 1.0 } } };
            video_context.VideoProcessorSetOutputBackgroundColor(vp, false, &black);
            video_context.VideoProcessorSetOutputTargetRect(vp, true, Some(&dest));
            let stream = D3D11_VIDEO_PROCESSOR_STREAM { Enable: true.into(), pInputSurface: std::mem::ManuallyDrop::new(input), ..Default::default() };
            let r = video_context.VideoProcessorBlt(vp, output.as_ref().ok_or("no output view")?, 0, &[stream]);
            r.map_err(e("video processor"))?;
            if let Some(path) = self.save_show.take() {
                self.save(&back, &path)?;
            }
            self.swap.Present(1, DXGI_PRESENT(0)).ok().map_err(e("present"))?;
            Ok(())
        }
    }

    /// The resting screen: Omninput, this screen's name large, how to connect, and the PIN when one is open.
    pub fn rest(&mut self, r: &Resting) -> R<()> {
        unsafe {
            self.processor = None;
            let back: IDXGISurface = self.swap.GetBuffer(0).map_err(e("back buffer"))?;
            let props = D2D1_BITMAP_PROPERTIES1 {
                pixelFormat: D2D1_PIXEL_FORMAT { format: DXGI_FORMAT_B8G8R8A8_UNORM, alphaMode: D2D1_ALPHA_MODE_IGNORE },
                dpiX: 96.0,
                dpiY: 96.0,
                bitmapOptions: D2D1_BITMAP_OPTIONS_TARGET | D2D1_BITMAP_OPTIONS_CANNOT_DRAW,
                colorContext: std::mem::ManuallyDrop::new(None),
            };
            let bitmap = self.d2d.CreateBitmapFromDxgiSurface(&back, Some(&props)).map_err(e("Direct2D target"))?;
            self.d2d.SetTarget(&bitmap);
            let (w, h) = (self.size.0 as f32, self.size.1 as f32);
            let k = w / 1280.0;
            let colour = |rgb: u32| D2D1_COLOR_F { r: ((rgb >> 16) & 255) as f32 / 255.0, g: ((rgb >> 8) & 255) as f32 / 255.0, b: (rgb & 255) as f32 / 255.0, a: 1.0 };
            self.d2d.BeginDraw();
            self.d2d.Clear(Some(&colour(0x0E1A22)));
            // Each piece of text at its place in the 1280 x 720 layout, wrapped within `width` (0: to the right margin).
            let text = |s: &str, x: f32, y: f32, size: f32, bold: bool, rgb: u32, width: f32| -> R<()> {
                let font: Vec<u16> = "Segoe UI".encode_utf16().chain([0]).collect();
                let locale: Vec<u16> = "en-us".encode_utf16().chain([0]).collect();
                let format = self
                    .write
                    .CreateTextFormat(PCWSTR(font.as_ptr()), None, if bold { DWRITE_FONT_WEIGHT_BOLD } else { DWRITE_FONT_WEIGHT_NORMAL }, DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL, size * k, PCWSTR(locale.as_ptr()))
                    .map_err(e("font"))?;
                let brush = self.d2d.CreateSolidColorBrush(&colour(rgb), None).map_err(e("brush"))?;
                let words: Vec<u16> = s.encode_utf16().collect();
                let right = if width > 0.0 { (x + width) * k } else { w - 72.0 * k };
                let rect = D2D_RECT_F { left: x * k, top: y * k, right, bottom: h };
                self.d2d.DrawText(&words, &format, &rect, &brush, D2D1_DRAW_TEXT_OPTIONS_NONE, DWRITE_MEASURING_MODE_NATURAL);
                Ok(())
            };
            let (ink, muted, green, link) = (0xE9F1F5, 0xA3B3BD, 0x2EE0A4, 0x6CC9EA);
            text("Omninput", 72.0, 56.0, 26.0, true, ink, 0.0)?;
            text("This screen is", 72.0, 196.0, 22.0, false, muted, 0.0)?;
            text(r.name, 72.0, 226.0, 72.0, true, ink, 0.0)?;
            if let Some(p) = r.problem {
                text(p, 72.0, 330.0, 22.0, false, 0xFFB4A8, 0.0)?;
            }
            text("1", 94.0, 420.0, 34.0, true, green, 0.0)?;
            text("On your computer, open Omninput, then Screens.", 94.0, 470.0, 22.0, false, ink, 380.0)?;
            text("2", 560.0, 420.0, 34.0, true, green, 0.0)?;
            match r.pin {
                Some(pin) => {
                    text("Type this PIN on the computer:", 560.0, 470.0, 22.0, false, ink, 600.0)?;
                    text(&format!("{} {}", &pin[..pin.len().min(3)], &pin[pin.len().min(3)..]), 560.0, 510.0, 64.0, true, green, 0.0)?;
                }
                None => text(&format!("Choose {}. Press A here if it asks for a PIN.", r.name), 560.0, 470.0, 22.0, false, ink, 600.0)?,
            }
            text("No Omninput yet? omninput.app/get", 72.0, 610.0, 19.0, false, link, 0.0)?;
            if !r.address.is_empty() {
                text(&format!("Not listed? Add it by address: {}", r.address), 72.0, 660.0, 18.0, false, muted, 0.0)?;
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
    av1_decoder().is_some()
}

/// Whether this device decodes HEVC (Xbox One S, One X and Series do; others may lack the decoder).
pub fn decodes_hevc() -> bool {
    unsafe { windows::Win32::System::Com::CoCreateInstance::<_, IMFTransform>(&CLSID_MSH265DecoderMFT, None, windows::Win32::System::Com::CLSCTX_INPROC_SERVER).is_ok() }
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
            if codec == "av1" {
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
