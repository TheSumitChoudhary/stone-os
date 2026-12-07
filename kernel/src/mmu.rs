//! QEMU virt, one core, MMU enabled before EL0 entry. All mappings are identity mappings.
use core::arch::asm;
use core::ptr::addr_of_mut;

#[repr(align(4096))]
struct Table([u64; 512]);
static mut ROOT: Table = Table([0; 512]);
static mut IO: Table = Table([0; 512]);
static mut RAM: Table = Table([0; 512]);

const AF: u64 = 1 << 10;
const INNER_SHAREABLE: u64 = 3 << 8;
const USER: u64 = 1 << 6;
const RO: u64 = 1 << 7;
const PXN: u64 = 1 << 53;
const UXN: u64 = 1 << 54;

pub unsafe fn enable() {
    ROOT.0[0] = addr_of_mut!(IO) as u64 | 3;
    ROOT.0[1] = addr_of_mut!(RAM) as u64 | 3;
    let device = AF | (1 << 2) | PXN | UXN | 1;
    for base in [0x0900_0000usize, 0x0a00_0000] {
        IO.0[base >> 21] = base as u64 | device;
    }
    let normal = AF | INNER_SHAREABLE | 1;
    RAM.0[0] = 0x4000_0000 | normal | RO | UXN;
    RAM.0[1] = 0x4020_0000 | normal | PXN | UXN;
    RAM.0[2] = 0x4040_0000 | normal | RO | USER | PXN;
    RAM.0[3] = 0x4060_0000 | normal | USER | PXN | UXN;
    let tcr: u64 = 25 | (1 << 8) | (1 << 10) | (3 << 12) | (1 << 23) | (25 << 16);
    let control: u64;
    asm!("dsb sy", "msr mair_el1, {attributes}", "msr tcr_el1, {tcr}",
         "msr ttbr0_el1, {root}", "isb", "tlbi vmalle1", "dsb sy", "isb",
         "mrs {control}, sctlr_el1", attributes=in(reg) 0xffu64, tcr=in(reg) tcr,
         root=in(reg) addr_of_mut!(ROOT), control=out(reg) control);
    asm!("msr sctlr_el1, {control}", "isb", control=in(reg) (control | 1 | (1<<2) | (1<<12)));
}
