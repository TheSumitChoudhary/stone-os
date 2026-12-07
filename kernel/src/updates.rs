//! The same two pinned keys authorize network updates, offline updates and both boot slots.
use crate::{disk::Disk, net::Network, say};
use ed25519_dalek::VerifyingKey;
use stone_component::{feed, Block, DISK_MAGIC};
const RELEASE_KEY: &[u8; 32] = include_bytes!(env!("STONE_VERIFY_KEY"));
const TEST_KEY: &[u8; 32] = include_bytes!(env!("STONE_TEST_KEY"));
pub enum Source<'a> {
    Status,
    Staged,
    Online(Option<&'a mut Network>, core::net::Ipv4Addr, u16),
}

pub fn check(disk: &mut Disk, source: Source) -> Result<(), &'static str> {
    let release = VerifyingKey::from_bytes(RELEASE_KEY).map_err(|_| "invalid release key")?;
    let qa = VerifyingKey::from_bytes(TEST_KEY).map_err(|_| "invalid test key")?;
    if release == qa {
        return Err("release and test keys must differ");
    }
    let mut header = [0; 512];
    disk.read_blocks(0, &mut header)
        .map_err(|_| "disk header read")?;
    if &header[..16] != DISK_MAGIC {
        return Err("unrecognized component disk");
    }
    let mut slots = [[0; 512]; 2];
    for (i, slot) in slots.iter_mut().enumerate() {
        disk.read_blocks(i + 2, slot)
            .map_err(|_| "component slot read")?;
    }
    let active = slots
        .iter()
        .enumerate()
        .filter_map(|(i, b)| feed::installed(b, &release, &qa).map(|(v, s)| (v, i, s)))
        .max_by_key(|x| x.0);
    let version = active.map_or(0, |x| x.0);
    let mut selected = active.map(|(v, _, s)| (v, s));
    let candidate = match source {
        Source::Status => None,
        Source::Staged => {
            let mut b = [0; 512];
            disk.read_blocks(1, &mut b)
                .map_err(|_| "staged package read")?;
            (b != [0; 512]).then_some(b)
        }
        Source::Online(net, server, port) => {
            let net = net.ok_or("network unavailable")?;
            let manifest = net.get(server, port, b"/channel.manifest")?;
            let offer = feed::offer(&manifest, &release, &qa)
                .ok_or("release or test signature rejected")?;
            if offer.generation <= version {
                say!("updates: generation already active or older");
                None
            } else {
                say!(
                    "updates: release and test signatures verified for generation {}",
                    offer.generation
                );
                let mut path =
                    *b"/blobs/0000000000000000000000000000000000000000000000000000000000000000";
                let hex = b"0123456789abcdef";
                for (i, b) in offer.digest.iter().enumerate() {
                    path[7 + i * 2] = hex[(b >> 4) as usize];
                    path[8 + i * 2] = hex[(b & 15) as usize];
                }
                let raw: Block = net.get(server, port, &path)?;
                Some(
                    feed::join(&raw, &manifest, &release, &qa)
                        .ok_or("downloaded component rejected")?,
                )
            }
        }
    };
    let mut readback = [0; 512];
    if let Some(ref block) = candidate {
        match feed::installed(block, &release, &qa) {
            Some((next, _)) if next > version => {
                let dest = 2 + active.map_or(0, |x| 1 - x.1);
                disk.write_blocks(dest, block)
                    .map_err(|_| "component write")?;
                disk.flush().map_err(|_| "component flush")?;
                disk.read_blocks(dest, &mut readback)
                    .map_err(|_| "component readback")?;
                if readback != *block {
                    return Err("slot readback differs");
                }
                selected = Some(
                    feed::installed(&readback, &release, &qa).ok_or("invalid stored component")?,
                );
                say!("updates: installed signed motd generation {}", next);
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
