#![no_std]
#![no_main]
use core::{arch::asm, net::Ipv4Addr};

fn syscall(op: u64, arg: u64) -> u64 {
    let mut result = op;
    unsafe { asm!("svc #0", inout("x0") result, in("x1") arg) }
    result
}

fn download(ip: Ipv4Addr, port: u16) {
    let endpoint = (u64::from(u32::from(ip)) << 16) | u64::from(port);
    syscall(5, endpoint);
}

fn print(text: &str) {
    for b in text.bytes() {
        syscall(0, b as u64);
    }
}

#[no_mangle]
#[link_section = ".text.entry"]
pub extern "C" fn _start() -> ! {
    print("init: native Rust userspace, requesting component check\n");
    #[cfg(feature = "isolation-test")]
    unsafe {
        asm!("ldr xzr, [{addr}]", addr = in(reg) 0x4008_0000usize);
    }
    let status = syscall(4, 0);
    if status != 0 {
        print("init: component storage unavailable\n");
    }
    print("Commands: status, update [IPv4:port], update staged, shutdown\n");
    loop {
        print("stone> ");
        let mut buf = [0u8; 32];
        let mut len = 0usize;
        loop {
            let key = syscall(3, 0) as u8;
            if key == b'\r' || key == b'\n' {
                break;
            }
            if matches!(key, 8 | 127) {
                len = len.saturating_sub(1);
                continue;
            }
            if !key.is_ascii_graphic() && key != b' ' {
                continue;
            }
            syscall(0, key as u64);
            if len < buf.len() {
                buf[len] = key;
            }
            len = len.saturating_add(1);
        }
        print("\n");
        match buf.get(..len) {
            Some(b"status") => {
                syscall(4, 0);
            }
            Some(b"update staged") => {
                syscall(1, 0);
            }
            Some(b"update") => {
                download(Ipv4Addr::new(10, 0, 2, 2), 8080);
            }
            Some(cmd) if cmd.starts_with(b"update ") => {
                let endpoint = core::str::from_utf8(&cmd[7..]).ok().and_then(|arg| {
                    let (ip, port) = match arg.split_once(':') {
                        Some((ip, port)) => (ip.parse::<Ipv4Addr>().ok()?, port),
                        None => (Ipv4Addr::new(10, 0, 2, 2), arg),
                    };
                    Some((ip, port.parse::<u16>().ok()?))
                });
                match endpoint {
                    Some((ip, port)) if port > 0 => download(ip, port),
                    _ => print("Use update [port or IPv4:port]\n"),
                }
            }
            Some(b"shutdown") => {
                syscall(2, 0);
            }
            Some(b"") => {}
            _ => print("Unknown command\n"),
        }
    }
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    print("init: panic\n");
    syscall(2, 0);
    loop {
        core::hint::spin_loop()
    }
}
