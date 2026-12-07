//! Single-queue, coherent MMIO block device on QEMU virt. DMA allocations are private to EL1.
use core::ptr::{addr_of_mut, NonNull};
use core::sync::atomic::{AtomicUsize, Ordering};
use virtio_drivers::device::blk::VirtIOBlk;
use virtio_drivers::transport::mmio::{MmioTransport, VirtIOHeader};
use virtio_drivers::transport::{DeviceType, Transport};
use virtio_drivers::{BufferDirection, Hal, PhysAddr};

pub struct Machine;
#[repr(align(4096))]
struct Arena([u8; 16 * 4096]);
static mut ARENA: Arena = Arena([0; 16 * 4096]);
static USED: AtomicUsize = AtomicUsize::new(0);

unsafe impl Hal for Machine {
    fn dma_alloc(pages: usize, _: BufferDirection) -> (PhysAddr, NonNull<u8>) {
        let bytes = pages.checked_mul(4096).expect("DMA size");
        let offset = USED.fetch_add(bytes, Ordering::Relaxed);
        assert!(offset + bytes <= 16 * 4096);
        unsafe {
            let ptr = addr_of_mut!(ARENA.0).cast::<u8>().add(offset);
            ptr.write_bytes(0, bytes);
            (ptr as usize, NonNull::new_unchecked(ptr))
        }
    }
    unsafe fn dma_dealloc(_: PhysAddr, _: NonNull<u8>, _: usize) -> i32 {
        0
    }
    unsafe fn mmio_phys_to_virt(addr: PhysAddr, size: usize) -> NonNull<u8> {
        assert!(
            addr >= 0x0a00_0000 && addr.checked_add(size).is_some_and(|end| end <= 0x0a00_4000)
        );
        NonNull::new(addr as *mut u8).unwrap()
    }
    unsafe fn share(buf: NonNull<[u8]>, _: BufferDirection) -> PhysAddr {
        buf.cast::<u8>().as_ptr() as usize
    }
    unsafe fn unshare(_: PhysAddr, _: NonNull<[u8]>, _: BufferDirection) {}
}

pub type Disk = VirtIOBlk<Machine, MmioTransport>;
pub fn open() -> Option<Disk> {
    let disk = Disk::new(transport(DeviceType::Block)?).ok()?;
    (disk.capacity() == 8).then_some(disk)
}

// The virt board has 32 non-overlapping virtio MMIO transports.
pub fn transport(kind: DeviceType) -> Option<MmioTransport> {
    for addr in (0x0a00_0000..0x0a00_4000usize).step_by(0x200) {
        let header = NonNull::new(addr as *mut VirtIOHeader)?;
        if let Ok(transport) = unsafe { MmioTransport::new(header) } {
            if transport.device_type() == kind {
                return Some(transport);
            }
        }
    }
    None
}
