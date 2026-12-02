// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! The screen's DNS-SD announcement on a real network, from a Linux computer (the TV's own sockets do the same):
//! `cargo run --example announce -- <this computer's IPv4 address> [name]`, then on another computer
//! `avahi-browse -rt _odp-receiver._tcp` or `dns-sd -B _odp-receiver._tcp`. It answers queries for a minute.

#[cfg(target_os = "linux")]
fn main() {
    use std::net::{Ipv4Addr, UdpSocket};
    use std::os::fd::FromRawFd;

    extern "C" {
        fn socket(domain: i32, ty: i32, proto: i32) -> i32;
        fn setsockopt(fd: i32, level: i32, name: i32, value: *const i32, len: u32) -> i32;
        fn bind(fd: i32, addr: *const u8, len: u32) -> i32;
    }
    let args: Vec<String> = std::env::args().skip(1).collect();
    let ip: Ipv4Addr = args.first().and_then(|a| a.parse().ok()).expect("usage: announce <IPv4 address> [name]");
    let name = args.get(1).cloned().unwrap_or_else(|| "Samsung TV".into());

    // 5353 shared with the computer's own responder (SO_REUSEADDR before bind, which std can't do).
    // SAFETY: plain socket calls on a new descriptor.
    let socket = unsafe {
        let fd = socket(2, 2, 0);
        let one = 1i32;
        setsockopt(fd, 1, 2, &one, 4); // SOL_SOCKET, SO_REUSEADDR
        let mut addr = [0u8; 16];
        addr[0] = 2; // AF_INET (little-endian sa_family)
        addr[2..4].copy_from_slice(&5353u16.to_be_bytes());
        assert_eq!(bind(fd, addr.as_ptr(), 16), 0, "can't bind 5353");
        UdpSocket::from_raw_fd(fd)
    };
    socket.join_multicast_v4(&Ipv4Addr::new(224, 0, 0, 251), &Ipv4Addr::UNSPECIFIED).unwrap();
    socket.set_read_timeout(Some(std::time::Duration::from_millis(500))).unwrap();

    let caps = odp::control::Caps::default();
    let mut screen = omninput_screen_tizen::Screen::new(&name, caps, Some([9; 32]));
    screen.listening(54330, ip.octets());
    let group = (Ipv4Addr::new(224, 0, 0, 251), 5353);
    let started = std::time::Instant::now();
    let mut buf = [0u8; 9000];
    while started.elapsed().as_secs() < 60 {
        for act in screen.take() {
            if let omninput_screen_tizen::Act::Mdns { to, bytes } = act {
                let sent = match to {
                    None => socket.send_to(&bytes, group),
                    Some((ip, port)) => socket.send_to(&bytes, (Ipv4Addr::from(ip), port)),
                };
                println!("sent {} bytes to {}", bytes.len(), to.map_or("the group".to_string(), |(i, p)| format!("{}:{p}", Ipv4Addr::from(i))));
                sent.unwrap();
            }
        }
        if let Ok((n, from)) = socket.recv_from(&mut buf) {
            if let std::net::SocketAddr::V4(f) = from {
                screen.mdns(&buf[..n], f.ip().octets(), f.port());
            }
        }
    }
    screen.goodbye();
    for act in screen.take() {
        if let omninput_screen_tizen::Act::Mdns { bytes, .. } = act {
            let _ = socket.send_to(&bytes, group);
        }
    }
}

#[cfg(not(target_os = "linux"))]
fn main() {
    eprintln!("announce runs on Linux");
}
