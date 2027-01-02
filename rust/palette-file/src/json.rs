use std::borrow::Cow;

/// Swift recurses without a limit; a palette file is four levels deep.
const DEPTH: usize = 128;

const HEX: [i8; 256] = {
    let mut table = [-1; 256];
    let mut byte = 0usize;
    while byte < 256 {
        table[byte] = match byte as u8 {
            b'0'..=b'9' => (byte as u8 - b'0') as i8,
            b'a'..=b'f' => (byte as u8 - b'a' + 10) as i8,
            b'A'..=b'F' => (byte as u8 - b'A' + 10) as i8,
            _ => -1,
        };
        byte += 1;
    }
    table
};

pub(crate) fn hex_value(byte: u8) -> i8 {
    HEX[usize::from(byte)]
}

pub fn hex_digit(byte: u8) -> Option<u32> {
    let value = hex_value(byte);
    (value >= 0).then_some(value as u32)
}

pub(crate) struct Reader<'a> {
    bytes: &'a [u8],
    index: usize,
}

impl<'a> Reader<'a> {
    pub(crate) fn new(bytes: &'a [u8]) -> Self {
        Self { bytes, index: 0 }
    }

    pub(crate) fn failure(&self) -> String {
        format!("json at byte {}", self.index)
    }

    pub(crate) fn finish(&mut self) -> Result<(), String> {
        self.skip_space();
        if self.index != self.bytes.len() {
            return Err(self.failure());
        }
        Ok(())
    }

    pub(crate) fn peek(&self) -> Option<u8> {
        self.bytes.get(self.index).copied()
    }

    pub(crate) fn advance(&mut self) {
        self.index += 1;
    }

    pub(crate) fn skip_space(&mut self) {
        while matches!(self.peek(), Some(b' ' | b'\n' | b'\r' | b'\t')) {
            self.index += 1;
        }
    }

    pub(crate) fn next(&mut self, closing: u8, first: bool) -> Result<bool, String> {
        self.skip_space();
        if self.peek() == Some(closing) {
            self.index += 1;
            return Ok(false);
        }
        if !first {
            self.expect(b',')?;
        }
        Ok(true)
    }

    pub(crate) fn expect(&mut self, byte: u8) -> Result<(), String> {
        if self.peek() != Some(byte) {
            return Err(self.failure());
        }
        self.index += 1;
        Ok(())
    }

    pub(crate) fn consume(&mut self, word: &[u8]) -> bool {
        let found = self.bytes[self.index..].starts_with(word);
        if found {
            self.index += word.len();
        }
        found
    }

    pub(crate) fn skip_value(&mut self, depth: usize) -> Result<(), String> {
        self.skip_space();
        match self.peek().ok_or_else(|| self.failure())? {
            b'{' | b'[' if depth == DEPTH => Err(self.failure()),
            b'{' => {
                self.index += 1;
                let mut first = true;
                while self.next(b'}', first)? {
                    first = false;
                    self.skip_space();
                    self.skip_string()?;
                    self.skip_space();
                    self.expect(b':')?;
                    self.skip_value(depth + 1)?;
                }
                Ok(())
            }
            b'[' => {
                self.index += 1;
                let mut first = true;
                while self.next(b']', first)? {
                    first = false;
                    self.skip_value(depth + 1)?;
                }
                Ok(())
            }
            b'"' => self.skip_string(),
            _ if self.consume(b"true") => Ok(()),
            _ if self.consume(b"false") => Ok(()),
            _ => Err(self.failure()),
        }
    }

    fn plain(&self) -> usize {
        let rest = &self.bytes[self.index..];
        let (chunks, tail) = rest.as_chunks::<8>();
        for (chunk_index, chunk) in chunks.iter().enumerate() {
            let word = u64::from_le_bytes(*chunk);
            let low = word.wrapping_sub(0x2020_2020_2020_2020) & !word;
            let quote = word ^ 0x2222_2222_2222_2222;
            let quote = quote.wrapping_sub(0x0101_0101_0101_0101) & !quote;
            let slash = word ^ 0x5c5c_5c5c_5c5c_5c5c;
            let slash = slash.wrapping_sub(0x0101_0101_0101_0101) & !slash;
            let hit = (low | quote | slash) & 0x8080_8080_8080_8080;
            if hit != 0 {
                return chunk_index * 8 + (hit.trailing_zeros() >> 3) as usize;
            }
        }
        let base = chunks.len() * 8;
        for (offset, &byte) in tail.iter().enumerate() {
            if byte == b'"' || byte == b'\\' || byte < 0x20 {
                return base + offset;
            }
        }
        rest.len()
    }

    fn skip_string(&mut self) -> Result<(), String> {
        self.expect(b'"')?;
        loop {
            self.index += self.plain();
            let byte = self.peek().ok_or_else(|| self.failure())?;
            self.index += 1;
            match byte {
                b'"' => return Ok(()),
                b'\\' => {
                    self.escape()?;
                }
                0..0x20 => return Err(self.failure()),
                _ => {}
            }
        }
    }

    pub(crate) fn string(&mut self) -> Result<Cow<'a, str>, String> {
        self.expect(b'"')?;
        let start = self.index;
        self.index += self.plain();
        let head = &self.bytes[start..self.index];
        let next = self.peek().ok_or_else(|| self.failure())?;
        self.index += 1;
        if next == b'"' {
            return Ok(match std::str::from_utf8(head) {
                Ok(text) => Cow::Borrowed(text),
                Err(_) => Cow::Owned(String::from_utf8_lossy(head).into_owned()),
            });
        }
        if next < 0x20 {
            return Err(self.failure());
        }
        let mut text = Vec::with_capacity(head.len() + 16);
        text.extend_from_slice(head);
        let character = self.escape()?;
        text.extend_from_slice(character.encode_utf8(&mut [0; 4]).as_bytes());
        loop {
            let chunk_start = self.index;
            self.index += self.plain();
            text.extend_from_slice(&self.bytes[chunk_start..self.index]);
            let byte = self.peek().ok_or_else(|| self.failure())?;
            self.index += 1;
            match byte {
                b'"' => {
                    return Ok(Cow::Owned(
                        String::from_utf8(text)
                            .unwrap_or_else(|error| String::from_utf8_lossy(error.as_bytes()).into_owned()),
                    ));
                }
                b'\\' => {
                    let character = self.escape()?;
                    text.extend_from_slice(character.encode_utf8(&mut [0; 4]).as_bytes());
                }
                0..0x20 => return Err(self.failure()),
                _ => text.push(byte),
            }
        }
    }

    fn escape(&mut self) -> Result<char, String> {
        let byte = self.peek().ok_or_else(|| self.failure())?;
        self.index += 1;
        Ok(match byte {
            b'"' | b'\\' | b'/' => char::from(byte),
            b'n' => '\n',
            b't' => '\t',
            b'r' => '\r',
            b'b' => '\u{8}',
            b'f' => '\u{c}',
            b'u' => {
                let mut scalar = self.hex4()?;
                if (0xd800..0xdc00).contains(&scalar) && self.consume(b"\\u") {
                    let low = self.hex4()?;
                    if (0xdc00..0xe000).contains(&low) {
                        scalar = 0x10000 + ((scalar - 0xd800) << 10) + (low - 0xdc00);
                    }
                }
                char::from_u32(scalar).ok_or_else(|| self.failure())?
            }
            _ => return Err(self.failure()),
        })
    }

    fn hex4(&mut self) -> Result<u32, String> {
        let mut value = 0;
        for _ in 0..4 {
            let digit = self.peek().and_then(hex_digit).ok_or_else(|| self.failure())?;
            value = value << 4 | digit;
            self.index += 1;
        }
        Ok(value)
    }
}
