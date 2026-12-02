// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! The screen's DNS-SD announcement over multicast DNS (ODP L0: `_odp-receiver._tcp.local`), answered by the app
//! itself: a Samsung TV's web app has no DNS-SD service of its own, but its sockets join 224.0.0.251:5353. Sans I/O:
//! the app hands over each packet heard on 5353 and sends what comes back.

pub const SERVICE: &str = "_odp-receiver._tcp.local";
const SERVICES: &str = "_services._dns-sd._udp.local";

const PTR: u16 = 12;
const TXT: u16 = 16;
const SRV: u16 = 33;
const A: u16 = 1;
const ANY: u16 = 255;
const IN: u16 = 1;
/// The cache-flush bit on records only this screen owns (RFC 6762 10.2).
const FLUSH: u16 = 0x8000;

/// What the screen announces.
#[derive(Clone, Debug, PartialEq)]
pub struct Announce {
    /// The instance's label (unique on the network: the name and part of this screen's id).
    pub instance: String,
    /// This screen's host name, without `.local`.
    pub host: String,
    pub ip: [u8; 4],
    pub port: u16,
    /// key=value strings.
    pub txt: Vec<String>,
}

impl Announce {
    fn instance_name(&self) -> String {
        format!("{}.{SERVICE}", self.instance)
    }

    fn host_name(&self) -> String {
        format!("{}.local", self.host)
    }

    /// The unsolicited announcement (sent at start and when anything in it changes); `ttl_scale` 0 is the goodbye.
    pub fn announcement(&self, goodbye: bool) -> Vec<u8> {
        let mut w = Writer::response(0, 0);
        let k = if goodbye { 0 } else { 1 };
        w.ptr(SERVICE, &self.instance_name(), 4500 * k);
        w.srv(&self.instance_name(), &self.host_name(), self.port, 120 * k);
        w.txt(&self.instance_name(), &self.txt, 4500 * k);
        w.a(&self.host_name(), self.ip, 120 * k);
        w.finish(0, 4, 0)
    }

    /// The answer to a query heard on 5353 from `from_port`, if it asks about this screen. A query from a port other
    /// than 5353 is a one-shot (legacy) query: answered to the sender with its id and question, short-lived.
    pub fn answer(&self, packet: &[u8], from_port: u16) -> Option<Vec<u8>> {
        let q = parse_query(packet)?;
        let legacy = from_port != 5353;
        let (mut ptr_services, mut ptr, mut srv, mut txt, mut a) = (false, false, false, false, false);
        let instance = self.instance_name();
        let host = self.host_name();
        for (name, qtype) in &q.questions {
            let is = |n: &str| name.eq_ignore_ascii_case(n);
            if is(SERVICES) && matches!(*qtype, PTR | ANY) {
                ptr_services = true;
            }
            if is(SERVICE) && matches!(*qtype, PTR | ANY) {
                ptr = true;
            }
            if is(&instance) {
                srv |= matches!(*qtype, SRV | ANY);
                txt |= matches!(*qtype, TXT | ANY);
            }
            if is(&host) && matches!(*qtype, A | ANY) {
                a = true;
            }
        }
        if !(ptr_services || ptr || srv || txt || a) {
            return None;
        }
        let ttl = |t: u32| if legacy { t.min(10) } else { t };
        let mut w = Writer::response(if legacy { q.id } else { 0 }, if legacy { 0 } else { FLUSH });
        let mut qd = 0;
        if legacy {
            for (name, qtype) in &q.questions {
                w.name(name);
                w.u16(*qtype);
                w.u16(IN);
                qd += 1;
            }
        }
        let mut an = 0;
        if ptr_services {
            w.ptr(SERVICES, SERVICE, ttl(4500));
            an += 1;
        }
        if ptr {
            w.ptr(SERVICE, &instance, ttl(4500));
            an += 1;
        }
        if srv {
            w.srv(&instance, &host, self.port, ttl(120));
            an += 1;
        }
        if txt {
            w.txt(&instance, &self.txt, ttl(4500));
            an += 1;
        }
        if a {
            w.a(&host, self.ip, ttl(120));
            an += 1;
        }
        // What a browser asks next comes along (RFC 6763 12): the service, then where it is.
        let mut ar = 0;
        if ptr {
            if !srv {
                w.srv(&instance, &host, self.port, ttl(120));
                ar += 1;
            }
            if !txt {
                w.txt(&instance, &self.txt, ttl(4500));
                ar += 1;
            }
        }
        if (ptr || srv) && !a {
            w.a(&host, self.ip, ttl(120));
            ar += 1;
        }
        Some(w.finish(qd, an, ar))
    }
}

struct Query {
    id: u16,
    questions: Vec<(String, u16)>,
}

fn parse_query(p: &[u8]) -> Option<Query> {
    if p.len() < 12 {
        return None;
    }
    let id = u16::from_be_bytes([p[0], p[1]]);
    let flags = u16::from_be_bytes([p[2], p[3]]);
    if flags & 0x8000 != 0 || flags & 0x7800 != 0 {
        return None; // a response, or not a standard query
    }
    let qd = u16::from_be_bytes([p[4], p[5]]) as usize;
    let mut at = 12;
    let mut questions = Vec::new();
    for _ in 0..qd.min(32) {
        let (name, next) = read_name(p, at)?;
        if next + 4 > p.len() {
            return None;
        }
        let qtype = u16::from_be_bytes([p[next], p[next + 1]]);
        questions.push((name, qtype));
        at = next + 4;
    }
    Some(Query { id, questions })
}

/// A name at `at` (following compression pointers), and where the record goes on after it.
fn read_name(p: &[u8], mut at: usize) -> Option<(String, usize)> {
    let mut labels: Vec<String> = Vec::new();
    let mut end = None;
    for _ in 0..64 {
        let len = *p.get(at)? as usize;
        if len == 0 {
            return Some((labels.join("."), end.unwrap_or(at + 1)));
        }
        if len & 0xC0 == 0xC0 {
            let to = ((len & 0x3F) << 8) | *p.get(at + 1)? as usize;
            end.get_or_insert(at + 2);
            if to >= at {
                return None; // pointers go backwards
            }
            at = to;
            continue;
        }
        let label = p.get(at + 1..at + 1 + len)?;
        labels.push(String::from_utf8_lossy(label).into_owned());
        at += 1 + len;
    }
    None
}

struct Writer {
    buf: Vec<u8>,
    flush: u16,
}

impl Writer {
    fn response(id: u16, flush: u16) -> Writer {
        let mut buf = Vec::with_capacity(512);
        buf.extend_from_slice(&id.to_be_bytes());
        buf.extend_from_slice(&0x8400u16.to_be_bytes()); // a response, authoritative
        buf.extend_from_slice(&[0; 8]);
        Writer { buf, flush }
    }

    fn finish(mut self, qd: u16, an: u16, ar: u16) -> Vec<u8> {
        self.buf[4..6].copy_from_slice(&qd.to_be_bytes());
        self.buf[6..8].copy_from_slice(&an.to_be_bytes());
        self.buf[10..12].copy_from_slice(&ar.to_be_bytes());
        self.buf
    }

    fn u16(&mut self, v: u16) {
        self.buf.extend_from_slice(&v.to_be_bytes());
    }

    /// A name; the first label may hold dots (an instance's own name), the rest is the service or `local`.
    fn name(&mut self, name: &str) {
        for label in split_name(name) {
            let b = label.as_bytes();
            let b = &b[..b.len().min(63)];
            self.buf.push(b.len() as u8);
            self.buf.extend_from_slice(b);
        }
        self.buf.push(0);
    }

    fn record(&mut self, name: &str, rtype: u16, class: u16, ttl: u32, data: &[u8]) {
        self.name(name);
        self.u16(rtype);
        self.u16(class);
        self.buf.extend_from_slice(&ttl.to_be_bytes());
        self.u16(data.len() as u16);
        self.buf.extend_from_slice(data);
    }

    fn encoded(name: &str) -> Vec<u8> {
        let mut w = Writer { buf: Vec::new(), flush: 0 };
        w.name(name);
        w.buf
    }

    fn ptr(&mut self, name: &str, to: &str, ttl: u32) {
        self.record(name, PTR, IN, ttl, &Writer::encoded(to));
    }

    fn srv(&mut self, name: &str, host: &str, port: u16, ttl: u32) {
        let mut d = vec![0, 0, 0, 0];
        d.extend_from_slice(&port.to_be_bytes());
        d.extend_from_slice(&Writer::encoded(host));
        self.record(name, SRV, IN | self.flush, ttl, &d);
    }

    fn txt(&mut self, name: &str, items: &[String], ttl: u32) {
        let mut d = Vec::new();
        for s in items {
            let b = &s.as_bytes()[..s.len().min(255)];
            d.push(b.len() as u8);
            d.extend_from_slice(b);
        }
        if d.is_empty() {
            d.push(0);
        }
        self.record(name, TXT, IN | self.flush, ttl, &d);
    }

    fn a(&mut self, name: &str, ip: [u8; 4], ttl: u32) {
        self.record(name, A, IN | self.flush, ttl, &ip);
    }
}

/// Labels of a name, keeping an instance's own name (which may hold dots) whole: everything before the service.
fn split_name(name: &str) -> Vec<&str> {
    for tail in [SERVICE, SERVICES] {
        if let Some(head) = name.strip_suffix(tail).and_then(|h| h.strip_suffix('.')) {
            let mut v = vec![head];
            v.extend(tail.split('.'));
            return v;
        }
    }
    name.split('.').filter(|l| !l.is_empty()).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn screen() -> Announce {
        Announce {
            instance: "Lounge TV (ab12)".into(),
            host: "omninput-screen-ab12cd34".into(),
            ip: [192, 168, 1, 20],
            port: 54330,
            txt: vec!["v=1.0".into(), "name=Lounge TV".into(), "role=receiver".into()],
        }
    }

    fn query(id: u16, name: &str, qtype: u16) -> Vec<u8> {
        let mut w = Writer { buf: Vec::new(), flush: 0 };
        w.buf.extend_from_slice(&id.to_be_bytes());
        w.buf.extend_from_slice(&[0, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
        w.name(name);
        w.u16(qtype);
        w.u16(IN);
        w.buf
    }

    /// Every record in a response: (name, type, ttl, data).
    fn records(p: &[u8]) -> Vec<(String, u16, u32, Vec<u8>)> {
        let count = |i: usize| u16::from_be_bytes([p[i], p[i + 1]]) as usize;
        let (qd, n) = (count(4), count(6) + count(8) + count(10));
        let mut at = 12;
        for _ in 0..qd {
            at = read_name(p, at).unwrap().1 + 4;
        }
        let mut out = Vec::new();
        for _ in 0..n {
            let (name, next) = read_name(p, at).unwrap();
            let rtype = u16::from_be_bytes([p[next], p[next + 1]]);
            let ttl = u32::from_be_bytes(p[next + 4..next + 8].try_into().unwrap());
            let len = u16::from_be_bytes([p[next + 8], p[next + 9]]) as usize;
            out.push((name, rtype, ttl, p[next + 10..next + 10 + len].to_vec()));
            at = next + 10 + len;
        }
        out
    }

    #[test]
    fn a_browse_finds_the_instance_where_it_is_and_its_txt() {
        let s = screen();
        let r = s.answer(&query(0, SERVICE, PTR), 5353).unwrap();
        let recs = records(&r);
        let ptr = recs.iter().find(|r| r.1 == PTR).unwrap();
        assert_eq!(read_name(&ptr.3, 0).unwrap().0, "Lounge TV (ab12)._odp-receiver._tcp.local");
        let srv = recs.iter().find(|r| r.1 == SRV).unwrap();
        assert_eq!(u16::from_be_bytes([srv.3[4], srv.3[5]]), 54330);
        assert_eq!(read_name(&srv.3, 6).unwrap().0, "omninput-screen-ab12cd34.local");
        assert!(recs.iter().any(|r| r.1 == A && r.3 == vec![192, 168, 1, 20]));
        let txt = recs.iter().find(|r| r.1 == TXT).unwrap();
        assert_eq!(txt.3[0] as usize, "v=1.0".len());
        assert!(String::from_utf8_lossy(&txt.3).contains("name=Lounge TV"));
    }

    #[test]
    fn other_services_and_responses_get_no_answer() {
        let s = screen();
        assert!(s.answer(&query(0, "_airplay._tcp.local", PTR), 5353).is_none());
        let mut response = query(0, SERVICE, PTR);
        response[2] = 0x84;
        assert!(s.answer(&response, 5353).is_none());
        assert!(s.answer(&[1, 2, 3], 5353).is_none());
    }

    #[test]
    fn a_one_shot_query_gets_its_id_its_question_and_short_lives() {
        let r = screen().answer(&query(0x1234, "_ODP-receiver._tcp.local", PTR), 50000).unwrap();
        assert_eq!(&r[..2], &[0x12, 0x34]);
        assert_eq!(u16::from_be_bytes([r[4], r[5]]), 1);
        assert!(records(&r).iter().all(|r| r.2 <= 10));
    }

    #[test]
    fn the_host_name_and_the_instance_are_answered_and_a_goodbye_has_no_life() {
        let s = screen();
        let a = records(&s.answer(&query(0, "omninput-screen-ab12cd34.local", A), 5353).unwrap());
        assert_eq!(a.len(), 1);
        let srv = records(&s.answer(&query(0, "Lounge TV (ab12)._odp-receiver._tcp.local", SRV), 5353).unwrap());
        assert_eq!(srv[0].1, SRV);
        assert!(records(&s.announcement(true)).iter().all(|r| r.2 == 0));
        assert_eq!(records(&s.announcement(false)).len(), 4);
    }

    #[test]
    fn compressed_questions_are_read() {
        // Two questions, the second pointing into the first ("local" at offset 12 + len of the service labels).
        let mut q = query(0, SERVICE, PTR);
        q[5] = 2;
        let local_at = 12 + 1 + "_odp-receiver".len() + 1 + "_tcp".len();
        q.extend_from_slice(&[4]);
        q.extend_from_slice(b"none");
        q.extend_from_slice(&[0xC0, local_at as u8, 0, 1, 0, 1]);
        let parsed = parse_query(&q).unwrap();
        assert_eq!(parsed.questions[1].0, "none.local");
    }
}
