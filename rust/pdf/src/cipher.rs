mod aes;
mod digest;

use crate::{Dict, File, Object, Reference};
use aes::Blocks;
use digest::{md5, rc4, sha256, sha512};

const PADDING: [u8; 32] = [
    0x28, 0xbf, 0x4e, 0x5e, 0x4e, 0x75, 0x8a, 0x41, 0x64, 0x00, 0x4e, 0x56, 0xff, 0xfa, 0x01, 0x08, 0x2e, 0x2e, 0x00,
    0xb6, 0xd0, 0x68, 0x3e, 0x80, 0x2f, 0x0c, 0xa9, 0xfe, 0x64, 0x53, 0x69, 0x7a,
];

#[derive(Clone, Copy, PartialEq)]
enum Method {
    Identity,
    Rc4,
    Aes128,
    Aes256,
}

pub(crate) struct Cipher {
    pub(crate) keeps_metadata: bool,
    key: Vec<u8>,
    strings: Method,
    streams: Method,
}

impl Cipher {
    pub(crate) fn new<'a>(values: &Dict<'a>, id: &[u8], file: &mut File<'a>) -> Option<Self> {
        if values.get("Filter").and_then(Object::name).unwrap_or("Standard") != "Standard" {
            return None;
        }
        let version = values.get("V")?.integer()?;
        let revision = values.get("R")?.integer()?;
        let owner = values.get("O")?.string()?;
        let user = values.get("U")?.string()?;
        let keeps_metadata = values.get("EncryptMetadata").and_then(Object::flag) == Some(false);
        let (strings, streams, length) = if version >= 4 {
            let filters = file.dictionary(values.get("CF")).unwrap_or_default();
            let mut method = |key: &str| {
                let Some(name) = values.get(key).and_then(Object::name).filter(|&n| n != "Identity") else {
                    return Method::Identity;
                };
                let Some(dict) = file.dictionary(filters.get(name)) else { return Method::Identity };
                match file.name(dict.get("CFM")).as_deref() {
                    Some(b"V2") => Method::Rc4,
                    Some(b"AESV2") => Method::Aes128,
                    Some(b"AESV3") => Method::Aes256,
                    _ => Method::Identity,
                }
            };
            (method("StrF"), method("StmF"), 16)
        } else {
            let length =
                if version == 1 { 5 } else { values.get("Length").and_then(Object::integer).unwrap_or(40) / 8 };
            if !(5..=16).contains(&length) {
                return None;
            }
            (Method::Rc4, Method::Rc4, length as usize)
        };
        let in_the_clear = |key: &str| values.get(key).is_none_or(|filter| filter.name() == Some("Identity"));
        if version >= 4 && in_the_clear("StmF") && in_the_clear("StrF") {
            return Some(Self { keeps_metadata, key: Vec::new(), strings, streams });
        }
        let key = if version == 5 {
            let wrapped = values.get("UE")?.string()?.get(..32)?;
            if user.len() < 48 || hash(&user[32..40], revision)? != user[..32] {
                return None;
            }
            let secret = hash(&user[40..48], revision)?;
            let mut key = wrapped.to_vec();
            Blocks::new(&secret).decrypt(&mut key, [0; 16]);
            key
        } else {
            let rights = values.get("P")?.number()?;
            if owner.len() < 32 || user.len() < 16 || !rights.is_finite() || rights.abs() >= 1e10 {
                return None;
            }
            let bits = (rights as i64 as u32).to_le_bytes();
            let extra = if revision >= 4 && keeps_metadata { &[255; 4][..] } else { &[] };
            let mut digest = md5(&[&PADDING, &owner[..32], &bits, id, extra]);
            if revision >= 3 {
                for _ in 0..50 {
                    digest = md5(&[&digest[..length]])
                }
            }
            let key = digest[..length].to_vec();
            if revision == 2 {
                let mut check = PADDING;
                rc4(&key, &mut check);
                if !user.starts_with(&check) {
                    return None;
                }
            } else {
                let mut check = md5(&[&PADDING, id]);
                for step in 0..20 {
                    let mut round = digest;
                    for x in &mut round {
                        *x ^= step
                    }
                    rc4(&round[..length], &mut check)
                }
                if !user.starts_with(&check) {
                    return None;
                }
            }
            key
        };
        Some(Self { keeps_metadata, key, strings, streams })
    }

    pub(crate) fn decrypt(&self, bytes: &[u8], reference: Reference, string: bool) -> Vec<u8> {
        let method = if string { self.strings } else { self.streams };
        if method == Method::Identity {
            return bytes.to_vec();
        }
        let derived;
        let key = if method == Method::Aes256 {
            &*self.key
        } else {
            let salt: &[u8] = if method == Method::Aes128 { b"sAlT" } else { &[] };
            derived =
                md5(&[&self.key, &reference.number.to_le_bytes()[..3], &reference.generation.to_le_bytes()[..2], salt]);
            &derived[..16.min(self.key.len() + 5)]
        };
        if method == Method::Rc4 {
            let mut result = bytes.to_vec();
            rc4(key, &mut result);
            return result;
        }
        if bytes.len() < 32 {
            return Vec::new();
        }
        let mut vector = [0; 16];
        vector.copy_from_slice(&bytes[..16]);
        let mut plain = bytes[16..bytes.len() / 16 * 16].to_vec();
        Blocks::new(key).decrypt(&mut plain, vector);
        if let Some(&last @ 1..=16) = plain.last() {
            plain.truncate(plain.len() - usize::from(last))
        }
        plain
    }
}

fn hash(salt: &[u8], revision: i64) -> Option<[u8; 32]> {
    let digest = sha256(salt);
    if revision < 6 {
        return Some(digest);
    }
    let mut value = digest.to_vec();
    for round in 0..1024 {
        let mut mixed = value.repeat(64);
        let mut vector = [0; 16];
        vector.copy_from_slice(&value[16..32]);
        Blocks::new(&value[..16]).encrypt(&mut mixed, vector);
        let kind = mixed[..16].iter().map(|&x| usize::from(x)).sum::<usize>() % 3;
        value = match kind {
            0 => sha256(&mixed).to_vec(),
            1 => sha512(&mixed, true)[..48].to_vec(),
            _ => sha512(&mixed, false).to_vec(),
        };
        if round >= 63 && usize::from(*mixed.last()?) <= round - 31 {
            return value[..32].try_into().ok();
        }
    }
    None
}
