/// Swift recurses without a limit; a palette file is four levels deep.
const DEPTH: usize = 128;

pub enum Json {
    String(String),
    Bool(bool),
    Array(Vec<Json>),
    Object(Vec<(String, Json)>),
}

impl Json {
    pub fn string(&self) -> Option<&str> {
        match self {
            Json::String(text) => Some(text),
            _ => None,
        }
    }
}

pub fn parse(bytes: &[u8]) -> Result<Json, String> {
    let mut reader = Reader { bytes, index: 0 };
    let value = reader.value(0)?;
    reader.skip_space();
    if reader.index != bytes.len() {
        return Err(reader.failure());
    }
    Ok(value)
}

pub fn hex_digit(byte: u8) -> Option<u32> {
    char::from(byte).to_digit(16)
}

struct Reader<'a> {
    bytes: &'a [u8],
    index: usize,
}

impl Reader<'_> {
    fn failure(&self) -> String {
        format!("json at byte {}", self.index)
    }

    fn peek(&self) -> Option<u8> {
        self.bytes.get(self.index).copied()
    }

    fn value(&mut self, depth: usize) -> Result<Json, String> {
        self.skip_space();
        match self.peek().ok_or_else(|| self.failure())? {
            b'{' | b'[' if depth == DEPTH => Err(self.failure()),
            b'{' => {
                self.index += 1;
                let mut members = Vec::new();
                while self.next(b'}', members.is_empty())? {
                    self.skip_space();
                    let key = self.string()?;
                    self.skip_space();
                    self.expect(b':')?;
                    members.push((key, self.value(depth + 1)?));
                }
                Ok(Json::Object(members))
            }
            b'[' => {
                self.index += 1;
                let mut items = Vec::new();
                while self.next(b']', items.is_empty())? {
                    items.push(self.value(depth + 1)?);
                }
                Ok(Json::Array(items))
            }
            b'"' => Ok(Json::String(self.string()?)),
            _ if self.consume(b"true") => Ok(Json::Bool(true)),
            _ if self.consume(b"false") => Ok(Json::Bool(false)),
            _ => Err(self.failure()),
        }
    }

    fn skip_space(&mut self) {
        while matches!(self.peek(), Some(b' ' | b'\n' | b'\r' | b'\t')) {
            self.index += 1;
        }
    }

    fn next(&mut self, closing: u8, first: bool) -> Result<bool, String> {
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

    fn expect(&mut self, byte: u8) -> Result<(), String> {
        if self.peek() != Some(byte) {
            return Err(self.failure());
        }
        self.index += 1;
        Ok(())
    }

    fn consume(&mut self, word: &[u8]) -> bool {
        let found = self.bytes[self.index..].starts_with(word);
        if found {
            self.index += word.len();
        }
        found
    }

    fn plain(&self) -> usize {
        let rest = &self.bytes[self.index..];
        rest.iter().position(|&byte| byte == b'"' || byte == b'\\' || byte < 0x20).unwrap_or(rest.len())
    }

    fn string(&mut self) -> Result<String, String> {
        self.expect(b'"')?;
        let start = self.index;
        self.index += self.plain();
        let mut text = self.bytes[start..self.index].to_vec();
        while let Some(byte) = self.peek() {
            self.index += 1;
            match byte {
                b'"' => {
                    return Ok(String::from_utf8(text)
                        .unwrap_or_else(|error| String::from_utf8_lossy(error.as_bytes()).into_owned()));
                }
                b'\\' => {
                    let character = self.escape()?;
                    text.extend_from_slice(character.encode_utf8(&mut [0; 4]).as_bytes());
                }
                0..0x20 => return Err(self.failure()),
                _ => text.push(byte),
            }
        }
        Err(self.failure())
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
