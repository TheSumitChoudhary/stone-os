#![no_std]
use ed25519_dalek::{Signature, VerifyingKey};
pub type Block = [u8; 512];
pub const DISK_MAGIC: &[u8; 16] = b"STONEOS-MOTD-V1\0";
const DOMAIN: &[u8; 32] = b"stone:qemu-virt:dev:motd:v1\0\0\0\0\0";
pub const SIGNED_END: usize = 448;

pub fn decode<'a>(block: &'a Block, key: &VerifyingKey) -> Option<(u64, &'a str)> {
    if &block[..32] != DOMAIN {
        return None;
    }
    let sig = Signature::from_slice(&block[SIGNED_END..]).ok()?;
    key.verify_strict(&block[..SIGNED_END], &sig).ok()?;
    let version = u64::from_le_bytes(block[32..40].try_into().ok()?);
    let len = u16::from_le_bytes(block[40..42].try_into().ok()?) as usize;
    if version == 0 || len == 0 || len > 160 || block[42 + len..SIGNED_END].iter().any(|b| *b != 0)
    {
        return None;
    }
    let payload = &block[42..42 + len];
    if !payload.iter().all(|b| (0x20..=0x7e).contains(b)) {
        return None;
    }
    Some((version, core::str::from_utf8(payload).ok()?))
}

pub fn encode(version: u64, message: &[u8]) -> Option<Block> {
    if version == 0
        || message.is_empty()
        || message.len() > 160
        || !message.iter().all(|b| (0x20..=0x7e).contains(b))
    {
        return None;
    }
    let mut record = [0; 512];
    record[..32].copy_from_slice(DOMAIN);
    record[32..40].copy_from_slice(&version.to_le_bytes());
    record[40..42].copy_from_slice(&(message.len() as u16).to_le_bytes());
    record[42..42 + message.len()].copy_from_slice(message);
    Some(record)
}

pub mod feed;
