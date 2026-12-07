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
