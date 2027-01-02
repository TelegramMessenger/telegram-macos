use loom_asset_values::{self as codec, Items, Limits, Value, Values};

pub const MAX_HEADER_BYTES: usize = 4 << 20;
pub const MAX_BLOB_BYTES: usize = 4 << 20;
pub const MAX_FIELDS: usize = 16;
const LIMITS: Limits = Limits::STORE_REGISTRY;

#[derive(Debug, PartialEq, Eq, Clone, Copy)]
pub enum WireError {
    TooLarge,
    Malformed,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Message(&'static str);

impl Message {
    pub const ALL: [Self; 17] = [
        Self("hello"),
        Self("document"),
        Self("diagnostic"),
        Self("emit"),
        Self("complete"),
        Self("reply"),
        Self("theme"),
        Self("probe"),
        Self("tap"),
        Self("quit"),
        Self("ready"),
        Self("subscribe"),
        Self("unsubscribe"),
        Self("call"),
        Self("cancel"),
        Self("probeResult"),
        Self("log"),
    ];

    pub fn named(name: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|m| m.0 == name)
    }

    pub fn from_index(index: u8) -> Option<Self> {
        Self::ALL.get(usize::from(index)).copied()
    }

    pub fn index(self) -> Option<u8> {
        Self::ALL.iter().position(|&m| m == self).and_then(|i| u8::try_from(i).ok())
    }

    pub fn name(self) -> &'static str {
        self.0
    }

    pub fn from_telegram(self) -> bool {
        matches!(
            self.0,
            "hello" | "document" | "diagnostic" | "emit" | "complete" | "reply" | "theme" | "probe" | "tap" | "quit"
        )
    }
}

pub struct Fields<'a>(Items<'a>);

impl<'a> Fields<'a> {
    pub fn get(&self, key: &str) -> Option<Value<'a>> {
        self.0.clone().find(|(k, _)| loom_strings::equal(k, key)).map(|(_, value)| value)
    }

    pub fn int(&self, key: &str) -> Option<i64> {
        match self.get(key)? {
            Value::Int(n) => Some(n),
            Value::Double(n) if n.abs() < 9.2e18 => Some(n as i64),
            Value::Bool(b) => Some(i64::from(b)),
            Value::String(s) => s.parse().ok(),
            _ => None,
        }
    }

    pub fn string(&self, key: &str) -> Option<&'a str> {
        if let Value::String(s) = self.get(key)? { Some(s) } else { None }
    }

    pub fn list(&self, key: &str) -> Option<Items<'a>> {
        if let Value::List(items) = self.get(key)? { Some(items) } else { None }
    }

    pub fn boolean(&self, key: &str) -> Option<bool> {
        if let Value::Bool(b) = self.get(key)? { Some(b) } else { None }
    }
}

fn parts(payload: &[u8]) -> Option<(Message, Fields<'_>)> {
    let Value::Record(mut record) = codec::decode(payload, LIMITS)?.root() else { return None };
    let ("f", Value::Record(fields)) = record.next()? else { return None };
    let ("m", Value::String(name)) = record.next()? else { return None };
    if record.next().is_some() || fields.clone().count() > MAX_FIELDS {
        return None;
    }
    Some((Message::named(name)?, Fields(fields)))
}

#[derive(Debug)]
pub struct Frame {
    pub message: Message,
    pub blob: Vec<u8>,
    payload: Vec<u8>,
}

impl Frame {
    pub fn fields(&self) -> Option<Fields<'_>> {
        Some(parts(&self.payload)?.1)
    }

    pub fn fields_bytes(&self) -> Option<Vec<u8>> {
        let saved = codec::save(codec::decode(&self.payload, LIMITS)?, MAX_HEADER_BYTES).ok()?;
        let end = saved.len().checked_sub(4 + self.message.name().len())?;
        saved.get(4..end).map(<[u8]>::to_vec)
    }

    pub fn decode(header: &[u8], blob: &[u8]) -> Result<Self, WireError> {
        if header.len() > MAX_HEADER_BYTES || blob.len() > MAX_BLOB_BYTES {
            return Err(WireError::TooLarge);
        }
        let payload = codec::store(header, false, LIMITS).ok_or(WireError::Malformed)?;
        let (message, _) = parts(&payload).ok_or(WireError::Malformed)?;
        Ok(Self { message, payload, blob: blob.to_vec() })
    }
}

pub fn with_fields<R>(fields_bytes: &[u8], run: impl FnOnce(Option<Fields<'_>>) -> R) -> R {
    let Some(payload) = codec::store(fields_bytes, false, LIMITS) else {
        return run(None);
    };
    let Some(decoded) = codec::decode(&payload, LIMITS) else {
        return run(None);
    };
    match decoded.root() {
        Value::Record(items) => run(Some(Fields(items))),
        _ => run(None),
    }
}

pub fn encode_fields(message: Message, fields_bytes: &[u8], blob: &[u8]) -> Result<Vec<u8>, WireError> {
    let payload = codec::store(fields_bytes, false, LIMITS).ok_or(WireError::Malformed)?;
    let values = codec::decode(&payload, LIMITS).ok_or(WireError::Malformed)?;
    encode(message, values, blob)
}

pub fn encode(message: Message, fields: Values<'_>, blob: &[u8]) -> Result<Vec<u8>, WireError> {
    let Value::Record(items) = fields.root() else { return Err(WireError::Malformed) };
    if items.count() > MAX_FIELDS || blob.len() > MAX_BLOB_BYTES {
        return Err(WireError::TooLarge);
    }
    let name = message.name().as_bytes();
    let bytes = codec::save(fields, MAX_HEADER_BYTES).map_err(|e| match e {
        codec::Refusal::Quota => WireError::TooLarge,
        codec::Refusal::Value => WireError::Malformed,
    })?;
    let header_len = 8 + bytes.len() + name.len();
    if header_len > MAX_HEADER_BYTES {
        return Err(WireError::TooLarge);
    }
    let mut out = Vec::with_capacity(8 + header_len + blob.len());
    out.extend_from_slice(&(header_len as u32).to_le_bytes());
    out.extend_from_slice(&(blob.len() as u32).to_le_bytes());
    out.extend_from_slice(&[7, 2, 1, b'f']);
    out.extend_from_slice(&bytes);
    out.extend_from_slice(&[1, b'm', 5, name.len() as u8]);
    out.extend_from_slice(name);
    codec::store(&out[8..], false, LIMITS).ok_or(WireError::Malformed)?;
    out.extend_from_slice(blob);
    Ok(out)
}

#[derive(Default)]
pub struct Reader {
    buffer: Vec<u8>,
}

impl Reader {
    pub fn append(&mut self, mut input: &[u8]) -> Result<Vec<Frame>, WireError> {
        let mut frames = Vec::new();
        while !input.is_empty() {
            if !self.buffer.is_empty() && self.buffer.len() < 8 {
                let take = input.len().min(8 - self.buffer.len());
                self.buffer.extend_from_slice(&input[..take]);
                input = &input[take..];
            }
            let prefix = if self.buffer.is_empty() { input } else { &self.buffer };
            let Some(&[a, b, c, d, e, f, g, h]) = prefix.first_chunk() else {
                self.buffer.extend_from_slice(input);
                break;
            };
            let header = u32::from_le_bytes([a, b, c, d]) as usize;
            let blob = u32::from_le_bytes([e, f, g, h]) as usize;
            if !(1..=MAX_HEADER_BYTES).contains(&header) || blob > MAX_BLOB_BYTES {
                self.buffer.clear();
                return Err(WireError::TooLarge);
            }
            let total = 8 + header + blob;
            let bytes = if self.buffer.is_empty() && input.len() >= total {
                let (frame, rest) = input.split_at(total);
                input = rest;
                frame
            } else {
                let take = input.len().min(total - self.buffer.len());
                self.buffer.extend_from_slice(&input[..take]);
                input = &input[take..];
                if self.buffer.len() < total {
                    break;
                }
                &self.buffer
            };
            let frame = Frame::decode(&bytes[8..8 + header], &bytes[8 + header..]);
            self.buffer.clear();
            frames.push(frame?);
        }
        Ok(frames)
    }
}
