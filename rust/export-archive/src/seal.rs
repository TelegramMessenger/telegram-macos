use crate::sha256::{Digest, Mac};
use telegram_digests::Aes256;
use telegram_digests::wipe;

pub const SALT: usize = 16;
pub const EXPORT_ID: usize = 16;
pub const FILE_ID: usize = 8;
pub const NONCE: usize = 8;
pub const TAG: usize = 32;
pub const OVERHEAD: u64 = 16 + TAG as u64;
pub const HEADER: usize = MAGIC.len() + EXPORT_ID + FILE_ID + 5;

const MAGIC: [u8; 4] = *b"TGX1";

pub struct Keys {
    pub cipher: Aes256,
    pub mac: Mac,
}

impl Keys {
    pub fn derive(password: &str, salt: &[u8], iterations: u32) -> Option<Self> {
        if password.is_empty() || salt.is_empty() || iterations == 0 {
            return None;
        }
        let mut master = Mac::new(password.as_bytes()).stretch(salt, iterations);
        let keys = Self::expand(&master);
        wipe(&mut master);
        Some(keys)
    }

    fn expand(master: &Digest) -> Self {
        let master = Mac::new(master);
        let mut encryption = master.authenticate(b"TGX1 encryption key\x01");
        let mut authentication = master.authenticate(b"TGX1 authentication key\x01");
        let keys = Self { cipher: Aes256::new(&encryption), mac: Mac::new(&authentication) };
        wipe(&mut encryption);
        wipe(&mut authentication);
        keys
    }

    pub fn password_check(&self, export_id: &[u8; EXPORT_ID]) -> Digest {
        self.mac.authenticate(&[b"TGX1 password check", export_id.as_slice()].concat())
    }
}

pub fn header(export_id: &[u8; EXPORT_ID], file_id: [u8; FILE_ID], index: u32, is_last: bool) -> [u8; HEADER] {
    let mut header = [0; HEADER];
    header[..4].copy_from_slice(&MAGIC);
    header[4..20].copy_from_slice(export_id);
    header[20..28].copy_from_slice(&file_id);
    header[28..32].copy_from_slice(&index.to_be_bytes());
    header[32] = u8::from(is_last);
    header
}

pub fn hexadecimal(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

#[cfg(test)]
mod tests {
    use super::{Keys, header, hexadecimal};
    use crate::sha256::{Mac, hash};
    use std::array::from_fn;
    use telegram_digests::Aes256;

    const NONCE: [u8; 8] = [9, 8, 7, 6, 5, 4, 3, 2];

    fn fixed_keys() -> Keys {
        Keys {
            cipher: Aes256::new(&from_fn(|byte| byte as u8)),
            mac: Mac::new(&from_fn::<_, 32, _>(|byte| byte as u8 + 32)),
        }
    }

    fn pattern(count: usize, seed: u32) -> Vec<u8> {
        let mut state = seed;
        let mut next = || {
            state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (state >> 24) as u8
        };
        (0..count).map(|_| next()).collect()
    }

    fn sealed(mut text: Vec<u8>, index: u32, is_last: bool) -> String {
        let keys = fixed_keys();
        keys.cipher.apply(NONCE, 0, &mut text);
        let head = header(&[0xab; 16], [1, 2, 3, 4, 5, 6, 7, 8], index, is_last);
        let body = [NONCE.as_slice(), &[0; 8], &text].concat();
        let tag = keys.mac.authenticate(&[head.as_slice(), &body].concat());
        hexadecimal(&hash(&[body.as_slice(), &tag].concat()))
    }

    fn derives(password: &str, salt: &[u8], iterations: u32, expected: &str) {
        let keys = Keys::derive(password, salt, iterations).expect("keys");
        let byte = |place: usize| u8::from_str_radix(&expected[place * 2..][..2], 16).expect("a digit");
        let (mut stream, mut expected_stream) = ([0; 100], [0; 100]);
        keys.cipher.apply(NONCE, 0, &mut stream);
        Aes256::new(&from_fn(byte)).apply(NONCE, 0, &mut expected_stream);
        assert_eq!(stream, expected_stream);
        let mac = Mac::new(&from_fn::<_, 32, _>(|place| byte(place + 32)));
        assert_eq!(keys.mac.authenticate(b"text"), mac.authenticate(b"text"));
    }

    #[test]
    fn keys_of_swift_and_python() {
        let salt: [u8; 16] = from_fn(|byte| byte as u8);
        derives(
            "Kp7=mXq2!r",
            &salt,
            1_000,
            "99d842f997eae17b1b77dba145f66e4f7db070f904ba3ed9bccff4aae79c6259\
             bb97d8b47d17d228fd35488d64b388579ec7ab5c30ff2ac8c66f39ec84ad0817",
        );
        derives(
            "Caf\u{e9} \u{1f30d}",
            &salt,
            3,
            "f2211b071fc6ca1cc1ba0fcd6380028c562f7adeaea6b1dfcd646f710057dfe2\
             4c59235659e07497286589c269091a0a50bfaaec57528c9c5d30cfa87646cd8a",
        );
        assert!(Keys::derive("", &salt, 1).is_none());
        assert!(Keys::derive("x", &[], 1).is_none());
        assert!(Keys::derive("x", &salt, 0).is_none());
    }

    #[test]
    fn key_stretching_of_the_standard() {
        let expected = "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b";
        assert_eq!(hexadecimal(&Mac::new(b"password").stretch(b"salt", 1)), expected);
        let expected = "c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a";
        assert_eq!(hexadecimal(&Mac::new(b"password").stretch(b"salt", 4096)), expected);
    }

    #[test]
    fn checks_of_swift() {
        let keys = fixed_keys();
        let expected = "f821ba4ccbda563b4531fbd6e230a139385a8c138202be37e1e7e3866584ce1d";
        assert_eq!(hexadecimal(&keys.password_check(&[0xab; 16])), expected);
    }

    #[test]
    fn sealed_texts_of_swift() {
        for (size, expected) in [
            (0, "29580d18defe12a99089b4b46107ee4bc638aa710a6deaa9ed6934935c119b7f"),
            (1, "081d09d402aa00cbe410421375b3793d5830eed57510c9668aa6f9a048357f91"),
            (15, "2d870687a8a9da7ad9edd242ab9cf3d936260b77b5fa64fcf6f441b09a67c1d5"),
            (16, "07d11c81c65a501f48d9a02f4fa9c18bb5613d54ac806b55f3415dc4a26efb4a"),
            (17, "b7a6e366c701f50b76084362a0ee9134aae78372856389c2f434824fc9bf7753"),
            (4_099, "428be8152b9e1c6c6be4352bc6f7e0f78bf81ef410d239726a176a6467e09223"),
            (100_003, "a8bd20ff1a1590b9aa9065c39fb5ab855a1fabce9e148601e914684ade460884"),
            (1 << 20, "8f40078d9efd3999f546bdd475b252f3c791bbcdede389b0d533fad73997562a"),
        ] {
            assert_eq!(sealed(pattern(size, size as u32), 7, true), expected);
        }
        let expected = "583aa17df57af2d1f325c89647c8153577c1b432267aa9f54c2cc63fa01193cf";
        assert_eq!(sealed(pattern(5_000, 1), 0, false), expected);
        let expected = "854b2e61ae6b84cbe992615a79440695cedc7abdbe4001962677e1d736827f52";
        assert_eq!(sealed(pattern(5_000, 1), u32::MAX, true), expected);
    }
}
