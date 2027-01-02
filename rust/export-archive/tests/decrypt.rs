#![forbid(unsafe_code)]

mod support;

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::path::{Path, PathBuf};
use support::{Folder, Random, TestHost, fast, files, make_tree, names, pattern, put};
use telegram_digests::Aes256;
use telegram_export_archive::{
    DATA_FOLDER_NAME, DEFAULT_CHUNK_SIZE, DEFAULT_ITERATIONS, Outcome, Settings, VIEWER_FILE_NAME, new_password, run,
    write,
};

const NAME: &str = "Telegram Export 2026-11-14 03.50";
const PASSWORD: &str = "Kp7=mXq2!r";

const SHA256_K: [u32; 64] = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98,
    0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
    0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8,
    0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819,
    0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
    0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7,
    0xc67178f2,
];

fn sha256(message: &[u8]) -> [u8; 32] {
    let mut state: [u32; 8] =
        [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19];
    let mut padded = Vec::with_capacity((message.len() + 9).div_ceil(64) * 64);
    padded.extend_from_slice(message);
    padded.push(0x80);
    while padded.len() % 64 != 56 {
        padded.push(0);
    }
    padded.extend_from_slice(&((message.len() as u64) * 8).to_be_bytes());
    for chunk in padded.chunks_exact(64) {
        let mut words = [0u32; 64];
        for index in 0..16 {
            words[index] = u32::from_be_bytes(chunk[index * 4..index * 4 + 4].try_into().expect("word"));
        }
        for index in 16..64 {
            let s0 = words[index - 15].rotate_right(7) ^ words[index - 15].rotate_right(18) ^ (words[index - 15] >> 3);
            let s1 = words[index - 2].rotate_right(17) ^ words[index - 2].rotate_right(19) ^ (words[index - 2] >> 10);
            words[index] = words[index - 16].wrapping_add(s0).wrapping_add(words[index - 7]).wrapping_add(s1);
        }
        let [mut a, mut b, mut c, mut d, mut e, mut f, mut g, mut h] = state;
        for index in 0..64 {
            let s1 = e.rotate_right(6) ^ e.rotate_right(11) ^ e.rotate_right(25);
            let ch = (e & f) ^ ((!e) & g);
            let temp1 = h.wrapping_add(s1).wrapping_add(ch).wrapping_add(SHA256_K[index]).wrapping_add(words[index]);
            let s0 = a.rotate_right(2) ^ a.rotate_right(13) ^ a.rotate_right(22);
            let maj = (a & b) ^ (a & c) ^ (b & c);
            let temp2 = s0.wrapping_add(maj);
            h = g;
            g = f;
            f = e;
            e = d.wrapping_add(temp1);
            d = c;
            c = b;
            b = a;
            a = temp1.wrapping_add(temp2);
        }
        for (slot, delta) in state.iter_mut().zip([a, b, c, d, e, f, g, h]) {
            *slot = slot.wrapping_add(delta);
        }
    }
    let mut out = [0u8; 32];
    for (index, word) in state.iter().enumerate() {
        out[index * 4..index * 4 + 4].copy_from_slice(&word.to_be_bytes());
    }
    out
}

fn hmac_sha256(key: &[u8], message: &[u8]) -> [u8; 32] {
    let mut block = [0u8; 64];
    if key.len() > 64 {
        block[..32].copy_from_slice(&sha256(key));
    } else {
        block[..key.len()].copy_from_slice(key);
    }
    let mut inner = Vec::with_capacity(64 + message.len());
    inner.extend(block.iter().map(|byte| byte ^ 0x36));
    inner.extend_from_slice(message);
    let inner_digest = sha256(&inner);
    let mut outer = [0u8; 96];
    for index in 0..64 {
        outer[index] = block[index] ^ 0x5c;
    }
    outer[64..].copy_from_slice(&inner_digest);
    sha256(&outer)
}

fn pbkdf2_hmac_sha256(password: &[u8], salt: &[u8], iterations: u32) -> [u8; 32] {
    let mut initial = Vec::with_capacity(salt.len() + 4);
    initial.extend_from_slice(salt);
    initial.extend_from_slice(&1u32.to_be_bytes());
    let mut round = hmac_sha256(password, &initial);
    let mut derived = round;
    for _ in 1..iterations {
        round = hmac_sha256(password, &round);
        for index in 0..32 {
            derived[index] ^= round[index];
        }
    }
    derived
}

fn base64_decode(text: &str) -> Option<Vec<u8>> {
    let bytes = text.as_bytes();
    if bytes.len() % 4 != 0 {
        return None;
    }
    let digit = |byte: u8| match byte {
        b'A'..=b'Z' => Some(byte - b'A'),
        b'a'..=b'z' => Some(byte - b'a' + 26),
        b'0'..=b'9' => Some(byte - b'0' + 52),
        b'+' => Some(62),
        b'/' => Some(63),
        _ => None,
    };
    let mut out = Vec::with_capacity(bytes.len() / 4 * 3);
    let chunks = bytes.chunks_exact(4);
    let total = chunks.len();
    for (index, group) in chunks.enumerate() {
        let is_last = index + 1 == total;
        let a = digit(group[0])?;
        let b = digit(group[1])?;
        if group[2] == b'=' {
            if !is_last || group[3] != b'=' || (b & 0x0f) != 0 {
                return None;
            }
            out.push((a << 2) | (b >> 4));
        } else if group[3] == b'=' {
            let c = digit(group[2])?;
            if !is_last || (c & 0x03) != 0 {
                return None;
            }
            out.push((a << 2) | (b >> 4));
            out.push((b << 4) | (c >> 2));
        } else {
            let c = digit(group[2])?;
            let d = digit(group[3])?;
            out.push((a << 2) | (b >> 4));
            out.push((b << 4) | (c >> 2));
            out.push((c << 6) | d);
        }
    }
    Some(out)
}

fn hex_decode(text: &str) -> Option<Vec<u8>> {
    if text.len() % 2 != 0 {
        return None;
    }
    let mut out = Vec::with_capacity(text.len() / 2);
    for pair in text.as_bytes().chunks_exact(2) {
        let value = |byte: u8| match byte {
            b'0'..=b'9' => Some(byte - b'0'),
            b'a'..=b'f' => Some(byte - b'a' + 10),
            b'A'..=b'F' => Some(byte - b'A' + 10),
            _ => None,
        };
        out.push((value(pair[0])? << 4) | value(pair[1])?);
    }
    Some(out)
}

#[derive(Debug, PartialEq)]
enum Json {
    Null,
    Bool(bool),
    Int(u64),
    Str(String),
    Array(Vec<Json>),
    Object(BTreeMap<String, Json>),
}

impl Json {
    fn as_object(&self) -> Option<&BTreeMap<String, Json>> {
        match self {
            Json::Object(map) => Some(map),
            _ => None,
        }
    }

    fn as_array(&self) -> Option<&[Json]> {
        match self {
            Json::Array(items) => Some(items),
            _ => None,
        }
    }

    fn as_str(&self) -> Option<&str> {
        match self {
            Json::Str(text) => Some(text),
            _ => None,
        }
    }

    fn as_u64(&self) -> Option<u64> {
        match self {
            Json::Int(number) => Some(*number),
            _ => None,
        }
    }
}

struct JsonParser<'a> {
    bytes: &'a [u8],
    offset: usize,
}

impl<'a> JsonParser<'a> {
    fn parse(text: &'a str) -> Option<Json> {
        let mut parser = Self { bytes: text.as_bytes(), offset: 0 };
        let value = parser.value()?;
        parser.skip_ws();
        (parser.offset == parser.bytes.len()).then_some(value)
    }

    fn skip_ws(&mut self) {
        while self.offset < self.bytes.len() && self.bytes[self.offset].is_ascii_whitespace() {
            self.offset += 1;
        }
    }

    fn peek(&self) -> Option<u8> {
        self.bytes.get(self.offset).copied()
    }

    fn eat(&mut self, expected: u8) -> bool {
        if self.peek() == Some(expected) {
            self.offset += 1;
            true
        } else {
            false
        }
    }

    fn value(&mut self) -> Option<Json> {
        self.skip_ws();
        match self.peek()? {
            b'{' => self.object(),
            b'[' => self.array(),
            b'"' => self.string().map(Json::Str),
            b'0'..=b'9' => self.integer().map(Json::Int),
            b't' => self.literal(b"true", Json::Bool(true)),
            b'f' => self.literal(b"false", Json::Bool(false)),
            b'n' => self.literal(b"null", Json::Null),
            _ => None,
        }
    }

    fn literal(&mut self, word: &[u8], value: Json) -> Option<Json> {
        if self.bytes[self.offset..].starts_with(word) {
            self.offset += word.len();
            Some(value)
        } else {
            None
        }
    }

    fn integer(&mut self) -> Option<u64> {
        let start = self.offset;
        while self.peek().is_some_and(|byte| byte.is_ascii_digit()) {
            self.offset += 1;
        }
        std::str::from_utf8(&self.bytes[start..self.offset]).ok()?.parse().ok()
    }

    fn hex4(&mut self) -> Option<u16> {
        let slice = self.bytes.get(self.offset..self.offset + 4)?;
        self.offset += 4;
        u16::from_str_radix(std::str::from_utf8(slice).ok()?, 16).ok()
    }

    fn string(&mut self) -> Option<String> {
        if !self.eat(b'"') {
            return None;
        }
        let mut out = String::new();
        while self.offset < self.bytes.len() {
            let byte = self.bytes[self.offset];
            if byte == b'"' {
                self.offset += 1;
                return Some(out);
            }
            if byte == b'\\' {
                self.offset += 1;
                let escaped = *self.bytes.get(self.offset)?;
                self.offset += 1;
                match escaped {
                    b'"' => out.push('"'),
                    b'\\' => out.push('\\'),
                    b'/' => out.push('/'),
                    b'b' => out.push('\u{8}'),
                    b'f' => out.push('\u{c}'),
                    b'n' => out.push('\n'),
                    b'r' => out.push('\r'),
                    b't' => out.push('\t'),
                    b'u' => {
                        let first = self.hex4()?;
                        if (0xD800..=0xDBFF).contains(&first) {
                            if !self.eat(b'\\') || !self.eat(b'u') {
                                return None;
                            }
                            let second = self.hex4()?;
                            if !(0xDC00..=0xDFFF).contains(&second) {
                                return None;
                            }
                            let scalar = 0x10000 + (((u32::from(first) - 0xD800) << 10) | (u32::from(second) - 0xDC00));
                            out.push(char::from_u32(scalar)?);
                        } else {
                            out.push(char::from_u32(u32::from(first))?);
                        }
                    }
                    _ => return None,
                }
            } else {
                let rest = std::str::from_utf8(&self.bytes[self.offset..]).ok()?;
                let ch = rest.chars().next()?;
                out.push(ch);
                self.offset += ch.len_utf8();
            }
        }
        None
    }

    fn array(&mut self) -> Option<Json> {
        self.eat(b'[');
        let mut items = Vec::new();
        self.skip_ws();
        if self.eat(b']') {
            return Some(Json::Array(items));
        }
        loop {
            items.push(self.value()?);
            self.skip_ws();
            if self.eat(b']') {
                return Some(Json::Array(items));
            }
            if !self.eat(b',') {
                return None;
            }
        }
    }

    fn object(&mut self) -> Option<Json> {
        self.eat(b'{');
        let mut map = BTreeMap::new();
        self.skip_ws();
        if self.eat(b'}') {
            return Some(Json::Object(map));
        }
        loop {
            self.skip_ws();
            let key = self.string()?;
            self.skip_ws();
            if !self.eat(b':') {
                return None;
            }
            let value = self.value()?;
            map.insert(key, value);
            self.skip_ws();
            if self.eat(b'}') {
                return Some(Json::Object(map));
            }
            if !self.eat(b',') {
                return None;
            }
        }
    }
}

#[derive(Debug, PartialEq)]
enum DecryptError {
    WrongPassword,
    Damaged(String),
}

struct ConfigInfo {
    format: u64,
    export_hex: String,
    chunk: u64,
    index_id: String,
    index_chunks: u64,
    kdf_name: String,
    iterations: u32,
    salt: Vec<u8>,
}

struct Decrypted {
    entry: Option<String>,
    files: BTreeMap<String, Vec<u8>>,
    unreferenced: Vec<String>,
    config: ConfigInfo,
}

fn read_config(root: &Path) -> Result<(ConfigInfo, [u8; 16], [u8; 32]), DecryptError> {
    let html = fs::read_to_string(root.join(VIEWER_FILE_NAME))
        .map_err(|error| DecryptError::Damaged(format!("viewer: {error}")))?;
    let start_tag = "<script type=\"application/json\" id=\"tgx-config\">";
    let start = html.find(start_tag).ok_or_else(|| DecryptError::Damaged("no configuration".into()))? + start_tag.len();
    let end = html[start..].find("</script>").ok_or_else(|| DecryptError::Damaged("unterminated config".into()))?;
    let json = JsonParser::parse(&html[start..start + end])
        .ok_or_else(|| DecryptError::Damaged("malformed config json".into()))?;
    let map = json.as_object().ok_or_else(|| DecryptError::Damaged("config not object".into()))?;
    let format = map.get("format").and_then(Json::as_u64).ok_or_else(|| DecryptError::Damaged("format".into()))?;
    let kdf = map.get("kdf").and_then(Json::as_object).ok_or_else(|| DecryptError::Damaged("kdf".into()))?;
    let kdf_name = kdf.get("name").and_then(Json::as_str).ok_or_else(|| DecryptError::Damaged("kdf.name".into()))?;
    if format != 1 || kdf_name != "PBKDF2-HMAC-SHA256+HKDF-Expand" {
        return Err(DecryptError::Damaged("unsupported format or kdf".into()));
    }
    let salt_text = kdf.get("salt").and_then(Json::as_str).ok_or_else(|| DecryptError::Damaged("salt".into()))?;
    let salt = base64_decode(salt_text).ok_or_else(|| DecryptError::Damaged("salt base64".into()))?;
    let iterations = kdf
        .get("iterations")
        .and_then(Json::as_u64)
        .and_then(|value| u32::try_from(value).ok())
        .filter(|&value| value > 0)
        .ok_or_else(|| DecryptError::Damaged("iterations".into()))?;
    let check_hex = kdf.get("check").and_then(Json::as_str).ok_or_else(|| DecryptError::Damaged("check".into()))?;
    let check: [u8; 32] = hex_decode(check_hex)
        .and_then(|bytes| bytes.try_into().ok())
        .ok_or_else(|| DecryptError::Damaged("check hex".into()))?;
    let export_hex = map.get("export").and_then(Json::as_str).ok_or_else(|| DecryptError::Damaged("export".into()))?;
    let export_id: [u8; 16] = hex_decode(export_hex)
        .and_then(|bytes| bytes.try_into().ok())
        .ok_or_else(|| DecryptError::Damaged("export hex".into()))?;
    let index = map.get("index").and_then(Json::as_object).ok_or_else(|| DecryptError::Damaged("index".into()))?;
    let index_id = index.get("id").and_then(Json::as_str).ok_or_else(|| DecryptError::Damaged("index.id".into()))?;
    let index_chunks =
        index.get("chunks").and_then(Json::as_u64).ok_or_else(|| DecryptError::Damaged("index.chunks".into()))?;
    let chunk = map.get("chunk").and_then(Json::as_u64).ok_or_else(|| DecryptError::Damaged("chunk".into()))?;
    let info = ConfigInfo {
        format,
        export_hex: export_hex.into(),
        chunk,
        index_id: index_id.into(),
        index_chunks,
        kdf_name: kdf_name.into(),
        iterations,
        salt,
    };
    Ok((info, export_id, check))
}

fn chunk_relative(file_id: &str, index: u64) -> String {
    format!("{DATA_FOLDER_NAME}/{}/{file_id}.{index}.js", &file_id[..2])
}

fn open_chunk(
    root: &Path,
    enc_key: &[u8; 32],
    mac_key: &[u8; 32],
    export_id: &[u8; 16],
    file_id: &str,
    index: u64,
    is_last: bool,
) -> Result<Vec<u8>, DecryptError> {
    let path = root.join(chunk_relative(file_id, index));
    let text = fs::read_to_string(&path)
        .map_err(|error| DecryptError::Damaged(format!("missing chunk {file_id}.{index}: {error}")))?;
    let body = text
        .strip_prefix("tgx(\"")
        .and_then(|rest| rest.strip_suffix("\");\n"))
        .ok_or_else(|| DecryptError::Damaged(format!("malformed chunk {file_id}.{index}")))?;
    let (parsed_id, rest) =
        body.split_once("\",").ok_or_else(|| DecryptError::Damaged(format!("malformed id {file_id}.{index}")))?;
    let (parsed_index, payload) =
        rest.split_once(",\"").ok_or_else(|| DecryptError::Damaged(format!("malformed index {file_id}.{index}")))?;
    if parsed_id != file_id || parsed_index.parse::<u64>().ok() != Some(index) {
        return Err(DecryptError::Damaged(format!("header mismatch {file_id}.{index}")));
    }
    let sealed =
        base64_decode(payload).ok_or_else(|| DecryptError::Damaged(format!("bad base64 {file_id}.{index}")))?;
    if sealed.len() < 48 {
        return Err(DecryptError::Damaged(format!("short chunk {file_id}.{index}")));
    }
    let (chunk_body, tag) = sealed.split_at(sealed.len() - 32);
    let file_id_bytes: [u8; 8] = hex_decode(file_id)
        .and_then(|bytes| bytes.try_into().ok())
        .ok_or_else(|| DecryptError::Damaged(format!("bad file id {file_id}")))?;
    let index_u32 = u32::try_from(index).map_err(|_| DecryptError::Damaged("chunk index overflow".into()))?;
    let mut mac_input = Vec::with_capacity(33 + chunk_body.len());
    mac_input.extend_from_slice(b"TGX1");
    mac_input.extend_from_slice(export_id);
    mac_input.extend_from_slice(&file_id_bytes);
    mac_input.extend_from_slice(&index_u32.to_be_bytes());
    mac_input.push(u8::from(is_last));
    mac_input.extend_from_slice(chunk_body);
    let expected_tag = hmac_sha256(mac_key, &mac_input);
    if expected_tag.as_slice() != tag {
        return Err(DecryptError::Damaged(format!("authentication failed for {file_id}.{index}")));
    }
    if chunk_body[8..16] != [0; 8] {
        return Err(DecryptError::Damaged(format!("bad counter block in {file_id}.{index}")));
    }
    let nonce: [u8; 8] = chunk_body[..8].try_into().expect("nonce");
    let mut plain = chunk_body[16..].to_vec();
    Aes256::new(enc_key).apply(nonce, 0, &mut plain);
    Ok(plain)
}

fn read_encrypted_file(
    root: &Path,
    enc_key: &[u8; 32],
    mac_key: &[u8; 32],
    export_id: &[u8; 16],
    file_id: &str,
    chunks: u64,
) -> Result<Vec<u8>, DecryptError> {
    let mut data = Vec::new();
    for index in 0..chunks {
        let piece = open_chunk(root, enc_key, mac_key, export_id, file_id, index, index + 1 == chunks)?;
        data.extend_from_slice(&piece);
    }
    Ok(data)
}

fn decrypt_export(root: &Path, password: &str) -> Result<Decrypted, DecryptError> {
    let (config, export_id, expected_check) = read_config(root)?;
    let master = pbkdf2_hmac_sha256(password.as_bytes(), &config.salt, config.iterations);
    let enc_key = hmac_sha256(&master, b"TGX1 encryption key\x01");
    let mac_key = hmac_sha256(&master, b"TGX1 authentication key\x01");
    let mut check_input = Vec::with_capacity(19 + 16);
    check_input.extend_from_slice(b"TGX1 password check");
    check_input.extend_from_slice(&export_id);
    if hmac_sha256(&mac_key, &check_input) != expected_check {
        return Err(DecryptError::WrongPassword);
    }
    let index_bytes = read_encrypted_file(root, &enc_key, &mac_key, &export_id, &config.index_id, config.index_chunks)?;
    let index_text = String::from_utf8(index_bytes).map_err(|_| DecryptError::Damaged("index utf8".into()))?;
    let index_json = JsonParser::parse(&index_text).ok_or_else(|| DecryptError::Damaged("index json".into()))?;
    let index_map = index_json.as_object().ok_or_else(|| DecryptError::Damaged("index object".into()))?;
    let entry = match index_map.get("entry") {
        Some(Json::Null) | None => None,
        Some(Json::Str(text)) => Some(text.clone()),
        _ => return Err(DecryptError::Damaged("index entry".into())),
    };
    let entries =
        index_map.get("files").and_then(Json::as_array).ok_or_else(|| DecryptError::Damaged("files".into()))?;
    let mut referenced = BTreeSet::new();
    for chunk in 0..config.index_chunks {
        referenced.insert(chunk_relative(&config.index_id, chunk));
    }
    let mut decrypted_files = BTreeMap::new();
    for item in entries {
        let tuple = item.as_array().ok_or_else(|| DecryptError::Damaged("file tuple".into()))?;
        if tuple.len() != 4 {
            return Err(DecryptError::Damaged("file tuple len".into()));
        }
        let path = tuple[0].as_str().ok_or_else(|| DecryptError::Damaged("file path".into()))?;
        let file_id = tuple[1].as_str().ok_or_else(|| DecryptError::Damaged("file id".into()))?;
        let size = tuple[2].as_u64().ok_or_else(|| DecryptError::Damaged("file size".into()))?;
        let chunks = tuple[3].as_u64().ok_or_else(|| DecryptError::Damaged("file chunks".into()))?;
        if path.starts_with('/') || path.split('/').any(|part| part == "..") {
            return Err(DecryptError::Damaged(format!("unsafe path {path}")));
        }
        let content = read_encrypted_file(root, &enc_key, &mac_key, &export_id, file_id, chunks)?;
        if content.len() as u64 != size {
            return Err(DecryptError::Damaged(format!("size mismatch for {path}")));
        }
        for chunk in 0..chunks {
            referenced.insert(chunk_relative(file_id, chunk));
        }
        decrypted_files.insert(path.to_string(), content);
    }
    let present: BTreeSet<String> =
        files(&root.join(DATA_FOLDER_NAME)).into_iter().map(|rel| format!("{DATA_FOLDER_NAME}/{rel}")).collect();
    let unreferenced: Vec<String> = present.difference(&referenced).cloned().collect();
    Ok(Decrypted { entry, files: decrypted_files, unreferenced, config })
}

fn read_tree(root: &Path) -> BTreeMap<String, Vec<u8>> {
    files(root).into_iter().map(|rel| (rel.clone(), fs::read(root.join(&rel)).expect("source file"))).collect()
}

fn chunk_files(export: &Path) -> BTreeMap<String, Vec<PathBuf>> {
    let mut result: BTreeMap<String, Vec<PathBuf>> = BTreeMap::new();
    for rel in files(&export.join(DATA_FOLDER_NAME)) {
        let name = rel.rsplit('/').next().unwrap_or(&rel);
        let parts: Vec<&str> = name.split('.').collect();
        if parts.len() != 3 || parts[2] != "js" {
            continue;
        }
        let Ok(index) = parts[1].parse::<usize>() else { continue };
        let path = export.join(DATA_FOLDER_NAME).join(&rel);
        let list = result.entry(parts[0].to_string()).or_default();
        if list.len() <= index {
            list.resize(index + 1, PathBuf::new());
        }
        list[index] = path;
    }
    result
}

fn copy_dir(from: &Path, to: &Path) {
    fs::create_dir_all(to).expect("copy target");
    for rel in files(from) {
        let target = to.join(&rel);
        fs::create_dir_all(target.parent().expect("parent")).expect("parent dir");
        fs::copy(from.join(&rel), target).expect("copy file");
    }
}

fn random_password(seed: u64) -> String {
    let mut random = Random(seed);
    new_password(&mut |bytes| {
        random.fill(bytes);
        Ok(())
    })
    .expect("password")
}

#[test]
fn round_trip_through_independent_decryptor() {
    let work = Folder::new("roundtrip");
    let source = work.folder("staging/ChatExport_Тест");
    make_tree(&source);
    let expected = read_tree(&source);
    let out = work.folder("out");
    let password = random_password(101);
    let mut reports = Vec::new();
    let settings = Settings { chunk_size: 4099, ..fast(NAME, &password) };
    let path = {
        let mut host = TestHost::new(201);
        host.progress = Box::new(|fraction| reports.push(fraction));
        write(&source, &out, &settings, &mut host).expect("export")
    };
    assert_eq!(path.file_name().and_then(|name| name.to_str()), Some(NAME));
    assert_eq!(names(&out), [NAME]);
    assert_eq!(names(&path), [VIEWER_FILE_NAME, DATA_FOLDER_NAME]);
    assert!(source.join("messages.html").exists());
    assert_eq!(reports.first().copied(), Some(0.0));
    assert_eq!(reports.last().copied(), Some(1.0));
    assert!(reports.windows(2).all(|pair| pair[0] <= pair[1]));
    let decrypted = decrypt_export(&path, &password).expect("decrypt");
    assert_eq!(decrypted.files, expected);
    assert_eq!(decrypted.entry.as_deref(), Some("messages.html"));
    assert!(decrypted.unreferenced.is_empty());
    assert_eq!(decrypted.config.format, 1);
    assert_eq!(decrypted.config.kdf_name, "PBKDF2-HMAC-SHA256+HKDF-Expand");
    assert_eq!(decrypted.config.iterations, 10);
    assert_eq!(decrypted.config.chunk, 4099);
    assert_eq!(decrypted.config.salt.len(), 16);
    assert_eq!(decrypted.config.export_hex.len(), 32);
    assert!(decrypted.config.export_hex.bytes().all(|byte| matches!(byte, b'0'..=b'9' | b'a'..=b'f')));
}

#[test]
fn large_and_empty_files_round_trip_with_default_chunk_size() {
    let defaults = Settings::new("Telegram Export", PASSWORD);
    assert_eq!((defaults.iterations, defaults.chunk_size), (DEFAULT_ITERATIONS, DEFAULT_CHUNK_SIZE));
    assert_eq!((DEFAULT_ITERATIONS, DEFAULT_CHUNK_SIZE), (600_000, 4 << 20));
    let work = Folder::new("default-chunk");
    let source = work.folder("staging/Big");
    let big = pattern((9 << 20) + 7, 17);
    put(&source, "video.mp4", &big);
    put(&source, "empty.bin", &[]);
    let out = work.folder("out");
    let password = random_password(102);
    let settings =
        Settings { iterations: 10, removes_source_files: false, ..Settings::new("Telegram Export", &password) };
    let path = write(&source, &out, &settings, &mut TestHost::new(202)).expect("export");
    let decrypted = decrypt_export(&path, &password).expect("decrypt");
    assert_eq!(decrypted.config.salt.len(), 16);
    let chunks = chunk_files(&path);
    let mut counts: Vec<usize> =
        chunks.iter().filter(|(id, _)| *id != &decrypted.config.index_id).map(|(_, list)| list.len()).collect();
    counts.sort_unstable();
    assert_eq!(counts, [1, 3]);
    let limit = (DEFAULT_CHUNK_SIZE as u64 + 48).div_ceil(3) * 4 + 64;
    for (id, list) in &chunks {
        for file in list {
            assert_eq!(
                file.parent().and_then(|parent| parent.file_name()).and_then(|name| name.to_str()),
                Some(&id[..2])
            );
            assert!(fs::metadata(file).expect("chunk metadata").len() <= limit);
        }
    }
    assert_eq!(decrypted.files.get("video.mp4").map(Vec::as_slice), Some(big.as_slice()));
    assert_eq!(decrypted.files.get("empty.bin").map(Vec::as_slice), Some([].as_slice()));
    assert_eq!(decrypted.entry, None);
    assert!(decrypted.unreferenced.is_empty());
}

#[test]
fn wrong_password_fails_at_the_password_check() {
    let work = Folder::new("wrong-pw");
    let source = work.folder("staging/Export");
    make_tree(&source);
    let out = work.folder("out");
    let password = random_password(103);
    let path = write(&source, &out, &fast(NAME, &password), &mut TestHost::new(203)).expect("export");
    let other = random_password(104);
    assert_ne!(other, password);
    let candidates =
        [other, password.to_lowercase(), password[..password.len() - 1].to_string(), format!("{password}x")];
    for wrong in candidates {
        if wrong != password {
            assert_eq!(decrypt_export(&path, &wrong).err(), Some(DecryptError::WrongPassword));
        }
    }
}

#[test]
fn tampering_reordering_and_truncation_are_rejected() {
    let work = Folder::new("tamper");
    let source = work.folder("staging/Export");
    put(&source, "video.mp4", &pattern(10_000, 3));
    put(&source, "photo.jpg", &pattern(10_000, 7));
    put(&source, "messages.html", &pattern(3_000, 11));
    let out = work.folder("out");
    let password = random_password(105);
    let settings = Settings { chunk_size: 2048, ..fast(NAME, &password) };
    let original = write(&source, &out, &settings, &mut TestHost::new(205)).expect("export");
    let clean = decrypt_export(&original, &password).expect("clean decrypt");
    let index_id = clean.config.index_id;
    let ids: Vec<String> = chunk_files(&original)
        .into_iter()
        .filter(|(id, list)| id != &index_id && list.len() == 5)
        .map(|(id, _)| id)
        .collect();
    assert_eq!(ids.len(), 2);

    let variant = |label: &str, mutate: &dyn Fn(&Path, &BTreeMap<String, Vec<PathBuf>>)| -> DecryptError {
        let copy = work.path().join(format!("variant-{label}"));
        copy_dir(&original, &copy);
        let chunks = chunk_files(&copy);
        mutate(&copy, &chunks);
        decrypt_export(&copy, &password).err().expect("expected error")
    };

    assert!(matches!(
        variant("flip", &|_, chunks| {
            let file = &chunks[&ids[0]][2];
            let mut bytes = fs::read(file).expect("chunk");
            let mid = bytes.len() / 2;
            bytes[mid] = if bytes[mid] == b'A' { b'B' } else { b'A' };
            fs::write(file, bytes).expect("write");
        }),
        DecryptError::Damaged(_)
    ));
    assert!(matches!(
        variant("reorder", &|_, chunks| {
            let first = &chunks[&ids[0]][1];
            let second = &chunks[&ids[0]][2];
            let a = fs::read_to_string(first).expect("first");
            let b = fs::read_to_string(second).expect("second");
            fs::write(first, b.replace(",2,", ",1,")).expect("write first");
            fs::write(second, a.replace(",1,", ",2,")).expect("write second");
        }),
        DecryptError::Damaged(_)
    ));
    assert!(matches!(
        variant("swap-files", &|_, chunks| {
            let mine = &chunks[&ids[0]][3];
            let theirs = &chunks[&ids[1]][3];
            let text = fs::read_to_string(theirs).expect("theirs").replace(&ids[1], &ids[0]);
            fs::write(mine, text).expect("write mine");
        }),
        DecryptError::Damaged(_)
    ));
    assert!(matches!(
        variant("truncate-file", &|_, chunks| {
            fs::remove_file(&chunks[&ids[0]][4]).expect("remove");
        }),
        DecryptError::Damaged(_)
    ));
    assert!(matches!(
        variant("truncate-chunk", &|_, chunks| {
            let file = &chunks[&ids[1]][0];
            let text = fs::read_to_string(file).expect("chunk");
            let cut = text.len() - 40;
            fs::write(file, format!("{}\");\n", &text[..cut])).expect("write");
        }),
        DecryptError::Damaged(_)
    ));
    assert!(matches!(
        variant("index-missing", &|_, chunks| {
            fs::remove_file(&chunks[&index_id][0]).expect("remove index");
        }),
        DecryptError::Damaged(_)
    ));
    assert_eq!(
        variant("config-weakened", &|copy, _| {
            let viewer = copy.join(VIEWER_FILE_NAME);
            let html = fs::read_to_string(&viewer).expect("viewer").replace("\"iterations\":10", "\"iterations\":1");
            fs::write(&viewer, html).expect("write viewer");
        }),
        DecryptError::WrongPassword
    );
}

#[test]
fn multi_chunk_index_detects_dropped_tail() {
    let work = Folder::new("multi-index");
    let source = work.folder("staging/Many");
    for index in 0..40u8 {
        put(&source, &format!("file_with_a_fairly_long_name_{index}.txt"), &[index]);
    }
    let out = work.folder("out");
    let password = random_password(106);
    let settings = Settings { chunk_size: 256, ..fast(NAME, &password) };
    let path = write(&source, &out, &settings, &mut TestHost::new(206)).expect("export");
    let clean = decrypt_export(&path, &password).expect("clean decrypt");
    let chunks = clean.config.index_chunks;
    assert!(chunks > 2);
    let viewer = path.join(VIEWER_FILE_NAME);
    let html = fs::read_to_string(&viewer)
        .expect("viewer")
        .replace(&format!("\"chunks\":{chunks}"), &format!("\"chunks\":{}", chunks - 1));
    fs::write(&viewer, html).expect("write viewer");
    assert!(matches!(decrypt_export(&path, &password), Err(DecryptError::Damaged(_))));
}

#[test]
fn two_exports_have_independent_keys_salts_and_ids() {
    let work = Folder::new("two-decrypt");
    let staging = work.path().join("ExportStaging.noindex");
    let out = work.folder("Downloads");
    let mut results = Vec::new();
    for (seed, pw_seed) in [(207, 107), (208, 108)] {
        let password = random_password(pw_seed);
        let settings = Settings { chunk_size: 8_192, removes_source_files: true, ..fast(NAME, &password) };
        let outcome =
            run(&staging, &out, "Same", &settings, &mut TestHost::new(seed), |folder, _| !make_tree(folder).is_empty());
        let Outcome::Exported(path) = outcome else { panic!("{outcome:?}") };
        results.push((path, password));
    }
    assert_ne!(results[0].1, results[1].1);
    assert_ne!(results[0].0, results[1].0);
    let first = decrypt_export(&results[0].0, &results[0].1).expect("first decrypt");
    let second = decrypt_export(&results[1].0, &results[1].1).expect("second decrypt");
    assert_ne!(first.config.salt, second.config.salt);
    assert_ne!(first.config.export_hex, second.config.export_hex);
    let first_ids: BTreeSet<String> = chunk_files(&results[0].0).into_keys().collect();
    let second_ids: BTreeSet<String> = chunk_files(&results[1].0).into_keys().collect();
    assert!(first_ids.is_disjoint(&second_ids));
    assert_eq!(decrypt_export(&results[0].0, &results[1].1).err(), Some(DecryptError::WrongPassword));
    assert_eq!(decrypt_export(&results[1].0, &results[0].1).err(), Some(DecryptError::WrongPassword));
}

#[test]
fn empty_export_still_opens() {
    let work = Folder::new("empty");
    let source = work.folder("staging/Empty");
    let out = work.folder("out");
    let password = random_password(109);
    let path = write(&source, &out, &fast(NAME, &password), &mut TestHost::new(209)).expect("export");
    let decrypted = decrypt_export(&path, &password).expect("decrypt");
    assert!(decrypted.files.is_empty());
    assert_eq!(decrypted.entry, None);
    assert!(decrypted.unreferenced.is_empty());
}

#[test]
fn job_export_and_deep_folders_round_trip() {
    let work = Folder::new("job-deep");
    let staging = work.path().join("ExportStaging.noindex");
    let out = work.folder("Downloads");
    let password = random_password(110);
    let settings = Settings { chunk_size: 8_192, removes_source_files: true, ..fast(NAME, &password) };
    let mut expected = BTreeMap::new();
    let outcome = run(&staging, &out, "ChatExport_Test", &settings, &mut TestHost::new(210), |folder, _| {
        make_tree(folder);
        put(folder, "photos/passport_scan_holiday.pdf", b"passport payload");
        expected = read_tree(folder);
        !expected.is_empty()
    });
    let Outcome::Exported(path) = outcome else { panic!("{outcome:?}") };
    let decrypted = decrypt_export(&path, &password).expect("decrypt job");
    assert_eq!(decrypted.files, expected);
    assert!(decrypted.files.contains_key("photos/passport_scan_holiday.pdf"));

    let mut deep = work.folder("deep-source");
    for _ in 0..6 {
        deep.push(format!("{}x", "long folder ".repeat(5)));
    }
    fs::create_dir_all(&deep).expect("deep");
    make_tree(&deep);
    let deep_expected = read_tree(&deep);
    assert!(deep.as_os_str().len() > 260);
    let deep_out = work.folder("deep-out");
    let deep_settings = Settings { removes_source_files: true, ..fast(NAME, &password) };
    let deep_path = write(&deep, &deep_out, &deep_settings, &mut TestHost::new(211)).expect("deep export");
    let deep_decrypted = decrypt_export(&deep_path, &password).expect("deep decrypt");
    assert_eq!(deep_decrypted.files, deep_expected);
    assert!(files(&deep).is_empty());
}
