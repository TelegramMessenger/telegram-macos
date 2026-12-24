use std::ffi::c_void;
use std::time::{Duration, Instant};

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

    fn finish_into(self, out: &mut [u8; 64]) -> usize {
        match self {
            Hash::Md5(hash) => {
                let digest = hash.finalize();
                out[..digest.len()].copy_from_slice(&digest);
                digest.len()
            }
            Hash::Sha1(hash) => {
                let digest = hash.finalize();
                out[..digest.len()].copy_from_slice(&digest);
                digest.len()
            }
            Hash::Sha256(hash) => {
                let digest = hash.finalize();
                out[..digest.len()].copy_from_slice(&digest);
                digest.len()
            }
            Hash::Sha512(hash) => {
                let digest = hash.finalize();
                out[..digest.len()].copy_from_slice(&digest);
                digest.len()
            }
        }
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn pc_hash_create(kind: i32) -> *mut Hash {
    Hash::new(kind).map_or(std::ptr::null_mut(), |hash| Box::into_raw(Box::new(hash)))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_hash_update(hash: *mut Hash, data: *const u8, length: usize) {
    if hash.is_null() {
        return;
    }
    unsafe { (*hash).update(input(data, length)) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_hash_finish(hash: *mut Hash, out: *mut u8) {
    if hash.is_null() {
        return;
    }
    let mut digest = [0u8; 64];
    let len = unsafe { Box::from_raw(hash) }.finish_into(&mut digest);
    if !out.is_null() {
        unsafe { output(out, len) }.copy_from_slice(&digest[..len]);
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

    fn finish_into(self, out: &mut [u8; 64]) -> usize {
        match self {
            Hmacs::Sha1(mac) => {
                let digest = mac.finalize().into_bytes();
                out[..digest.len()].copy_from_slice(&digest);
                digest.len()
            }
            Hmacs::Sha256(mac) => {
                let digest = mac.finalize().into_bytes();
                out[..digest.len()].copy_from_slice(&digest);
                digest.len()
            }
            Hmacs::Sha512(mac) => {
                let digest = mac.finalize().into_bytes();
                out[..digest.len()].copy_from_slice(&digest);
                digest.len()
            }
        }
    }
}

#[repr(C)]
pub struct HmacContext {
    state: *mut c_void,
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn CCHmacInit(context: *mut HmacContext, algorithm: u32, key: *const u8, length: usize) {
    if context.is_null() {
        return;
    }
    let state = Hmacs::new(algorithm, unsafe { input(key, length) });
    unsafe { (*context).state = state.map_or(std::ptr::null_mut(), |state| Box::into_raw(Box::new(state)).cast()) };
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn CCHmacUpdate(context: *mut HmacContext, data: *const u8, length: usize) {
    if context.is_null() {
        return;
    }
    if let Some(state) = unsafe { (*context).state.cast::<Hmacs>().as_mut() } {
        state.update(unsafe { input(data, length) });
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn CCHmacFinal(context: *mut HmacContext, out: *mut u8) {
    if context.is_null() {
        return;
    }
    let state = unsafe { std::mem::replace(&mut (*context).state, std::ptr::null_mut()) }.cast::<Hmacs>();
    if state.is_null() {
        return;
    }
    let mut digest = [0u8; 64];
    let len = unsafe { Box::from_raw(state) }.finish_into(&mut digest);
    if !out.is_null() {
        unsafe { output(out, len) }.copy_from_slice(&digest[..len]);
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn CCHmac(algorithm: u32, key: *const u8, key_length: usize, data: *const u8, length: usize, out: *mut u8) {
    if out.is_null() {
        return;
    }
    if let Some(mut state) = Hmacs::new(algorithm, unsafe { input(key, key_length) }) {
        state.update(unsafe { input(data, length) });
        let mut digest = [0u8; 64];
        let len = state.finish_into(&mut digest);
        unsafe { output(out, len) }.copy_from_slice(&digest[..len]);
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn CCKeyDerivationPBKDF(algorithm: u32, password: *const u8, password_length: usize, salt: *const u8, salt_length: usize, prf: u32, rounds: u32, out: *mut u8, length: usize) -> i32 {
    if algorithm != 2 || rounds == 0 || length == 0 || out.is_null() {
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

fn sha256_rounds(password: &[u8], salt: &[u8], out: &mut [u8], time: Duration) -> u32 {
    let mut rounds = 10_000u32;
    loop {
        let spent = (0..3)
            .map(|_| {
                let started = Instant::now();
                pbkdf2::pbkdf2_hmac::<Sha256>(password, salt, rounds, out);
                std::hint::black_box(&out);
                started.elapsed()
            })
            .min()
            .unwrap_or_default();
        if spent >= Duration::from_millis(5) || rounds > u32::MAX / 4 {
            return (f64::from(rounds) * time.as_secs_f64() / spent.as_secs_f64()) as u32;
        }
        rounds *= 4;
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn CCCalibratePBKDF(algorithm: u32, password_length: usize, salt_length: usize, prf: u32, length: usize, milliseconds: u32) -> u32 {
    const LIMIT: usize = 1024;
    if algorithm != 2 || prf != 3 || length == 0 || password_length > LIMIT || salt_length > LIMIT || length > LIMIT {
        return 0;
    }
    sha256_rounds(&vec![0; password_length], &vec![0; salt_length], &mut vec![0; length], Duration::from_millis(milliseconds.into())).max(1)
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

    fn encrypt_blocks(&self, blocks: &mut [Block]) {
        match self {
            Aes::Aes128(aes) => aes.encrypt_blocks(blocks),
            Aes::Aes192(aes) => aes.encrypt_blocks(blocks),
            Aes::Aes256(aes) => aes.encrypt_blocks(blocks),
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

#[inline]
fn xor16(target: &mut [u8; 16], other: &[u8; 16]) {
    let mixed = u128::from_ne_bytes(*target) ^ u128::from_ne_bytes(*other);
    *target = mixed.to_ne_bytes();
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
    fn process_ctr(&mut self, src: Option<&[u8]>, dst: &mut [u8]) {
        let Mode::Ctr { stream, used } = &mut self.mode else { return };
        let mut offset = 0usize;
        let total = dst.len();
        if *used < 16 {
            let take = (16 - *used).min(total);
            if let Some(src) = src {
                for index in 0..take {
                    dst[index] = src[index] ^ stream[*used + index];
                }
            } else {
                for index in 0..take {
                    dst[index] ^= stream[*used + index];
                }
            }
            *used += take;
            offset += take;
            if offset == total {
                return;
            }
        }

        let mut counter = u128::from_be_bytes(self.vector);
        let mut blocks = [Block::default(); 32];

        while total - offset >= 512 {
            for block in &mut blocks {
                *block = GenericArray::from(counter.to_be_bytes());
                counter = counter.wrapping_add(1);
            }
            self.aes.encrypt_blocks(&mut blocks);
            if let Some(src) = src {
                for (lane, block) in blocks.iter().enumerate() {
                    let pos = offset + lane * 16;
                    let src_word = u128::from_ne_bytes(src[pos..pos + 16].try_into().unwrap());
                    let key_word = u128::from_ne_bytes(block.as_slice().try_into().unwrap());
                    dst[pos..pos + 16].copy_from_slice(&(src_word ^ key_word).to_ne_bytes());
                }
            } else {
                for (lane, block) in blocks.iter().enumerate() {
                    let pos = offset + lane * 16;
                    let dst_word = u128::from_ne_bytes(dst[pos..pos + 16].try_into().unwrap());
                    let key_word = u128::from_ne_bytes(block.as_slice().try_into().unwrap());
                    dst[pos..pos + 16].copy_from_slice(&(dst_word ^ key_word).to_ne_bytes());
                }
            }
            offset += 512;
        }

        let rem_blocks = (total - offset) / 16;
        if rem_blocks > 0 {
            for block in &mut blocks[..rem_blocks] {
                *block = GenericArray::from(counter.to_be_bytes());
                counter = counter.wrapping_add(1);
            }
            self.aes.encrypt_blocks(&mut blocks[..rem_blocks]);
            if let Some(src) = src {
                for (lane, block) in blocks[..rem_blocks].iter().enumerate() {
                    let pos = offset + lane * 16;
                    let src_word = u128::from_ne_bytes(src[pos..pos + 16].try_into().unwrap());
                    let key_word = u128::from_ne_bytes(block.as_slice().try_into().unwrap());
                    dst[pos..pos + 16].copy_from_slice(&(src_word ^ key_word).to_ne_bytes());
                }
            } else {
                for (lane, block) in blocks[..rem_blocks].iter().enumerate() {
                    let pos = offset + lane * 16;
                    let dst_word = u128::from_ne_bytes(dst[pos..pos + 16].try_into().unwrap());
                    let key_word = u128::from_ne_bytes(block.as_slice().try_into().unwrap());
                    dst[pos..pos + 16].copy_from_slice(&(dst_word ^ key_word).to_ne_bytes());
                }
            }
            offset += rem_blocks * 16;
        }

        let tail = total - offset;
        if tail > 0 {
            *stream = counter.to_be_bytes();
            counter = counter.wrapping_add(1);
            self.aes.encrypt(stream);
            if let Some(src) = src {
                for index in 0..tail {
                    dst[offset + index] = src[offset + index] ^ stream[index];
                }
            } else {
                for index in 0..tail {
                    dst[offset + index] ^= stream[index];
                }
            }
            *used = tail;
        }
        self.vector = counter.to_be_bytes();
    }

    fn process_blocks(&mut self, src: Option<&[u8]>, dst: &mut [u8]) {
        let chained = matches!(self.mode, Mode::Cbc);
        if self.encrypt && chained {
            let mut iv = self.vector;
            for offset in (0..dst.len()).step_by(16) {
                let mut block: [u8; 16] = match src {
                    Some(src) => src[offset..offset + 16].try_into().unwrap(),
                    None => dst[offset..offset + 16].try_into().unwrap(),
                };
                xor16(&mut block, &iv);
                self.aes.encrypt(&mut block);
                iv = block;
                dst[offset..offset + 16].copy_from_slice(&block);
            }
            self.vector = iv;
            return;
        }

        let mut blocks = [Block::default(); 32];
        let mut saved = [[0u8; 16]; 32];
        let mut offset = 0usize;
        while offset < dst.len() {
            let count = ((dst.len() - offset) / 16).min(32);
            for lane in 0..count {
                let pos = offset + lane * 16;
                let chunk: [u8; 16] = match src {
                    Some(src) => src[pos..pos + 16].try_into().unwrap(),
                    None => dst[pos..pos + 16].try_into().unwrap(),
                };
                if chained {
                    saved[lane] = chunk;
                }
                blocks[lane] = GenericArray::from(chunk);
            }
            if self.encrypt {
                self.aes.encrypt_blocks(&mut blocks[..count]);
            } else {
                self.aes.decrypt_blocks(&mut blocks[..count]);
            }
            if chained {
                let mut prev = self.vector;
                for lane in 0..count {
                    let pos = offset + lane * 16;
                    let mut plain: [u8; 16] = blocks[lane].as_slice().try_into().unwrap();
                    xor16(&mut plain, &prev);
                    prev = saved[lane];
                    dst[pos..pos + 16].copy_from_slice(&plain);
                }
                self.vector = prev;
            } else {
                for lane in 0..count {
                    let pos = offset + lane * 16;
                    dst[pos..pos + 16].copy_from_slice(blocks[lane].as_slice());
                }
            }
            offset += count * 16;
        }
    }

    unsafe fn process(&mut self, data: *const u8, out: *mut u8, length: usize) {
        if length == 0 {
            return;
        }
        let is_ctr = matches!(self.mode, Mode::Ctr { .. });
        if data == out.cast_const() {
            let buf = unsafe { output(out, length) };
            if is_ctr {
                self.process_ctr(None, buf);
            } else {
                self.process_blocks(None, buf);
            }
        } else {
            let (src, dst) = unsafe { (input(data, length), output(out, length)) };
            if is_ctr {
                self.process_ctr(Some(src), dst);
            } else {
                self.process_blocks(Some(src), dst);
            }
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
    let mut cipher_iv: [u8; 16] = iv[..16].try_into().unwrap();
    let mut plain_iv: [u8; 16] = iv[16..32].try_into().unwrap();
    if encrypt {
        for chunk in data.chunks_exact_mut(16) {
            let source: [u8; 16] = chunk.try_into().unwrap();
            let mut block = source;
            xor16(&mut block, &cipher_iv);
            aes.encrypt(&mut block);
            xor16(&mut block, &plain_iv);
            cipher_iv = block;
            plain_iv = source;
            chunk.copy_from_slice(&block);
        }
    } else {
        for chunk in data.chunks_exact_mut(16) {
            let source: [u8; 16] = chunk.try_into().unwrap();
            let mut block = source;
            xor16(&mut block, &plain_iv);
            aes.decrypt(&mut block);
            xor16(&mut block, &cipher_iv);
            plain_iv = block;
            cipher_iv = source;
            chunk.copy_from_slice(&block);
        }
    }
    iv[..16].copy_from_slice(&cipher_iv);
    iv[16..32].copy_from_slice(&plain_iv);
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

    fn ctr_reference(aes: &Aes, vector: &mut [u8; 16], stream: &mut [u8; 16], used: &mut usize, src: &[u8], dst: &mut [u8]) {
        for index in 0..src.len() {
            if *used == 16 {
                *stream = *vector;
                aes.encrypt(stream);
                for byte in vector.iter_mut().rev() {
                    *byte = byte.wrapping_add(1);
                    if *byte != 0 {
                        break;
                    }
                }
                *used = 0;
            }
            dst[index] = src[index] ^ stream[*used];
            *used += 1;
        }
    }

    fn blocks_reference(aes: &Aes, encrypt: bool, chained: bool, vector: &mut [u8; 16], src: &[u8], dst: &mut [u8]) {
        for offset in (0..src.len()).step_by(16) {
            let source: [u8; 16] = src[offset..offset + 16].try_into().unwrap();
            let mut block = source;
            if encrypt {
                if chained {
                    for (a, b) in block.iter_mut().zip(vector.iter()) {
                        *a ^= b;
                    }
                }
                aes.encrypt(&mut block);
                if chained {
                    *vector = block;
                }
            } else {
                aes.decrypt(&mut block);
                if chained {
                    for (a, b) in block.iter_mut().zip(vector.iter()) {
                        *a ^= b;
                    }
                    *vector = source;
                }
            }
            dst[offset..offset + 16].copy_from_slice(&block);
        }
    }

    #[test]
    fn multiblock_ctr_cbc_ecb_match_reference_and_in_place() {
        for &key_len in &[16usize, 24, 32] {
            let key: Vec<u8> = (0..key_len).map(|i| (i * 19 + 3) as u8).collect();
            let iv: [u8; 16] = core::array::from_fn(|i| 0xf0u8.wrapping_add(i as u8));
            let input: Vec<u8> = (0..4113).map(|i| ((i * 37 + 11) & 0xff) as u8).collect();

            let aes = Aes::new(&key).unwrap();
            let (mut ref_vec, mut ref_stream, mut ref_used) = (iv, [0u8; 16], 16usize);
            let mut want_ctr = vec![0u8; input.len()];
            ctr_reference(&aes, &mut ref_vec, &mut ref_stream, &mut ref_used, &input, &mut want_ctr);

            let mut out_ctr = vec![0u8; input.len()];
            let mut in_place_ctr = input.clone();
            unsafe {
                let mut c1 = std::ptr::null_mut();
                let mut c2 = std::ptr::null_mut();
                assert_eq!(CCCryptorCreateWithMode(0, 4, 0, 0, iv.as_ptr(), key.as_ptr(), key_len, std::ptr::null(), 0, 0, 0, &mut c1), 0);
                assert_eq!(CCCryptorCreateWithMode(0, 4, 0, 0, iv.as_ptr(), key.as_ptr(), key_len, std::ptr::null(), 0, 0, 0, &mut c2), 0);
                let mut pos = 0usize;
                for &step in &[3usize, 13, 17, 129, 255, 513, 1024, input.len()] {
                    let take = step.min(input.len() - pos);
                    if take == 0 {
                        break;
                    }
                    let mut moved = 0;
                    assert_eq!(CCCryptorUpdate(c1, input[pos..].as_ptr(), take, out_ctr[pos..].as_mut_ptr(), take, &mut moved), 0);
                    assert_eq!(CCCryptorUpdate(c2, in_place_ctr[pos..].as_ptr(), take, in_place_ctr[pos..].as_mut_ptr(), take, &mut moved), 0);
                    pos += take;
                }
                CCCryptorRelease(c1);
                CCCryptorRelease(c2);
            }
            assert_eq!(out_ctr, want_ctr);
            assert_eq!(in_place_ctr, want_ctr);

            let aligned = &input[..4096];
            for &(mode, chained) in &[(1u32, false), (2u32, true)] {
                for &encrypt in &[true, false] {
                    let mut v_ref = iv;
                    let mut want = vec![0u8; aligned.len()];
                    blocks_reference(&aes, encrypt, chained, &mut v_ref, aligned, &mut want);
                    let mut got = vec![0u8; aligned.len()];
                    let mut inplace = aligned.to_vec();
                    unsafe {
                        let op = (!encrypt) as u32;
                        assert!(one_shot(op, mode, key.as_ptr(), key_len, iv.as_ptr(), aligned.as_ptr(), got.as_mut_ptr(), aligned.len()));
                        assert!(one_shot(op, mode, key.as_ptr(), key_len, iv.as_ptr(), inplace.as_ptr(), inplace.as_mut_ptr(), inplace.len()));
                    }
                    assert_eq!(got, want, "key_len={key_len} mode={mode} encrypt={encrypt}");
                    assert_eq!(inplace, want, "in-place key_len={key_len} mode={mode} encrypt={encrypt}");
                }
            }
        }
    }

    #[test]
    fn stack_digests_and_hmacs_match_crates() {
        let msg = b"telegram portable client native crypto digest verification";
        let key = b"super-secret-hmac-key";
        for &(kind, expected_len) in &[(0i32, 16usize), (1, 20), (2, 32), (3, 64)] {
            let mut out = vec![0u8; expected_len];
            unsafe {
                let h = pc_hash_create(kind);
                pc_hash_update(h, msg.as_ptr(), msg.len());
                pc_hash_finish(h, out.as_mut_ptr());
            }
            match kind {
                0 => assert_eq!(out, Md5::digest(msg).as_slice()),
                1 => assert_eq!(out, Sha1::digest(msg).as_slice()),
                2 => assert_eq!(out, Sha256::digest(msg).as_slice()),
                3 => assert_eq!(out, Sha512::digest(msg).as_slice()),
                _ => unreachable!(),
            }
        }
        for &(alg, expected_len) in &[(0u32, 20usize), (2, 32), (4, 64)] {
            let (mut one, mut streamed) = (vec![0u8; expected_len], vec![0u8; expected_len]);
            unsafe {
                CCHmac(alg, key.as_ptr(), key.len(), msg.as_ptr(), msg.len(), one.as_mut_ptr());
                let mut ctx = HmacContext { state: std::ptr::null_mut() };
                CCHmacInit(&mut ctx, alg, key.as_ptr(), key.len());
                CCHmacUpdate(&mut ctx, msg.as_ptr(), 17);
                CCHmacUpdate(&mut ctx, msg[17..].as_ptr(), msg.len() - 17);
                CCHmacFinal(&mut ctx, streamed.as_mut_ptr());
                pc_hash_update(std::ptr::null_mut(), msg.as_ptr(), msg.len());
                pc_hash_finish(std::ptr::null_mut(), std::ptr::null_mut());
                CCHmacInit(std::ptr::null_mut(), alg, key.as_ptr(), key.len());
                CCHmacUpdate(std::ptr::null_mut(), msg.as_ptr(), msg.len());
                CCHmacFinal(std::ptr::null_mut(), std::ptr::null_mut());
                CCHmac(alg, key.as_ptr(), key.len(), msg.as_ptr(), msg.len(), std::ptr::null_mut());
                assert_eq!(CCKeyDerivationPBKDF(2, key.as_ptr(), key.len(), msg.as_ptr(), msg.len(), 3, 1, std::ptr::null_mut(), 32), PARAM_ERROR);
            }
            assert_eq!(one, streamed);
        }
    }
}
