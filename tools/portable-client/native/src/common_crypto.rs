use std::ffi::c_void;

use aes::Block;
use aes::cipher::{BlockDecrypt, BlockEncrypt, KeyInit, generic_array::GenericArray};
use hmac::{Hmac, Mac};
use md5::Md5;
use sha1::Sha1;
use sha2::{Digest, Sha256, Sha512};

use crate::memory::{input, output};

#[cfg(all(target_arch = "aarch64", any(target_os = "linux", target_os = "macos"), not(any(aes_armv8, doc, doctest))))]
compile_error!("AES would run in software: build inside the tree, where .cargo/config.toml sets --cfg aes_armv8, and add that flag to your own Rust flags if you set any");

const SUCCESS: i32 = 0;
const PARAM_ERROR: i32 = -4300;
const BUFFER_TOO_SMALL: i32 = -4301;
const ALIGNMENT_ERROR: i32 = -4303;
const UNIMPLEMENTED: i32 = -4305;

pub enum Hash {
    Md5(Md5),
    Sha1(Sha1),
    Sha256(Sha256),
    Sha512(Sha512),
}

impl Hash {
    fn new(kind: i32) -> Option<Hash> {
        Some(match kind {
            0 => Hash::Md5(Md5::new()),
            1 => Hash::Sha1(Sha1::new()),
            2 => Hash::Sha256(Sha256::new()),
            3 => Hash::Sha512(Sha512::new()),
            _ => return None,
        })
    }

    fn update(&mut self, data: &[u8]) {
        match self {
            Hash::Md5(hash) => hash.update(data),
            Hash::Sha1(hash) => hash.update(data),
            Hash::Sha256(hash) => hash.update(data),
            Hash::Sha512(hash) => hash.update(data),
        }
    }

    fn finish(self) -> Vec<u8> {
        match self {
            Hash::Md5(hash) => hash.finalize().to_vec(),
            Hash::Sha1(hash) => hash.finalize().to_vec(),
            Hash::Sha256(hash) => hash.finalize().to_vec(),
            Hash::Sha512(hash) => hash.finalize().to_vec(),
        }
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn pc_hash_create(kind: i32) -> *mut Hash {
    Hash::new(kind).map_or(std::ptr::null_mut(), |hash| Box::into_raw(Box::new(hash)))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_hash_update(hash: *mut Hash, data: *const u8, length: usize) {
    unsafe { (*hash).update(input(data, length)) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_hash_finish(hash: *mut Hash, out: *mut u8) {
    let digest = unsafe { Box::from_raw(hash) }.finish();
    if !out.is_null() {
        unsafe { output(out, digest.len()) }.copy_from_slice(&digest);
    }
}

enum Hmacs {
    Sha1(Hmac<Sha1>),
    Sha256(Hmac<Sha256>),
    Sha512(Hmac<Sha512>),
}

impl Hmacs {
    fn new(algorithm: u32, key: &[u8]) -> Option<Hmacs> {
        Some(match algorithm {
            0 => Hmacs::Sha1(Mac::new_from_slice(key).ok()?),
            2 => Hmacs::Sha256(Mac::new_from_slice(key).ok()?),
            4 => Hmacs::Sha512(Mac::new_from_slice(key).ok()?),
            _ => return None,
        })
    }

    fn update(&mut self, data: &[u8]) {
        match self {
            Hmacs::Sha1(mac) => mac.update(data),
            Hmacs::Sha256(mac) => mac.update(data),
            Hmacs::Sha512(mac) => mac.update(data),
        }
    }

    fn finish(self) -> Vec<u8> {
        match self {
            Hmacs::Sha1(mac) => mac.finalize().into_bytes().to_vec(),
            Hmacs::Sha256(mac) => mac.finalize().into_bytes().to_vec(),
            Hmacs::Sha512(mac) => mac.finalize().into_bytes().to_vec(),
        }
    }
}

#[repr(C)]
pub struct HmacContext {
    state: *mut c_void,
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn CCHmacInit(context: *mut HmacContext, algorithm: u32, key: *const u8, length: usize) {
    let state = Hmacs::new(algorithm, unsafe { input(key, length) });
    unsafe { (*context).state = state.map_or(std::ptr::null_mut(), |state| Box::into_raw(Box::new(state)).cast()) };
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn CCHmacUpdate(context: *mut HmacContext, data: *const u8, length: usize) {
    if let Some(state) = unsafe { (*context).state.cast::<Hmacs>().as_mut() } {
        state.update(unsafe { input(data, length) });
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn CCHmacFinal(context: *mut HmacContext, out: *mut u8) {
    let state = unsafe { std::mem::replace(&mut (*context).state, std::ptr::null_mut()) }.cast::<Hmacs>();
    if state.is_null() {
        return;
    }
    let digest = unsafe { Box::from_raw(state) }.finish();
    unsafe { output(out, digest.len()) }.copy_from_slice(&digest);
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn CCHmac(algorithm: u32, key: *const u8, key_length: usize, data: *const u8, length: usize, out: *mut u8) {
    if let Some(mut state) = Hmacs::new(algorithm, unsafe { input(key, key_length) }) {
        state.update(unsafe { input(data, length) });
        let digest = state.finish();
        unsafe { output(out, digest.len()) }.copy_from_slice(&digest);
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn CCKeyDerivationPBKDF(algorithm: u32, password: *const u8, password_length: usize, salt: *const u8, salt_length: usize, prf: u32, rounds: u32, out: *mut u8, length: usize) -> i32 {
    if algorithm != 2 || rounds == 0 || length == 0 {
        return PARAM_ERROR;
    }
    let (password, salt, out) = unsafe { (input(password, password_length), input(salt, salt_length), output(out, length)) };
    match prf {
        1 => pbkdf2::pbkdf2_hmac::<Sha1>(password, salt, rounds, out),
        3 => pbkdf2::pbkdf2_hmac::<Sha256>(password, salt, rounds, out),
        5 => pbkdf2::pbkdf2_hmac::<Sha512>(password, salt, rounds, out),
        _ => return PARAM_ERROR,
    }
    SUCCESS
}

enum Aes {
    Aes128(aes::Aes128),
    Aes192(aes::Aes192),
    Aes256(aes::Aes256),
}

impl Aes {
    fn new(key: &[u8]) -> Option<Aes> {
        Some(match key.len() {
            16 => Aes::Aes128(aes::Aes128::new_from_slice(key).ok()?),
            24 => Aes::Aes192(aes::Aes192::new_from_slice(key).ok()?),
            32 => Aes::Aes256(aes::Aes256::new_from_slice(key).ok()?),
            _ => return None,
        })
    }

    fn encrypt(&self, block: &mut [u8; 16]) {
        let block = GenericArray::from_mut_slice(block);
        match self {
            Aes::Aes128(aes) => aes.encrypt_block(block),
            Aes::Aes192(aes) => aes.encrypt_block(block),
            Aes::Aes256(aes) => aes.encrypt_block(block),
        }
    }

    fn decrypt(&self, block: &mut [u8; 16]) {
        let block = GenericArray::from_mut_slice(block);
        match self {
            Aes::Aes128(aes) => aes.decrypt_block(block),
            Aes::Aes192(aes) => aes.decrypt_block(block),
            Aes::Aes256(aes) => aes.decrypt_block(block),
        }
    }

    fn decrypt_blocks(&self, blocks: &mut [Block]) {
        match self {
            Aes::Aes128(aes) => aes.decrypt_blocks(blocks),
            Aes::Aes192(aes) => aes.decrypt_blocks(blocks),
            Aes::Aes256(aes) => aes.decrypt_blocks(blocks),
        }
    }
}

fn xor(target: &mut [u8], other: &[u8]) {
    for (value, mask) in target.iter_mut().zip(other) {
        *value ^= mask;
    }
}

enum Mode {
    Ecb,
    Cbc,
    Ctr { stream: [u8; 16], used: usize },
}

pub struct Cryptor {
    aes: Aes,
    encrypt: bool,
    mode: Mode,
    vector: [u8; 16],
}

impl Cryptor {
    unsafe fn process(&mut self, data: *const u8, out: *mut u8, length: usize) {
        if let Mode::Ctr { stream, used } = &mut self.mode {
            for index in 0..length {
                if *used == 16 {
                    *stream = self.vector;
                    self.aes.encrypt(stream);
                    for byte in self.vector.iter_mut().rev() {
                        *byte = byte.wrapping_add(1);
                        if *byte != 0 {
                            break;
                        }
                    }
                    *used = 0;
                }
                unsafe { *out.add(index) = *data.add(index) ^ stream[*used] };
                *used += 1;
            }
            return;
        }
        if matches!(self.mode, Mode::Cbc) && !self.encrypt {
            return unsafe { self.open_chained(data, out, length) };
        }
        for offset in (0..length).step_by(16) {
            let mut block: [u8; 16] = unsafe { std::ptr::read_unaligned(data.add(offset).cast()) };
            let chained = matches!(self.mode, Mode::Cbc);
            if self.encrypt {
                if chained {
                    xor(&mut block, &self.vector);
                }
                self.aes.encrypt(&mut block);
                if chained {
                    self.vector = block;
                }
            } else {
                self.aes.decrypt(&mut block);
            }
            unsafe { std::ptr::write_unaligned(out.add(offset).cast(), block) };
        }
    }

    unsafe fn open_chained(&mut self, data: *const u8, out: *mut u8, length: usize) {
        let mut sealed = [Block::default(); 32];
        for offset in (0..length).step_by(size_of_val(&sealed)) {
            let size = size_of_val(&sealed).min(length - offset);
            unsafe { std::ptr::copy_nonoverlapping(data.add(offset), sealed.as_mut_ptr().cast(), size) };
            let mut opened = sealed;
            let opened = &mut opened[..size / 16];
            self.aes.decrypt_blocks(opened);
            xor(&mut opened[0], &self.vector);
            for (block, previous) in opened[1..].iter_mut().zip(&sealed) {
                xor(block, previous);
            }
            self.vector = sealed[size / 16 - 1].into();
            unsafe { std::ptr::copy_nonoverlapping(opened.as_ptr().cast(), out.add(offset), size) };
        }
    }
}

unsafe fn make_cryptor(operation: u32, mode: u32, algorithm: u32, padding: u32, key: *const u8, key_length: usize, iv: *const u8) -> Result<Cryptor, i32> {
    if operation > 1 || algorithm != 0 {
        return Err(PARAM_ERROR);
    }
    if padding != 0 {
        return Err(UNIMPLEMENTED);
    }
    let mode = match mode {
        1 => Mode::Ecb,
        2 => Mode::Cbc,
        4 => Mode::Ctr { stream: [0; 16], used: 16 },
        _ => return Err(UNIMPLEMENTED),
    };
    let aes = Aes::new(unsafe { input(key, key_length) }).ok_or(PARAM_ERROR)?;
    let mut vector = [0u8; 16];
    if !iv.is_null() {
        vector.copy_from_slice(unsafe { input(iv, 16) });
    }
    Ok(Cryptor { aes, encrypt: operation == 0, mode, vector })
}

unsafe fn store(result: Result<Cryptor, i32>, out: *mut *mut Cryptor) -> i32 {
    match result {
        Ok(cryptor) => {
            unsafe { *out = Box::into_raw(Box::new(cryptor)) };
            SUCCESS
        }
        Err(status) => status,
    }
}

fn legacy_mode(options: u32) -> u32 {
    if options & 2 != 0 { 1 } else { 2 }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn CCCryptorCreate(operation: u32, algorithm: u32, options: u32, key: *const u8, key_length: usize, iv: *const u8, out: *mut *mut Cryptor) -> i32 {
    unsafe { store(make_cryptor(operation, legacy_mode(options), algorithm, options & 1, key, key_length, iv), out) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn CCCryptorCreateWithMode(operation: u32, mode: u32, algorithm: u32, padding: u32, iv: *const u8, key: *const u8, key_length: usize, _tweak: *const u8, _tweak_length: usize, _rounds: i32, _options: u32, out: *mut *mut Cryptor) -> i32 {
    unsafe { store(make_cryptor(operation, mode, algorithm, padding, key, key_length, iv), out) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn CCCryptorUpdate(cryptor: *mut Cryptor, data: *const u8, length: usize, out: *mut u8, available: usize, moved: *mut usize) -> i32 {
    let Some(cryptor) = (unsafe { cryptor.as_mut() }) else { return PARAM_ERROR };
    if available < length {
        return BUFFER_TOO_SMALL;
    }
    if !matches!(cryptor.mode, Mode::Ctr { .. }) && length % 16 != 0 {
        return ALIGNMENT_ERROR;
    }
    unsafe {
        cryptor.process(data, out, length);
        if !moved.is_null() {
            *moved = length;
        }
    }
    SUCCESS
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn CCCryptorFinal(_cryptor: *mut Cryptor, _out: *mut u8, _available: usize, moved: *mut usize) -> i32 {
    if !moved.is_null() {
        unsafe { *moved = 0 };
    }
    SUCCESS
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn CCCryptorRelease(cryptor: *mut Cryptor) -> i32 {
    if !cryptor.is_null() {
        drop(unsafe { Box::from_raw(cryptor) });
    }
    SUCCESS
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_aes_ige(encrypt: bool, key: *const u8, key_length: usize, iv: *mut u8, data: *mut u8, length: usize) -> bool {
    let Some(aes) = Aes::new(unsafe { input(key, key_length) }) else { return false };
    if length % 16 != 0 {
        return false;
    }
    let (iv, data) = unsafe { (output(iv, 32), output(data, length)) };
    let (first, second) = iv.split_at_mut(16);
    let (cipher_iv, plain_iv) = (first, second);
    for chunk in data.chunks_exact_mut(16) {
        let mut source = [0u8; 16];
        source.copy_from_slice(chunk);
        let mut block = source;
        if encrypt {
            xor(&mut block, cipher_iv);
            aes.encrypt(&mut block);
            xor(&mut block, plain_iv);
            cipher_iv.copy_from_slice(&block);
            plain_iv.copy_from_slice(&source);
        } else {
            xor(&mut block, plain_iv);
            aes.decrypt(&mut block);
            xor(&mut block, cipher_iv);
            plain_iv.copy_from_slice(&block);
            cipher_iv.copy_from_slice(&source);
        }
        chunk.copy_from_slice(&block);
    }
    true
}

unsafe fn one_shot(operation: u32, mode: u32, key: *const u8, key_length: usize, iv: *const u8, data: *const u8, out: *mut u8, length: usize) -> bool {
    match unsafe { make_cryptor(operation, mode, 0, 0, key, key_length, iv) } {
        Ok(mut cryptor) => {
            unsafe { cryptor.process(data, out, length) };
            true
        }
        Err(_) => false,
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_aes_cbc(encrypt: bool, key: *const u8, key_length: usize, iv: *const u8, data: *const u8, out: *mut u8, length: usize) -> bool {
    length % 16 == 0 && unsafe { one_shot(!encrypt as u32, 2, key, key_length, iv, data, out, length) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_aes_ctr(key: *const u8, key_length: usize, iv: *const u8, data: *const u8, out: *mut u8, length: usize) -> bool {
    unsafe { one_shot(0, 4, key, key_length, iv, data, out, length) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_pbkdf2_sha512(password: *const u8, password_length: usize, salt: *const u8, salt_length: usize, rounds: u32, out: *mut u8, length: usize) -> bool {
    unsafe { CCKeyDerivationPBKDF(2, password, password_length, salt, salt_length, 5, rounds, out, length) == SUCCESS }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_random(out: *mut u8, length: usize) -> bool {
    getrandom::fill(unsafe { output(out, length) }).is_ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bytes(text: &str) -> Vec<u8> {
        (0..text.len()).step_by(2).map(|index| u8::from_str_radix(&text[index..index + 2], 16).unwrap()).collect()
    }

    const KEY: &str = "603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4";
    const PLAIN: &str = "6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e51";

    #[test]
    fn cbc_matches_nist() {
        let plain = bytes(PLAIN);
        let iv: Vec<u8> = (0..16).collect();
        for (key, expected) in [
            ("2b7e151628aed2a6abf7158809cf4f3c", "7649abac8119b246cee98e9b12e9197d5086cb9b507219ee95db113a917678b2"),
            ("8e73b0f7da0e6452c810f32b809079e562f8ead2522c6b7b", "4f021db243bc633d7178183a9fa071e8b4d9ada9ad7dedf4e5e738763f69145a"),
            (KEY, "f58c4c04d6e5f1ba779eabfb5f7bfbd69cfc4e967edb808d679f777bc6702c7d"),
        ] {
            let key = bytes(key);
            let (mut sealed, mut opened) = ([0u8; 32], [0u8; 32]);
            unsafe {
                assert!(pc_aes_cbc(true, key.as_ptr(), key.len(), iv.as_ptr(), plain.as_ptr(), sealed.as_mut_ptr(), 32));
                assert!(pc_aes_cbc(false, key.as_ptr(), key.len(), iv.as_ptr(), sealed.as_ptr(), opened.as_mut_ptr(), 32));
            }
            assert_eq!(sealed.to_vec(), bytes(expected));
            assert_eq!(opened.to_vec(), plain);
        }
    }

    #[test]
    fn ecb_matches_nist() {
        let key = bytes(KEY);
        let mut data = bytes(PLAIN);
        for (operation, expected) in [(0, "f3eed1bdb5d2a03c064b5a7e3db181f8591ccb10d410ed26dc5ba74a31362870"), (1, PLAIN)] {
            let place = data.as_mut_ptr();
            assert!(unsafe { one_shot(operation, 1, key.as_ptr(), 32, std::ptr::null(), place, place, 32) });
            assert_eq!(data, bytes(expected));
        }
    }

    #[test]
    fn page_matches_openssl_and_opens_in_place_in_any_steps() {
        let (key, iv) = (bytes(KEY), (0..16).collect::<Vec<u8>>());
        let page: Vec<u8> = (0..4096).map(|index| (index * 7 + index / 256) as u8).collect();
        let mut sealed = vec![0u8; 4096];
        assert!(unsafe { pc_aes_cbc(true, key.as_ptr(), 32, iv.as_ptr(), page.as_ptr(), sealed.as_mut_ptr(), 4096) });
        assert_eq!(Sha256::digest(&sealed).to_vec(), bytes("8e403e7a3a640e64dbba89637f2ba43b430b0f76cbeb700bff9a9e0c69704dcb"));
        for step in [16, 32, 496, 512, 528, 1040, 4096] {
            let (mut opened, mut apart) = (sealed.clone(), vec![0u8; 4096]);
            unsafe {
                let (mut cryptor, mut other) = (std::ptr::null_mut(), std::ptr::null_mut());
                assert_eq!(CCCryptorCreate(1, 0, 0, key.as_ptr(), 32, iv.as_ptr(), &mut cryptor), 0);
                assert_eq!(CCCryptorCreate(1, 0, 0, key.as_ptr(), 32, iv.as_ptr(), &mut other), 0);
                for start in (0..4096).step_by(step) {
                    let size = step.min(4096 - start);
                    let place = opened[start..].as_mut_ptr();
                    assert_eq!(CCCryptorUpdate(cryptor, place, 0, place, 0, std::ptr::null_mut()), 0);
                    assert_eq!(CCCryptorUpdate(cryptor, place, size, place, size, std::ptr::null_mut()), 0);
                    assert_eq!(CCCryptorUpdate(other, sealed[start..].as_ptr(), size, apart[start..].as_mut_ptr(), size, std::ptr::null_mut()), 0);
                }
                assert_eq!(CCCryptorUpdate(cryptor, sealed.as_ptr(), 15, opened.as_mut_ptr(), 15, std::ptr::null_mut()), ALIGNMENT_ERROR);
                assert_eq!(CCCryptorUpdate(cryptor, sealed.as_ptr(), 32, opened.as_mut_ptr(), 16, std::ptr::null_mut()), BUFFER_TOO_SMALL);
                CCCryptorRelease(cryptor);
                CCCryptorRelease(other);
            }
            assert_eq!((&opened, &apart), (&page, &page), "{step}");
        }
    }

    #[test]
    fn ctr_matches_nist_in_uneven_steps() {
        let (key, plain) = (bytes(KEY), bytes(PLAIN));
        let iv = bytes("f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff");
        let mut sealed = [0u8; 32];
        unsafe {
            let mut cryptor = std::ptr::null_mut();
            assert_eq!(CCCryptorCreateWithMode(0, 4, 0, 0, iv.as_ptr(), key.as_ptr(), 32, std::ptr::null(), 0, 0, 2, &mut cryptor), 0);
            for (start, end) in [(0, 5), (5, 17), (17, 32)] {
                let mut moved = 0;
                assert_eq!(CCCryptorUpdate(cryptor, plain[start..].as_ptr(), end - start, sealed[start..].as_mut_ptr(), end - start, &mut moved), 0);
                assert_eq!(moved, end - start);
            }
            CCCryptorRelease(cryptor);
        }
        assert_eq!(sealed.to_vec(), bytes("601ec313775789a5b7a7f504bbf3d228f443e3ca4d62b59aca84e990cacaf5c5"));
    }

    #[test]
    fn ige_round_trips_and_carries_its_vector() {
        let key = bytes(KEY);
        let mut data: Vec<u8> = (0..64).collect();
        let whole_iv: Vec<u8> = (100..132).collect();
        let (mut iv, mut split_iv, mut split) = (whole_iv.clone(), whole_iv.clone(), data.clone());
        unsafe {
            assert!(pc_aes_ige(true, key.as_ptr(), 32, iv.as_mut_ptr(), data.as_mut_ptr(), 64));
            assert!(pc_aes_ige(true, key.as_ptr(), 32, split_iv.as_mut_ptr(), split.as_mut_ptr(), 32));
            assert!(pc_aes_ige(true, key.as_ptr(), 32, split_iv.as_mut_ptr(), split[32..].as_mut_ptr(), 32));
        }
        assert_eq!((&data, &iv), (&split, &split_iv));
        let mut iv = whole_iv.clone();
        assert!(unsafe { pc_aes_ige(false, key.as_ptr(), 32, iv.as_mut_ptr(), data.as_mut_ptr(), 64) });
        assert_eq!(data, (0..64).collect::<Vec<u8>>());
    }

    #[test]
    fn ige_matches_openssl() {
        let key: Vec<u8> = (0..16).collect();
        let mut iv: Vec<u8> = (0..32).collect();
        let mut data = vec![0u8; 32];
        assert!(unsafe { pc_aes_ige(true, key.as_ptr(), 16, iv.as_mut_ptr(), data.as_mut_ptr(), 32) });
        assert_eq!(data, bytes("1a8519a6557be652e9da8e43da4ef4453cf456b4ca488aa383c79c98b34797cb"));
    }

    #[test]
    fn derives_keys() {
        let mut out = [0u8; 20];
        assert_eq!(unsafe { CCKeyDerivationPBKDF(2, b"password".as_ptr(), 8, b"salt".as_ptr(), 4, 1, 2, out.as_mut_ptr(), 20) }, 0);
        assert_eq!(out.to_vec(), bytes("ea6c014dc72d6f8ccd1ed92ace1d41f0d8de8957"));
    }
}
