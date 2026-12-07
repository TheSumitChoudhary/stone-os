//! Signed development records for the QEMU message component. All signature checks run inside the guest.
use crate::{disk::Disk, say};
use ed25519_dalek::VerifyingKey;
use stone_component::{decode, DISK_MAGIC};
const PUBLIC: &[u8; 32] = include_bytes!(env!("STONE_VERIFY_KEY"));
pub fn check(disk: &mut Disk, apply: bool) -> Result<(), &'static str> {
    let key = VerifyingKey::from_bytes(PUBLIC).map_err(|_| "invalid verification key")?;
    let mut header = [0; 512];
    disk.read_blocks(0, &mut header)
        .map_err(|_| "disk header read")?;
    if &header[..16] != DISK_MAGIC {
        return Err("unrecognized component disk");
    }
    let mut slots = [[0; 512]; 2];
    disk.read_blocks(2, &mut slots[0])
        .map_err(|_| "slot A read")?;
    disk.read_blocks(3, &mut slots[1])
        .map_err(|_| "slot B read")?;
    let active = slots
        .iter()
        .enumerate()
        .filter_map(|(slot, record)| {
            decode(record, &key).map(|(version, text)| (version, slot, text))
        })
        .max_by_key(|x| x.0);
    let mut candidate = [0; 512];
    if apply {
        disk.read_blocks(1, &mut candidate)
            .map_err(|_| "staged package read")?;
    }
    let mut selected = active.map(|(v, _, s)| (v, s));
    let mut readback = [0; 512];
    if apply && candidate != [0; 512] {
        match decode(&candidate, &key) {
            Some((version, _)) if version > active.map_or(0, |x| x.0) => {
                let dest = 2 + active.map_or(0, |x| 1 - x.1);
                disk.write_blocks(dest, &candidate)
                    .map_err(|_| "component write")?;
                disk.flush().map_err(|_| "component flush")?;
                disk.read_blocks(dest, &mut readback)
                    .map_err(|_| "component readback")?;
                if readback != candidate {
                    return Err("slot readback differs");
                }
                selected = Some(decode(&readback, &key).ok_or("invalid stored component")?);
                say!("updates: installed signed motd generation {}", version);
            }
            Some(_) => say!("updates: generation already active or older"),
            None => say!("updates: rejected invalid package"),
        }
    }
    match selected {
        Some((v, text)) => say!("active motd [{}]: {}", v, text),
        None => say!("active motd [0]: Stone OS development"),
    }
    Ok(())
}
