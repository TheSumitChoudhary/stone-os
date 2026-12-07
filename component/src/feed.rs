//! A release signature and an independent qualification signature bind the exact network artifact.
use super::{decode, Block};
use ed25519_dalek::{Signature, VerifyingKey};
use sha2::{Digest, Sha256};

const CONTEXT: &[u8; 32] = b"stone:qemu:dev:motd:boot-test/v1";
pub const DESCRIPTION: usize = 72;
pub const RELEASE_NOTE: usize = DESCRIPTION + 64;
pub const MANIFEST: usize = RELEASE_NOTE + 64;
pub type Manifest = [u8; MANIFEST];
// The v1 record reserves zeroed bytes between the message and its release signature.
pub const OFFSET: usize = 208;
const END: usize = OFFSET + MANIFEST;
pub fn describe(record: &Block, release: &VerifyingKey) -> Option<[u8; DESCRIPTION]> {
    let (generation, _) = decode(record, release)?;
    let mut bytes = [0; DESCRIPTION];
    bytes[..32].copy_from_slice(CONTEXT);
    bytes[32..40].copy_from_slice(&generation.to_le_bytes());
    bytes[40..].copy_from_slice(&Sha256::digest(record));
    Some(bytes)
}
pub fn release_ok(note: &[u8; RELEASE_NOTE], release: &VerifyingKey) -> bool {
    &note[..32] == CONTEXT
        && note[32..40] != [0; 8]
        && Signature::from_slice(&note[DESCRIPTION..])
            .is_ok_and(|sig| release.verify_strict(&note[..DESCRIPTION], &sig).is_ok())
}
pub struct Offer {
    pub generation: u64,
    pub digest: [u8; 32],
}
pub fn offer(m: &Manifest, release: &VerifyingKey, qa: &VerifyingKey) -> Option<Offer> {
    if release == qa || !release_ok(m[..RELEASE_NOTE].try_into().ok()?, release) {
        return None;
    }
    qa.verify_strict(
        &m[..RELEASE_NOTE],
        &Signature::from_slice(&m[RELEASE_NOTE..]).ok()?,
    )
    .ok()?;
    Some(Offer {
        generation: u64::from_le_bytes(m[32..40].try_into().ok()?),
        digest: m[40..72].try_into().ok()?,
    })
}
pub fn join(raw: &Block, m: &Manifest, release: &VerifyingKey, qa: &VerifyingKey) -> Option<Block> {
    offer(m, release, qa)?;
    if describe(raw, release)?[..] != m[..DESCRIPTION] {
        return None;
    }
    let mut out = *raw;
    out[OFFSET..END].copy_from_slice(m);
    Some(out)
}
pub fn installed<'a>(
    block: &'a Block,
    release: &VerifyingKey,
    qa: &VerifyingKey,
) -> Option<(u64, &'a str)> {
    let m = block[OFFSET..END].try_into().ok()?;
    let mut raw = *block;
    raw[OFFSET..END].fill(0);
    offer(m, release, qa)?;
    if describe(&raw, release)?[..] != m[..DESCRIPTION] {
        return None;
    }
    let generation = u64::from_le_bytes(raw[32..40].try_into().ok()?);
    let len = u16::from_le_bytes(raw[40..42].try_into().ok()?) as usize;
    Some((generation, core::str::from_utf8(&block[42..42 + len]).ok()?))
}
