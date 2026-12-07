#![no_main]
#![no_std]
mod disk;
mod mmu;
mod net;
mod updates;
use core::sync::atomic::{AtomicBool, Ordering};
use core::{
    arch::{asm, global_asm},
    fmt::{self, Write},
};
global_asm!(include_str!("start.S"));

struct Console;
impl Write for Console {
    fn write_str(&mut self, text: &str) -> fmt::Result {
        for byte in text.bytes() {
            unsafe {
                while (0x0900_0018 as *const u32).read_volatile() & 32 != 0 {
                    core::hint::spin_loop();
                }
                (0x0900_0000 as *mut u32).write_volatile(byte as u32);
            }
        }
        Ok(())
    }
}
fn log(args: fmt::Arguments) {
    let _ = Console.write_fmt(args);
}
macro_rules! say {
    ($($arg:tt)*) => {{ $crate::log(format_args!($($arg)*)); $crate::log(format_args!("\n")); }}
}
pub(crate) use say;

#[no_mangle]
extern "C" fn kmain() -> ! {
    let el: u64;
    unsafe {
        asm!("mrs {}, CurrentEL", out(reg) el);
    }
    say!("Stone OS | AArch64 QEMU virt | Rust kernel EL{}", el >> 2);
    if el != 4 {
        halt();
    }
    unsafe {
        mmu::enable();
        core::ptr::addr_of_mut!(DISK).write(disk::open());
        core::ptr::addr_of_mut!(NETWORK).write(net::Network::open());
        asm!("msr sp_el0, {stack}", "msr elr_el1, {entry}", "msr spsr_el1, {pstate}", "isb", "eret",
             stack=in(reg) 0x4080_0000usize, entry=in(reg) 0x4040_0000usize, pstate=in(reg) 0x3c0usize,
             options(noreturn));
    }
}

static SEEN_USER: AtomicBool = AtomicBool::new(false);
// The single core enters syscalls with IRQs masked. The block queue has one owner.
static mut NETWORK: Option<net::Network> = None;
static mut DISK: Option<disk::Disk> = None;
#[no_mangle]
extern "C" fn dispatch(op: u64, value: u64) -> u64 {
    let esr: u64;
    let state: u64;
    unsafe {
        asm!("mrs {}, esr_el1", "mrs {}, spsr_el1", out(reg) esr, out(reg) state);
    }
    if (esr >> 26) != 0x15 || state & 15 != 0 {
        fault();
    }
    if !SEEN_USER.swap(true, Ordering::Relaxed) {
        say!("kernel: first syscall from EL0");
    }
    match op {
        0 => {
            let b = value as u8;
            if b == b'\n' || b.is_ascii_graphic() || b == b' ' {
                let _ = Console.write_char(b as char);
            }
            0
        }
        1 | 4 | 5 => {
            let source = match op {
                1 => updates::Source::Staged,
                5 => {
                    let port = value as u16;
                    let Ok(ip) = u32::try_from(value >> 16) else {
                        return 1;
                    };
                    if port == 0 {
                        return 1;
                    }
                    updates::Source::Online(
                        unsafe { (&mut *core::ptr::addr_of_mut!(NETWORK)).as_mut() },
                        ip.into(),
                        port,
                    )
                }
                _ => updates::Source::Status,
            };
            let disk = unsafe { (&mut *core::ptr::addr_of_mut!(DISK)).as_mut() };
            match disk
                .ok_or("no component disk")
                .and_then(|d| updates::check(d, source))
            {
                Ok(()) => 0,
                Err(e) => {
                    say!("updates: {}", e);
                    1
                }
            }
        }
        2 => {
            say!("kernel: shutdown");
            halt()
        }
        3 => unsafe {
            while (0x0900_0018 as *const u32).read_volatile() & 16 != 0 {
                core::hint::spin_loop();
            }
            ((0x0900_0000 as *const u32).read_volatile() & 0xff) as u64
        },
        _ => u64::MAX,
    }
}

#[no_mangle]
extern "C" fn fault() -> ! {
    let (esr, addr, pc): (u64, u64, u64);
    unsafe {
        asm!("mrs {}, esr_el1", "mrs {}, far_el1", "mrs {}, elr_el1", out(reg) esr, out(reg) addr, out(reg) pc);
    }
    say!(
        "FAULT ec={:#x} status={:#x} addr={:#x} pc={:#x}",
        esr >> 26,
        esr & 63,
        addr,
        pc
    );
    halt()
}
fn halt() -> ! {
    unsafe {
        asm!("hvc #0", in("x0") 0x8400_0008u64, options(nostack));
    }
    loop {
        unsafe {
            asm!("wfe");
        }
    }
}
#[panic_handler]
fn panic(info: &core::panic::PanicInfo) -> ! {
    say!("PANIC {}", info);
    halt()
}
