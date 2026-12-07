use ed25519_dalek::{Signer, SigningKey};
use std::{fs::File, io::Read};
use stone_component::{decode, encode, Block, SIGNED_END};

fn ephemeral_key() -> SigningKey {
    let mut seed = [0; 32];
    File::open("/dev/urandom")
        .unwrap()
        .read_exact(&mut seed)
        .unwrap();
    SigningKey::from_bytes(&seed)
}

fn sign(mut bytes: Block, key: &SigningKey) -> Block {
    let sig = key.sign(&bytes[..SIGNED_END]);
    bytes[SIGNED_END..].copy_from_slice(&sig.to_bytes());
    bytes
}

#[test]
fn every_supported_message_length_round_trips() {
    let key = ephemeral_key();
    let message: Vec<u8> = (0..160).map(|i| 32 + (i % 95) as u8).collect();
    for len in 1..=message.len() {
        let text = std::str::from_utf8(&message[..len]).unwrap();
        let record = sign(encode(u64::MAX, text.as_bytes()).unwrap(), &key);
        assert_eq!(
            decode(&record, &key.verifying_key()),
            Some((u64::MAX, text))
        );
    }
}

#[test]
fn publisher_enforces_generation_length_and_printable_ascii() {
    assert!(encode(0, b"message").is_none());
    assert!(encode(1, b"").is_none());
    assert!(encode(1, &[b'a'; 161]).is_none());
    for value in 0..=255u8 {
        assert_eq!(encode(1, &[value]).is_some(), (32..=126).contains(&value));
    }
}

#[test]
fn record_layout_uses_little_endian_and_zero_padding() {
    let record = encode(0x0807060504030201, b"OS").unwrap();
    assert_eq!(&record[..27], b"stone:qemu-virt:dev:motd:v1");
    assert_eq!(&record[27..32], &[0; 5]);
    assert_eq!(&record[32..40], &[1, 2, 3, 4, 5, 6, 7, 8]);
    assert_eq!(&record[40..44], b"\x02\x00OS");
    assert!(record[44..].iter().all(|x| *x == 0));
}

#[test]
fn changing_any_record_byte_invalidates_a_signed_package() {
    let key = ephemeral_key();
    let valid = sign(encode(1, b"immutable").unwrap(), &key);
    for byte in 0..valid.len() {
        let mut changed = valid;
        changed[byte] ^= 1;
        assert!(
            decode(&changed, &key.verifying_key()).is_none(),
            "byte {byte}"
        );
    }
}

#[test]
fn valid_signatures_still_require_the_expected_target_and_schema() {
    let key = ephemeral_key();
    let valid = encode(1, b"text").unwrap();
    for byte in [0, 6, 16, 21, 26, 31] {
        let mut changed = valid;
        changed[byte] ^= 1;
        assert!(decode(&sign(changed, &key), &key.verifying_key()).is_none());
    }
}

#[test]
fn valid_signatures_still_require_canonical_contents() {
    let key = ephemeral_key();
    let valid = encode(1, b"A").unwrap();
    let rejects = |bytes| assert!(decode(&sign(bytes, &key), &key.verifying_key()).is_none());
    for len in [0u16, 2, 161, 406, u16::MAX] {
        let mut record = valid;
        record[40..42].copy_from_slice(&len.to_le_bytes());
        rejects(record);
    }
    let mut zero = valid;
    zero[32..40].fill(0);
    rejects(zero);
    for (index, value) in [(42, 31), (42, 127), (42, 255), (43, 1), (447, 1)] {
        let mut record = valid;
        record[index] = value;
        rejects(record);
    }
}

#[test]
fn unsigned_records_and_other_signers_are_rejected() {
    let key = ephemeral_key();
    let record = encode(1, b"ok").unwrap();
    assert!(decode(&record, &key.verifying_key()).is_none());
    assert!(decode(&sign(record, &ephemeral_key()), &key.verifying_key()).is_none());
}

fn approvals(
    raw: &Block,
    release: &SigningKey,
    qa: &SigningKey,
) -> stone_component::feed::Manifest {
    use stone_component::feed::*;
    let desc = describe(raw, &release.verifying_key()).unwrap();
    let mut m = [0; MANIFEST];
    m[..DESCRIPTION].copy_from_slice(&desc);
    m[DESCRIPTION..RELEASE_NOTE].copy_from_slice(&release.sign(&desc).to_bytes());
    let passed = qa.sign(&m[..RELEASE_NOTE]);
    m[RELEASE_NOTE..].copy_from_slice(&passed.to_bytes());
    m
}

#[test]
fn every_manifest_byte_is_authenticated_before_fetch() {
    use stone_component::feed::*;
    let release = ephemeral_key();
    let qa = ephemeral_key();
    let raw = sign(encode(9, b"test release").unwrap(), &release);
    let m = approvals(&raw, &release, &qa);
    assert_eq!(
        offer(&m, &release.verifying_key(), &qa.verifying_key())
            .unwrap()
            .generation,
        9
    );
    for i in 0..m.len() {
        let mut changed = m;
        changed[i] ^= 1;
        assert!(
            offer(&changed, &release.verifying_key(), &qa.verifying_key()).is_none(),
            "byte {i}"
        );
    }
}

#[test]
fn one_identity_cannot_claim_both_release_and_testing_roles() {
    use stone_component::feed::*;
    let key = ephemeral_key();
    let raw = sign(encode(9, b"release").unwrap(), &key);
    let m = approvals(&raw, &key, &key);
    assert!(offer(&m, &key.verifying_key(), &key.verifying_key()).is_none());
    assert!(join(&raw, &m, &key.verifying_key(), &key.verifying_key()).is_none());
}

#[test]
fn boot_requires_the_exact_package_approved_by_both_keys() {
    use stone_component::feed::*;
    let release = ephemeral_key();
    let qa = ephemeral_key();
    let raw = sign(encode(9, b"release").unwrap(), &release);
    let other = sign(encode(9, b"different").unwrap(), &release);
    let m = approvals(&raw, &release, &qa);
    let bundle = join(&raw, &m, &release.verifying_key(), &qa.verifying_key()).unwrap();
    assert_eq!(
        installed(&bundle, &release.verifying_key(), &qa.verifying_key()),
        Some((9, "release"))
    );
    assert!(installed(&raw, &release.verifying_key(), &qa.verifying_key()).is_none());
    assert!(join(&other, &m, &release.verifying_key(), &qa.verifying_key()).is_none());
    for i in 0..bundle.len() {
        let mut changed = bundle;
        changed[i] ^= 1;
        assert!(
            installed(&changed, &release.verifying_key(), &qa.verifying_key()).is_none(),
            "byte {i}"
        );
    }
}
