use aes::Aes256;
use cipher::{BlockEncrypt, KeyInit, generic_array::GenericArray};
use hmac::{Hmac, Mac};
use safer_ffi::{prelude::*, slice};
use sha2::{Sha256, Sha512};
use zeroize::Zeroizing;

const PASSCODE: u8 = 1;
const KEY: u8 = 2;
const SALT: usize = 32;
const HEADER: usize = 1 + 4 + SALT;
const TAG: usize = 32;
const MOST_ROUNDS: u32 = 10_000_000;

type Keys = Zeroizing<[u8; 64]>;

fn header(kind: u8, rounds: u32) -> Option<[u8; HEADER]> {
    let mut header = [0; HEADER];
    header[0] = kind;
    header[1..5].copy_from_slice(&rounds.to_be_bytes());
    getrandom::fill(&mut header[5..]).ok()?;
    Some(header)
}

fn stretch(passcode: &[u8], header: &[u8]) -> Option<Keys> {
    let rounds = u32::from_be_bytes(header.get(1..5)?.try_into().ok()?);
    if header[0] != PASSCODE || !(1..=MOST_ROUNDS).contains(&rounds) {
        return None;
    }
    let mut keys = Zeroizing::new([0; 64]);
    pbkdf2::pbkdf2_hmac::<Sha512>(passcode, header, rounds, &mut *keys);
    Some(keys)
}

fn derive(key: &[u8], header: &[u8]) -> Option<Keys> {
    if key.len() < 32 || header[0] != KEY {
        return None;
    }
    let mut code = <Hmac<Sha512> as Mac>::new_from_slice(key).ok()?;
    code.update(header);
    Some(Zeroizing::new(code.finalize().into_bytes().into()))
}

fn mask(key: &[u8], data: &mut [u8]) {
    let cipher = Aes256::new(GenericArray::from_slice(key));
    for (index, chunk) in data.chunks_mut(16).enumerate() {
        let mut block = GenericArray::from((index as u128).to_be_bytes());
        cipher.encrypt_block(&mut block);
        chunk.iter_mut().zip(block).for_each(|(byte, mask)| *byte ^= mask);
    }
}

fn code(key: &[u8], body: &[u8]) -> Option<Hmac<Sha256>> {
    let mut code = <Hmac<Sha256> as Mac>::new_from_slice(key).ok()?;
    code.update(body);
    Some(code)
}

fn seal(keys: &Keys, header: &[u8], data: &[u8], record: &mut [u8]) -> Option<()> {
    if record.len() != HEADER + data.len() + TAG {
        return None;
    }
    let (body, tag) = record.split_at_mut(HEADER + data.len());
    body[..HEADER].copy_from_slice(header);
    body[HEADER..].copy_from_slice(data);
    mask(&keys[..32], &mut body[HEADER..]);
    tag.copy_from_slice(&code(&keys[32..], body)?.finalize().into_bytes());
    Some(())
}

fn open(keys: impl FnOnce(&[u8]) -> Option<Keys>, record: &[u8], data: &mut [u8]) -> Option<()> {
    if record.len() != HEADER + data.len() + TAG {
        return None;
    }
    let (body, tag) = record.split_at(HEADER + data.len());
    let keys = keys(&body[..HEADER])?;
    code(&keys[32..], body)?.verify_slice(tag).ok()?;
    data.copy_from_slice(&body[HEADER..]);
    mask(&keys[..32], data);
    Some(())
}

#[ffi_export]
pub fn client_passcode_seal(passcode: slice::Ref<'_, u8>, rounds: u32, data: slice::Ref<'_, u8>, mut record: slice::Mut<'_, u8>) -> bool {
    header(PASSCODE, rounds).and_then(|header| seal(&stretch(&passcode, &header)?, &header, &data, &mut record)).is_some()
}

#[ffi_export]
pub fn client_passcode_open(passcode: slice::Ref<'_, u8>, record: slice::Ref<'_, u8>, mut data: slice::Mut<'_, u8>) -> bool {
    open(|header| stretch(&passcode, header), &record, &mut data).is_some()
}

#[ffi_export]
pub fn client_key_seal(key: slice::Ref<'_, u8>, data: slice::Ref<'_, u8>, mut record: slice::Mut<'_, u8>) -> bool {
    header(KEY, 0).and_then(|header| seal(&derive(&key, &header)?, &header, &data, &mut record)).is_some()
}

#[ffi_export]
pub fn client_key_open(key: slice::Ref<'_, u8>, record: slice::Ref<'_, u8>, mut data: slice::Mut<'_, u8>) -> bool {
    open(|header| derive(&key, header), &record, &mut data).is_some()
}

#[cfg(test)]
mod tests {
    use super::*;

    const SECRET: [u8; 48] = [7; 48];

    fn sealed(passcode: &[u8]) -> Vec<u8> {
        let mut record = vec![0; HEADER + SECRET.len() + TAG];
        assert!(client_passcode_seal(passcode.into(), 2, SECRET.as_slice().into(), record.as_mut_slice().into()));
        record
    }

    fn opened(passcode: &[u8], record: &[u8]) -> Option<Vec<u8>> {
        let mut data = vec![0; record.len().saturating_sub(HEADER + TAG)];
        client_passcode_open(passcode.into(), record.into(), data.as_mut_slice().into()).then_some(data)
    }

    #[test]
    fn only_the_same_passcode_opens_a_record() {
        let record = sealed(b"correct");
        assert_eq!(opened(b"correct", &record), Some(SECRET.to_vec()));
        for wrong in [b"Correct".as_slice(), b"correct ", b"c", b"\0"] {
            assert_eq!(opened(wrong, &record), None);
        }
    }

    #[test]
    fn every_record_has_its_own_salt_and_hides_the_secret() {
        let (first, second) = (sealed(b"same"), sealed(b"same"));
        assert_ne!(first[5..HEADER], second[5..HEADER]);
        assert_ne!(first[HEADER..], second[HEADER..]);
        assert!(!first.windows(8).any(|part| part == &SECRET[..8] || part.starts_with(b"same")));
    }

    #[test]
    fn a_changed_byte_anywhere_is_refused() {
        let record = sealed(b"correct");
        for index in 0..record.len() {
            let mut changed = record.clone();
            changed[index] ^= 1;
            assert_eq!(opened(b"correct", &changed), None, "byte {index}");
        }
        assert_eq!(opened(b"correct", &record[..record.len() - 1]), None);
        assert_eq!(opened(b"correct", &[]), None);
    }

    #[test]
    fn refuses_a_record_that_asks_for_endless_work() {
        let mut record = sealed(b"correct");
        record[1..5].copy_from_slice(&(MOST_ROUNDS + 1).to_be_bytes());
        assert_eq!(opened(b"correct", &record), None);
        record[1..5].copy_from_slice(&[0; 4]);
        assert_eq!(opened(b"correct", &record), None);
    }

    #[test]
    fn key_and_passcode_records_do_not_mix() {
        let (key, other) = ([1; 32], [2; 32]);
        let mut record = vec![0; HEADER + SECRET.len() + TAG];
        let mut data = SECRET;
        assert!(client_key_seal(key.as_slice().into(), SECRET.as_slice().into(), record.as_mut_slice().into()));
        data.fill(0);
        assert!(client_key_open(key.as_slice().into(), record.as_slice().into(), data.as_mut_slice().into()));
        assert_eq!(data, SECRET);
        assert!(!client_key_open(other.as_slice().into(), record.as_slice().into(), data.as_mut_slice().into()));
        assert_eq!(opened(&key, &record), None);
        assert!(!client_key_seal(key[..16].into(), SECRET.as_slice().into(), record.as_mut_slice().into()));
    }

    #[test]
    fn matches_records_made_with_openssl() {
        let hex = |bytes: &[u8]| bytes.iter().map(|byte| format!("{byte:02x}")).collect::<String>();
        let data: Vec<u8> = (0..48).collect();
        let mut header = [0; HEADER];
        header[..5].copy_from_slice(&[PASSCODE, 0, 0, 3, 232]);
        (0..32).for_each(|index| header[5 + index] = index as u8);
        let mut record = vec![0; HEADER + 48 + TAG];
        seal(&stretch("пароль".as_bytes(), &header).unwrap(), &header, &data, &mut record).unwrap();
        assert_eq!(hex(&record[HEADER..]), "e0f0331856c8506e687278fccd8e5b713d8fd8d0550e014239b5e4f3787bbe5c7afc7c0366303562ca9cb384f712390aab5c7d1c9bf4513e9699a0d98abf17f988e40a1364285d69979f5219395db4de");
        header[..5].copy_from_slice(&[KEY, 0, 0, 0, 0]);
        let mut record = vec![0; HEADER + 5 + TAG];
        seal(&derive(&[9; 32], &header).unwrap(), &header, &data[..5], &mut record).unwrap();
        assert_eq!(hex(&record[HEADER..]), "42d00c7049f7eb165a6e18158acd315bff0c6f30675b7b7c14c5dbf98b887132f81cd8a68a");
    }
}
