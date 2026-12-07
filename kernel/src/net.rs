//! Polled Ethernet and a bounded HTTP client for the QEMU development feed.
use crate::disk::{transport, Machine};
use core::{arch::asm, ptr::addr_of_mut};
use smoltcp::{
    iface::{Config, Interface, SocketSet, SocketStorage},
    phy::{Device, DeviceCapabilities, Medium, RxToken, TxToken},
    socket::tcp::{Socket, SocketBuffer},
    time::Instant,
    wire::{EthernetAddress, IpCidr, Ipv4Address},
};
use virtio_drivers::{
    device::net::VirtIONetRaw,
    transport::{mmio::MmioTransport, DeviceType},
};

type Raw = VirtIONetRaw<Machine, MmioTransport, 8>;
const MTU: usize = 1514;
const GATEWAY: Ipv4Address = Ipv4Address::new(10, 0, 2, 2);
static mut RX_DMA: [u8; 2048] = [0; 2048];

fn now() -> Instant {
    let ticks: u64;
    let hz: u64;
    unsafe { asm!("mrs {}, cntvct_el0", "mrs {}, cntfrq_el0", out(reg) ticks, out(reg) hz) };
    Instant::from_millis(((ticks / hz) * 1000 + (ticks % hz) * 1000 / hz) as i64)
}

struct Ethernet {
    raw: Raw,
    rx_token: u16,
    failed: bool,
}
struct Frame {
    bytes: [u8; MTU],
    len: usize,
}
struct Sender<'a>(&'a mut Ethernet);

impl RxToken for Frame {
    fn consume<R, F: FnOnce(&[u8]) -> R>(self, f: F) -> R {
        f(&self.bytes[..self.len])
    }
}
impl TxToken for Sender<'_> {
    fn consume<R, F: FnOnce(&mut [u8]) -> R>(self, len: usize, f: F) -> R {
        let mut buf = [0; MTU];
        let result = f(&mut buf[..len]);
        if self.0.raw.send(&buf[..len]).is_err() {
            self.0.failed = true;
        }
        result
    }
}
impl Device for Ethernet {
    type RxToken<'a> = Frame;
    type TxToken<'a> = Sender<'a>;
    fn capabilities(&self) -> DeviceCapabilities {
        let mut c = DeviceCapabilities::default();
        c.medium = Medium::Ethernet;
        c.max_transmission_unit = MTU;
        c
    }
    fn receive(&mut self, _: Instant) -> Option<(Frame, Sender<'_>)> {
        let ready = self.raw.poll_receive()?;
        // Exactly one pinned RX buffer is lent to the device. Reclaim it before inspecting bytes.
        if ready != self.rx_token {
            self.failed = true;
            return None;
        }
        unsafe {
            let buf = &mut *addr_of_mut!(RX_DMA);
            let Ok((header, len)) = self.raw.receive_complete(ready, buf) else {
                self.failed = true;
                return None;
            };
            let mut frame = Frame {
                bytes: [0; MTU],
                len,
            };
            if len <= MTU && header <= buf.len().saturating_sub(len) {
                frame.bytes[..len].copy_from_slice(&buf[header..header + len]);
            } else {
                frame.len = 0;
            }
            let Ok(next) = self.raw.receive_begin(buf) else {
                self.failed = true;
                return None;
            };
            self.rx_token = next;
            (frame.len != 0).then_some((frame, Sender(self)))
        }
    }
    fn transmit(&mut self, _: Instant) -> Option<Sender<'_>> {
        self.raw.can_send().then_some(Sender(self))
    }
}

pub struct Network {
    eth: Ethernet,
    iface: Interface,
    next_port: u16,
}
impl Network {
    // Called once while the single core still owns all peripherals.
    pub unsafe fn open() -> Option<Self> {
        let mut raw = Raw::new(transport(DeviceType::Network)?).ok()?;
        let mut config = Config::new(EthernetAddress(raw.mac_address()).into());
        config.random_seed = now().total_millis() as u64;
        let rx_token = raw.receive_begin(&mut *addr_of_mut!(RX_DMA)).ok()?;
        let mut eth = Ethernet {
            raw,
            rx_token,
            failed: false,
        };
        let mut iface = Interface::new(config, &mut eth, now());
        iface.update_ip_addrs(|ips| {
            ips.push(IpCidr::new(Ipv4Address::new(10, 0, 2, 15).into(), 24))
                .unwrap();
        });
        iface.routes_mut().add_default_ipv4_route(GATEWAY).ok()?;
        Some(Self {
            eth,
            iface,
            next_port: 49152,
        })
    }
    pub fn get<const N: usize>(
        &mut self,
        server: Ipv4Address,
        port: u16,
        path: &[u8],
    ) -> Result<[u8; N], &'static str> {
        let mut rx = [0; 3072];
        let mut tx = [0; 384];
        let mut storage = [SocketStorage::EMPTY];
        let mut sockets = SocketSet::new(&mut storage[..]);
        let mut socket = Socket::new(
            SocketBuffer::new(&mut rx[..]),
            SocketBuffer::new(&mut tx[..]),
        );
        let local = self.next_port;
        self.next_port = self.next_port.checked_add(1).unwrap_or(49152);
        socket
            .connect(self.iface.context(), (server, port), local)
            .map_err(|_| "feed connection failed")?;
        let h = sockets.add(socket);
        let start = now();
        let mut sent = false;
        let mut response = [0; 2048];
        let mut used = 0;
        // HTTP/1.0 explicitly closes the connection. Require exactly one complete response.
        loop {
            let time = now();
            if (time - start).total_millis() > 3500 {
                return Err("feed request timed out");
            }
            self.iface.poll_maintenance(time);
            self.iface
                .poll_ingress_single(time, &mut self.eth, &mut sockets);
            self.iface.poll_egress(time, &mut self.eth, &mut sockets);
            if self.eth.failed {
                return Err("network device error");
            }
            let sock = sockets.get_mut::<Socket>(h);
            if !sent && sock.can_send() {
                use core::fmt::Write;
                let mut request = Request {
                    bytes: [0; 256],
                    used: 0,
                };
                let resource = core::str::from_utf8(path).map_err(|_| "invalid feed path")?;
                write!(
                    request,
                    "GET {resource} HTTP/1.0\r\nHost: {server}:{port}\r\nConnection: close\r\n\r\n"
                )
                .map_err(|_| "feed request too long")?;
                if sock.send_slice(&request.bytes[..request.used]).ok() != Some(request.used) {
                    return Err("feed send failed");
                }
                sent = true;
            }
            if sock.can_recv() {
                if used == response.len() {
                    return Err("feed response too large");
                }
                used += sock
                    .recv_slice(&mut response[used..])
                    .map_err(|_| "feed receive failed")?;
            }
            if sent && !sock.may_recv() {
                sock.close();
                self.iface.poll_egress(now(), &mut self.eth, &mut sockets);
                return body(&response[..used]);
            }
            if !sock.is_active() {
                return Err("feed unavailable");
            }
            core::hint::spin_loop();
        }
    }
}

struct Request {
    bytes: [u8; 256],
    used: usize,
}
impl core::fmt::Write for Request {
    fn write_str(&mut self, s: &str) -> core::fmt::Result {
        let end = self.used + s.len();
        self.bytes
            .get_mut(self.used..end)
            .ok_or(core::fmt::Error)?
            .copy_from_slice(s.as_bytes());
        self.used = end;
        Ok(())
    }
}

fn body<const N: usize>(response: &[u8]) -> Result<[u8; N], &'static str> {
    let mut headers = [httparse::EMPTY_HEADER; 24];
    let mut parsed = httparse::Response::new(&mut headers);
    let httparse::Status::Complete(offset) = parsed
        .parse(response)
        .map_err(|_| "invalid HTTP response")?
    else {
        return Err("incomplete HTTP response");
    };
    if parsed.code != Some(200) {
        return Err("feed HTTP status is not 200");
    }
    let mut length = None;
    for header in parsed.headers.iter() {
        if header.name.eq_ignore_ascii_case("transfer-encoding") {
            return Err("unsupported transfer encoding");
        }
        if header.name.eq_ignore_ascii_case("content-length") {
            if length.is_some()
                || header.value.is_empty()
                || !header.value.iter().all(u8::is_ascii_digit)
            {
                return Err("invalid content length");
            }
            length = Some(
                core::str::from_utf8(header.value)
                    .ok()
                    .and_then(|v| v.parse::<usize>().ok())
                    .ok_or("invalid content length")?,
            );
        }
    }
    if length != Some(N) {
        return Err("unexpected content length");
    }
    response[offset..]
        .try_into()
        .map_err(|_| "incomplete or oversized feed body")
}
