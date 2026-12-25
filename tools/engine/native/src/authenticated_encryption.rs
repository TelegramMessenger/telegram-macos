use aes_gcm::aead::AeadInPlace;
use aes_gcm::{Aes256Gcm, KeyInit, Nonce, Tag};
use hkdf::Hkdf;
use sha2::Sha256;
use zeroize::Zeroize;

use crate::memory::{input, output};

const NONCE: usize = 12;
const TAG: usize = 16;

fn cipher(key: &[u8], nonce: &[u8]) -> Option<Aes256Gcm> {
    if nonce.len() != NONCE {
        return None;
    }
    Aes256Gcm::new_from_slice(key).ok()
}

fn seal(key: &[u8], nonce: &[u8], context: &[u8], data: &mut [u8], tag: &mut [u8]) -> bool {
    let sealed = cipher(key, nonce).and_then(|cipher| cipher.encrypt_in_place_detached(Nonce::from_slice(nonce), context, data).ok());
    let Some(sealed) = sealed else {
        data.zeroize();
        return false;
    };
    tag.copy_from_slice(&sealed);
    true
}

fn open(key: &[u8], nonce: &[u8], context: &[u8], data: &mut [u8], tag: &[u8]) -> bool {
    let opened = cipher(key, nonce).is_some_and(|cipher| cipher.decrypt_in_place_detached(Nonce::from_slice(nonce), context, data, Tag::from_slice(tag)).is_ok());
    if !opened {
        data.zeroize();
    }
    opened
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_aes_gcm_seal(key: *const u8, key_length: usize, nonce: *const u8, nonce_length: usize, context: *const u8, context_length: usize, data: *mut u8, count: usize, tag: *mut u8) -> bool {
    if tag.is_null() {
        return false;
    }
    unsafe { seal(input(key, key_length), input(nonce, nonce_length), input(context, context_length), output(data, count), output(tag, TAG)) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_aes_gcm_open(key: *const u8, key_length: usize, nonce: *const u8, nonce_length: usize, context: *const u8, context_length: usize, data: *mut u8, count: usize, tag: *const u8) -> bool {
    if tag.is_null() {
        return false;
    }
    unsafe { open(input(key, key_length), input(nonce, nonce_length), input(context, context_length), output(data, count), input(tag, TAG)) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_hkdf_sha256(key: *const u8, key_length: usize, salt: *const u8, salt_length: usize, info: *const u8, info_length: usize, out: *mut u8, count: usize) -> bool {
    unsafe { Hkdf::<Sha256>::new(Some(input(salt, salt_length)), input(key, key_length)).expand(input(info, info_length), output(out, count)).is_ok() }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_wipe(data: *mut u8, count: usize) {
    unsafe { output(data, count) }.zeroize();
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hex(text: &str) -> Vec<u8> {
        (0..text.len()).step_by(2).map(|index| u8::from_str_radix(&text[index..index + 2], 16).unwrap()).collect()
    }

    #[test]
    fn seals_the_published_vector() {
        let key = hex("feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308");
        let nonce = hex("cafebabefacedbaddecaf888");
        let context = hex("feedfacedeadbeeffeedfacedeadbeefabaddad2");
        let plain = hex("d9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a721c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39");
        let expected = hex("522dc1f099567d07f47f37a32a84427d643a8cdcbfe5c0c97598a2bd2555d1aa8cb08e48590dbb3da7b08b1056828838c5f61e6393ba7a0abcc9f662");
        let mut data = plain.clone();
        let mut tag = [0u8; TAG];
        assert!(seal(&key, &nonce, &context, &mut data, &mut tag));
        assert_eq!(data, expected);
        assert_eq!(tag.to_vec(), hex("76fc6ece0f4e1768cddf8853bb2d551b"));
        assert!(open(&key, &nonce, &context, &mut data, &tag));
        assert_eq!(data, plain);
    }

    #[test]
    fn damage_opens_nothing_and_leaves_no_plaintext() {
        let (key, nonce, plain) = ([7u8; 32], [9u8; NONCE], [5u8; 40]);
        let mut sealed = plain;
        let mut tag = [0u8; TAG];
        assert!(seal(&key, &nonce, b"context", &mut sealed, &mut tag));
        for bit in 0..(sealed.len() + TAG) * 8 {
            let (mut data, mut mark) = (sealed, tag);
            if bit / 8 < data.len() { data[bit / 8] ^= 1 << (bit % 8) } else { mark[bit / 8 - data.len()] ^= 1 << (bit % 8) }
            assert!(!open(&key, &nonce, b"context", &mut data, &mark));
            assert_eq!(data, [0u8; 40]);
        }
        assert!(!open(&key, &nonce, b"contexT", &mut sealed.clone(), &tag));
        assert!(!open(&[7u8; 16], &nonce, b"context", &mut sealed.clone(), &tag));
        assert!(!open(&key, &nonce[..8], b"context", &mut sealed.clone(), &tag));
    }

    #[test]
    fn derives_the_published_key() {
        let mut out = [0u8; 42];
        let (key, salt, info) = ([0x0bu8; 22], hex("000102030405060708090a0b0c"), hex("f0f1f2f3f4f5f6f7f8f9"));
        assert!(unsafe { pc_hkdf_sha256(key.as_ptr(), key.len(), salt.as_ptr(), salt.len(), info.as_ptr(), info.len(), out.as_mut_ptr(), out.len()) });
        assert_eq!(out.to_vec(), hex("3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865"));
    }
}
