// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Each access unit as a fragmented-MP4 segment for Vega's Media Source (W3C Media), the way odp's web page plays
//! H.264 (odp/web/page/mse.js), here in native code and with HEVC too: an init segment when the parameter sets change,
//! then one `moof`+`mdat` per access unit, its media time taken from when it is due on this TV's clock.

/// H.264 or HEVC.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Codec {
    H264,
    Hevc,
}

/// What one access unit became.
#[derive(Debug, Default, PartialEq)]
pub struct Out {
    /// The MSE codec string (`avc1.640028`, `hvc1.1.6.L120.B0`) when `bytes` starts with a new init segment.
    pub codec: Option<String>,
    /// Init segment (if any) and the fragment, to append to the SourceBuffer as they are.
    pub bytes: Vec<u8>,
    /// Where media time 0 is on this TV's clock (Unix microseconds): media time t plays at `t0_us + t`.
    pub t0_us: i64,
}

pub struct Muxer {
    codec: Codec,
    params: Vec<u8>,
    seq: u32,
    t0_us: i64,
    last: u64,
}

fn u32b(n: u32) -> [u8; 4] {
    n.to_be_bytes()
}

fn boxed(kind: &[u8; 4], parts: &[&[u8]]) -> Vec<u8> {
    let len: usize = parts.iter().map(|p| p.len()).sum::<usize>() + 8;
    let mut b = Vec::with_capacity(len);
    b.extend_from_slice(&u32b(len as u32));
    b.extend_from_slice(kind);
    for p in parts {
        b.extend_from_slice(p);
    }
    b
}

fn full(kind: &[u8; 4], version: u8, flags: u32, parts: &[&[u8]]) -> Vec<u8> {
    let head = [version, (flags >> 16) as u8, (flags >> 8) as u8, flags as u8];
    let mut all: Vec<&[u8]> = vec![&head];
    all.extend_from_slice(parts);
    boxed(kind, &all)
}

/// The NAL units of an Annex B access unit.
pub fn nals(au: &[u8]) -> Vec<&[u8]> {
    let mut out = Vec::new();
    let mut start: Option<usize> = None;
    let mut i = 0;
    while i + 2 < au.len() {
        if au[i] == 0 && au[i + 1] == 0 && au[i + 2] == 1 {
            if let Some(s) = start {
                let end = if i > 0 && au[i - 1] == 0 { i - 1 } else { i };
                out.push(&au[s..end.max(s)]);
            }
            start = Some(i + 3);
            i += 3;
        } else {
            i += 1;
        }
    }
    if let Some(s) = start {
        out.push(&au[s..]);
    }
    out.into_iter().filter(|n| !n.is_empty()).collect()
}

fn h264_type(n: &[u8]) -> u8 {
    n[0] & 0x1f
}

fn hevc_type(n: &[u8]) -> u8 {
    (n[0] >> 1) & 0x3f
}

/// A NAL unit's payload without its emulation-prevention bytes.
fn rbsp(n: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(n.len());
    let mut zeros = 0;
    for &b in n {
        if zeros >= 2 && b == 3 {
            zeros = 0;
            continue;
        }
        zeros = if b == 0 { zeros + 1 } else { 0 };
        out.push(b);
    }
    out
}

const MATRIX: [u32; 9] = [0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000];

fn matrix() -> Vec<u8> {
    MATRIX.iter().flat_map(|n| u32b(*n)).collect()
}

fn sample_entry(kind: &[u8; 4], w: u16, h: u16, config: &[u8]) -> Vec<u8> {
    let mut v = vec![0, 0, 0, 0, 0, 0, 0, 1];
    v.extend_from_slice(&[0; 16]);
    v.extend_from_slice(&w.to_be_bytes());
    v.extend_from_slice(&h.to_be_bytes());
    v.extend_from_slice(&u32b(0x00480000));
    v.extend_from_slice(&u32b(0x00480000));
    v.extend_from_slice(&u32b(0));
    v.extend_from_slice(&1u16.to_be_bytes());
    v.extend_from_slice(&[0; 32]);
    v.extend_from_slice(&0x18u16.to_be_bytes());
    v.extend_from_slice(&0xffffu16.to_be_bytes());
    boxed(kind, &[&v, config])
}

fn init(entry: &[u8], w: u16, h: u16) -> Vec<u8> {
    let z = u32b(0);
    let stbl = boxed(
        b"stbl",
        &[
            &full(b"stsd", 0, 0, &[&u32b(1), entry]),
            &full(b"stts", 0, 0, &[&z]),
            &full(b"stsc", 0, 0, &[&z]),
            &full(b"stsz", 0, 0, &[&z, &z]),
            &full(b"stco", 0, 0, &[&z]),
        ],
    );
    let dinf = boxed(b"dinf", &[&full(b"dref", 0, 0, &[&u32b(1), &full(b"url ", 0, 1, &[])])]);
    let minf = boxed(b"minf", &[&full(b"vmhd", 0, 1, &[&[0; 8]]), &dinf, &stbl]);
    let mdhd = full(b"mdhd", 0, 0, &[&z, &z, &u32b(90000), &z, &0x55c4u16.to_be_bytes(), &[0, 0]]);
    let hdlr = full(b"hdlr", 0, 0, &[&z, b"vide", &[0; 12], b"video\0"]);
    let mdia = boxed(b"mdia", &[&mdhd, &hdlr, &minf]);
    let m = matrix();
    let tkhd = full(
        b"tkhd",
        0,
        3,
        &[&z, &z, &u32b(1), &z, &z, &z, &z, &[0, 0, 0, 0, 0, 0, 0, 0], &m, &u32b((w as u32) << 16), &u32b((h as u32) << 16)],
    );
    let mvhd = full(
        b"mvhd",
        0,
        0,
        &[&z, &z, &u32b(1000), &z, &u32b(0x10000), &0x100u16.to_be_bytes(), &[0, 0], &z, &z, &m, &[0; 24], &u32b(2)],
    );
    let mvex = boxed(b"mvex", &[&full(b"trex", 0, 0, &[&u32b(1), &u32b(1), &z, &z, &z])]);
    let ftyp = boxed(b"ftyp", &[b"isom", &u32b(0x200), b"isomiso2avc1mp41"]);
    let moov = boxed(b"moov", &[&mvhd, &boxed(b"trak", &[&tkhd, &mdia]), &mvex]);
    [ftyp, moov].concat()
}

/// avcC and the codec string from an SPS and PPS.
fn avc(sps: &[u8], pps: &[u8], w: u16, h: u16) -> Option<(Vec<u8>, String)> {
    if sps.len() < 4 {
        return None;
    }
    let mut c = vec![1, sps[1], sps[2], sps[3], 0xff, 0xe1];
    c.extend_from_slice(&(sps.len() as u16).to_be_bytes());
    c.extend_from_slice(sps);
    c.push(1);
    c.extend_from_slice(&(pps.len() as u16).to_be_bytes());
    c.extend_from_slice(pps);
    let codec = format!("avc1.{:02x}{:02x}{:02x}", sps[1], sps[2], sps[3]);
    Some((init(&sample_entry(b"avc1", w, h, &boxed(b"avcC", &[&c])), w, h), codec))
}

/// hvcC and the codec string from a VPS, SPS and PPS (the profile, tier and level from the SPS).
fn hvc(vps: &[u8], sps: &[u8], pps: &[u8], w: u16, h: u16) -> Option<(Vec<u8>, String)> {
    // After the 2-byte NAL header: 1 byte (vps id, sub layers, nesting), then profile_tier_level's general part:
    // profile space/tier/idc (1), compatibility flags (4), constraint flags (6), level (1).
    let r = rbsp(sps);
    if r.len() < 15 {
        return None;
    }
    let ptl = &r[3..15];
    let (space, tier, profile) = (ptl[0] >> 6, (ptl[0] >> 5) & 1, ptl[0] & 0x1f);
    let compat = u32::from_be_bytes([ptl[1], ptl[2], ptl[3], ptl[4]]);
    let level = ptl[11];
    let mut c = vec![1];
    c.extend_from_slice(&ptl[0..11]);
    c.push(level);
    // min_spatial_segmentation 0, parallelism 0, chroma 4:2:0, 8-bit (the receiver's hosts send Main or Main 10:
    // decoders take the depth from the SPS), frame rate 0, one temporal layer, nested, 4-byte lengths.
    c.extend_from_slice(&[0xf0, 0x00, 0xfc, 0xfd, 0xf8, 0xf8, 0x00, 0x00, 0x0f]);
    c.push(3);
    for (t, n) in [(32u8, vps), (33, sps), (34, pps)] {
        c.push(0x80 | t);
        c.extend_from_slice(&1u16.to_be_bytes());
        c.extend_from_slice(&(n.len() as u16).to_be_bytes());
        c.extend_from_slice(n);
    }
    // hvc1.<space><profile>.<compat, bits reversed, hex>.<L|H><level>.<constraint bytes, trailing zeros dropped>
    let space = ["", "A", "B", "C"][space as usize];
    let mut cons: Vec<String> = ptl[5..11].iter().map(|b| format!("{b:X}")).collect();
    while cons.len() > 1 && cons.last().map(|s| s == "0").unwrap_or(false) {
        cons.pop();
    }
    let codec = format!("hvc1.{space}{profile}.{:X}.{}{level}.{}", compat.reverse_bits(), if tier == 1 { "H" } else { "L" }, cons.join("."));
    Some((init(&sample_entry(b"hvc1", w, h, &boxed(b"hvcC", &[&c])), w, h), codec))
}

fn fragment(seq: u32, time90k: u64, duration: u32, key: bool, data: &[u8]) -> Vec<u8> {
    let flags = if key { 0x02000000 } else { 0x01010000 };
    let traf = |offset: u32| {
        let tfdt_time = [u32b((time90k >> 32) as u32), u32b(time90k as u32)].concat();
        boxed(
            b"traf",
            &[
                &full(b"tfhd", 0, 0x020000, &[&u32b(1)]),
                &full(b"tfdt", 1, 0, &[&tfdt_time]),
                &full(b"trun", 0, 0x000701, &[&u32b(1), &u32b(offset), &u32b(duration), &u32b(data.len() as u32), &u32b(flags)]),
            ],
        )
    };
    let mfhd = full(b"mfhd", 0, 0, &[&u32b(seq)]);
    let size = boxed(b"moof", &[&mfhd, &traf(0)]).len() as u32;
    let moof = boxed(b"moof", &[&mfhd, &traf(size + 8)]);
    let mut out = Vec::with_capacity(moof.len() + 8 + data.len());
    out.extend_from_slice(&moof);
    out.extend_from_slice(&u32b(data.len() as u32 + 8));
    out.extend_from_slice(b"mdat");
    out.extend_from_slice(data);
    out
}

impl Muxer {
    pub fn new(codec: Codec) -> Muxer {
        Muxer { codec, params: Vec::new(), seq: 1, t0_us: 0, last: 0 }
    }

    /// One access unit (Annex B) due at `show_at_us` on this TV's clock (0: now), `now_us` being the time now.
    /// None: it can't be played (parameter sets that make no sense); an empty `bytes`: waiting for a key frame.
    pub fn frame(&mut self, au: &[u8], key: bool, w: u16, h: u16, show_at_us: i64, now_us: i64) -> Option<Out> {
        let units = nals(au);
        let mut out = Out::default();
        if key {
            let found = |t: u8| match self.codec {
                Codec::H264 => units.iter().find(|n| h264_type(n) == t).copied(),
                Codec::Hevc => units.iter().find(|n| hevc_type(n) == t).copied(),
            };
            let made = match self.codec {
                Codec::H264 => match (found(7), found(8)) {
                    (Some(sps), Some(pps)) => Some((sps, pps, None)),
                    _ => None,
                },
                Codec::Hevc => match (found(32), found(33), found(34)) {
                    (Some(vps), Some(sps), Some(pps)) => Some((sps, pps, Some(vps))),
                    _ => None,
                },
            };
            if let Some((sps, pps, vps)) = made {
                let mut k = [sps, pps, vps.unwrap_or(&[])].concat();
                k.extend_from_slice(&w.to_be_bytes());
                k.extend_from_slice(&h.to_be_bytes());
                if k != self.params {
                    let (seg, codec) = match vps {
                        None => avc(sps, pps, w, h)?,
                        Some(vps) => hvc(vps, sps, pps, w, h)?,
                    };
                    self.params = k;
                    out.bytes = seg;
                    out.codec = Some(codec);
                }
            }
        }
        if self.params.is_empty() {
            return Some(out);
        }
        // The picture's NAL units with 4-byte lengths, without parameter sets and delimiters (they're in the init).
        let codec = self.codec;
        let keep = move |n: &&&[u8]| match codec {
            Codec::H264 => !matches!(h264_type(n), 7 | 8 | 9),
            Codec::Hevc => !matches!(hevc_type(n), 32..=35),
        };
        let mut data = Vec::with_capacity(au.len() + 16);
        for n in units.iter().filter(keep) {
            data.extend_from_slice(&u32b(n.len() as u32));
            data.extend_from_slice(n);
        }
        let at = if show_at_us > 0 { show_at_us } else { now_us + 100_000 };
        if self.t0_us == 0 {
            // Media time starts at 1 s.
            self.t0_us = at - 1_000_000;
        }
        let t = (((at - self.t0_us).max(0) as f64) * 0.09).round() as u64;
        let t = t.max(self.last + 1);
        out.bytes.extend_from_slice(&fragment(self.seq, t, 3000, key, &data));
        self.seq += 1;
        self.last = t;
        out.t0_us = self.t0_us;
        Some(out)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn find(b: &[u8], kind: &[u8; 4]) -> Option<usize> {
        b.windows(4).position(|w| w == kind)
    }

    #[test]
    fn splits_annex_b() {
        let au = [0, 0, 0, 1, 0x67, 1, 2, 0, 0, 1, 0x68, 3, 0, 0, 0, 1, 0x65, 9, 9];
        let n = nals(&au);
        assert_eq!(n, vec![&[0x67, 1, 2][..], &[0x68, 3][..], &[0x65, 9, 9][..]]);
    }

    #[test]
    fn h264_waits_for_a_key_frame_then_inits_once() {
        let mut m = Muxer::new(Codec::H264);
        let p = [0, 0, 0, 1, 0x41, 1, 2, 3];
        assert_eq!(m.frame(&p, false, 1920, 1080, 0, 5_000_000).unwrap().bytes.len(), 0);
        let k = [0, 0, 0, 1, 0x67, 0x64, 0x00, 0x28, 0xac, 0, 0, 0, 1, 0x68, 0xee, 0x3c, 0x80, 0, 0, 0, 1, 0x65, 0x88, 0x84];
        let o = m.frame(&k, true, 1920, 1080, 6_000_000, 5_000_000).unwrap();
        assert_eq!(o.codec.as_deref(), Some("avc1.640028"));
        assert!(find(&o.bytes, b"avcC").is_some() && find(&o.bytes, b"moof").is_some() && find(&o.bytes, b"mdat").is_some());
        assert_eq!(o.t0_us, 5_000_000);
        // The mdat holds the slice only, length-prefixed.
        assert!(o.bytes.ends_with(&[0, 0, 0, 3, 0x65, 0x88, 0x84]));
        let again = m.frame(&k, true, 1920, 1080, 6_016_000, 5_000_000).unwrap();
        assert_eq!(again.codec, None);
        assert!(find(&again.bytes, b"ftyp").is_none());
        let next = m.frame(&p, false, 1920, 1080, 6_032_000, 5_000_000).unwrap();
        assert!(next.bytes.ends_with(&[0, 0, 0, 4, 0x41, 1, 2, 3]));
    }

    #[test]
    fn media_time_follows_the_clock_and_only_goes_forward() {
        let mut m = Muxer::new(Codec::H264);
        let k = [0, 0, 1, 0x67, 0x42, 0xc0, 0x1f, 0, 0, 1, 0x68, 0xce, 0, 0, 1, 0x65, 1];
        m.frame(&k, true, 1280, 720, 2_000_000, 0).unwrap();
        assert_eq!(m.last, 90_000);
        m.frame(&k, true, 1280, 720, 2_500_000, 0).unwrap();
        assert_eq!(m.last, 135_000);
        m.frame(&k, true, 1280, 720, 2_400_000, 0).unwrap();
        assert_eq!(m.last, 135_001);
    }

    #[test]
    fn hevc_codec_string() {
        // VPS/SPS/PPS of an x265 Main 1080p stream (level 4.0: 120).
        let vps = [0x40, 0x01, 0x0c, 0x01, 0xff, 0xff, 0x01, 0x60, 0, 0, 3, 0, 0x90, 0, 0, 3, 0, 0, 3, 0, 0x78, 0x95, 0x98, 0x09];
        let sps = [0x42, 0x01, 0x01, 0x01, 0x60, 0, 0, 3, 0, 0x90, 0, 0, 3, 0, 0, 3, 0, 0x78, 0xa0, 0x03, 0xc0, 0x80, 0x10, 0xe5];
        let pps = [0x44, 0x01, 0xc1, 0x72, 0xb4, 0x62, 0x40];
        let mut au = Vec::new();
        for n in [&vps[..], &sps[..], &pps[..], &[0x26, 0x01, 0xaf][..]] {
            au.extend_from_slice(&[0, 0, 0, 1]);
            au.extend_from_slice(n);
        }
        let mut m = Muxer::new(Codec::Hevc);
        let o = m.frame(&au, true, 1920, 1080, 1_000_000, 0).unwrap();
        assert_eq!(o.codec.as_deref(), Some("hvc1.1.6.L120.90"));
        assert!(find(&o.bytes, b"hvcC").is_some());
        assert!(o.bytes.ends_with(&[0, 0, 0, 3, 0x26, 0x01, 0xaf]));
    }
}
