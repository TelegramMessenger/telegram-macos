pub const MAX_REPLY_BYTES: usize = 32 << 20;
pub const MAX_OPS_PER_BATCH: usize = 200_000;
pub const MAX_DIAGNOSTICS: usize = 64;
pub const MAX_DIAGNOSTIC_BYTES: usize = 4096;
const MAX_FIELDS: usize = 4;
const MAGIC: u32 = 0x3152_5657;
const ABSENT: u32 = u32::MAX;

#[derive(Debug, Default, PartialEq)]
pub struct Reply<S = String> {
    pub text: Option<S>,
    pub canvas_ids: Option<Vec<i64>>,
    pub canvas_keys: Option<Vec<i64>>,
    pub nodes: i64,
    pub stopped: Option<S>,
    pub cpu_ms: f64,
    pub diagnostics: Vec<Vec<S>>,
}

pub fn encode<S: AsRef<str>>(reply: &Reply<S>) -> Vec<u8> {
    write(reply).unwrap_or_default()
}

fn write<S: AsRef<str>>(reply: &Reply<S>) -> Option<Vec<u8>> {
    let mut out = Vec::with_capacity(size(reply).min(MAX_REPLY_BYTES));
    out.extend_from_slice(&MAGIC.to_le_bytes());
    out.extend_from_slice(&reply.nodes.to_le_bytes());
    out.extend_from_slice(&reply.cpu_ms.to_bits().to_le_bytes());
    put_text(&mut out, reply.text.as_ref().map(S::as_ref), MAX_REPLY_BYTES)?;
    put_text(&mut out, reply.stopped.as_ref().map(S::as_ref), MAX_DIAGNOSTIC_BYTES)?;
    put_numbers(&mut out, reply.canvas_ids.as_deref())?;
    put_numbers(&mut out, reply.canvas_keys.as_deref())?;
    if reply.diagnostics.len() > MAX_DIAGNOSTICS {
        return None;
    }
    out.extend_from_slice(&(reply.diagnostics.len() as u32).to_le_bytes());
    for diagnostic in &reply.diagnostics {
        if diagnostic.len() > MAX_FIELDS {
            return None;
        }
        out.extend_from_slice(&(diagnostic.len() as u32).to_le_bytes());
        for field in diagnostic {
            put_text(&mut out, Some(field.as_ref()), MAX_DIAGNOSTIC_BYTES)?;
        }
    }
    Some(out)
}

fn size<S: AsRef<str>>(reply: &Reply<S>) -> usize {
    let text = |text: &Option<S>| 4 + text.as_ref().map_or(0, |t| t.as_ref().len());
    let numbers = |numbers: &Option<Vec<i64>>| 4 + numbers.as_ref().map_or(0, |n| n.len().min(MAX_OPS_PER_BATCH) * 8);
    let fields = reply.diagnostics.iter().take(MAX_DIAGNOSTICS).flat_map(|d| d.iter().take(MAX_FIELDS));
    let diagnostics = fields.map(|field| 4 + field.as_ref().len().min(MAX_DIAGNOSTIC_BYTES)).sum::<usize>();
    24 + text(&reply.text)
        + text(&reply.stopped)
        + numbers(&reply.canvas_ids)
        + numbers(&reply.canvas_keys)
        + 4 * reply.diagnostics.len().min(MAX_DIAGNOSTICS)
        + diagnostics
}

fn put_text(out: &mut Vec<u8>, text: Option<&str>, maximum: usize) -> Option<()> {
    let Some(text) = text else {
        out.extend_from_slice(&ABSENT.to_le_bytes());
        return Some(());
    };
    if text.len() > maximum || text.len() + out.len() + 4 > MAX_REPLY_BYTES {
        return None;
    }
    out.extend_from_slice(&(text.len() as u32).to_le_bytes());
    out.extend_from_slice(text.as_bytes());
    Some(())
}

fn put_numbers(out: &mut Vec<u8>, numbers: Option<&[i64]>) -> Option<()> {
    let Some(numbers) = numbers else {
        out.extend_from_slice(&ABSENT.to_le_bytes());
        return Some(());
    };
    let room = (MAX_REPLY_BYTES as i64 - out.len() as i64 - 4) / 8;
    if numbers.len() > MAX_OPS_PER_BATCH || numbers.len() as i64 > room {
        return None;
    }
    out.extend_from_slice(&(numbers.len() as u32).to_le_bytes());
    let start = out.len();
    out.resize(start + numbers.len() * 8, 0);
    for (bytes, number) in out[start..].as_chunks_mut::<8>().0.iter_mut().zip(numbers) {
        *bytes = number.to_le_bytes();
    }
    Some(())
}

pub fn decode(bytes: &[u8], maximum: usize) -> Option<Reply<&str>> {
    if bytes.len() > maximum.min(MAX_REPLY_BYTES) {
        return None;
    }
    let mut rest = Reader(bytes);
    if u32::from_le_bytes(rest.take()?) != MAGIC {
        return None;
    }
    let nodes = i64::from_le_bytes(rest.take()?);
    let cpu_ms = f64::from_bits(u64::from_le_bytes(rest.take()?));
    let text = rest.text(MAX_REPLY_BYTES)?;
    let stopped = rest.text(MAX_DIAGNOSTIC_BYTES)?;
    let canvas_ids = rest.numbers()?;
    let canvas_keys = rest.numbers()?;
    let count = rest.count(MAX_DIAGNOSTICS)?;
    let mut diagnostics = Vec::with_capacity(count);
    for _ in 0..count {
        let fields = rest.count(MAX_FIELDS)?;
        let mut item = Vec::with_capacity(fields);
        for _ in 0..fields {
            item.push(rest.text(MAX_DIAGNOSTIC_BYTES)??);
        }
        diagnostics.push(item);
    }
    rest.0.is_empty().then_some(Reply { text, canvas_ids, canvas_keys, nodes, stopped, cpu_ms, diagnostics })
}

struct Reader<'a>(&'a [u8]);

impl<'a> Reader<'a> {
    fn take<const N: usize>(&mut self) -> Option<[u8; N]> {
        let (head, rest) = self.0.split_first_chunk::<N>()?;
        self.0 = rest;
        Some(*head)
    }

    fn slice(&mut self, length: usize) -> Option<&'a [u8]> {
        let (head, rest) = self.0.split_at_checked(length)?;
        self.0 = rest;
        Some(head)
    }

    fn count(&mut self, maximum: usize) -> Option<usize> {
        let count = u32::from_le_bytes(self.take()?) as usize;
        (count <= maximum).then_some(count)
    }

    fn text(&mut self, maximum: usize) -> Option<Option<&'a str>> {
        let size = u32::from_le_bytes(self.take()?);
        if size == ABSENT {
            return Some(None);
        }
        if size as usize > maximum {
            return None;
        }
        let bytes = self.slice(size as usize)?;
        let bytes = bytes.strip_prefix(b"\xEF\xBB\xBF").unwrap_or(bytes);
        Some(Some(std::str::from_utf8(bytes).ok()?))
    }

    fn numbers(&mut self) -> Option<Option<Vec<i64>>> {
        let size = u32::from_le_bytes(self.take()?);
        if size == ABSENT {
            return Some(None);
        }
        let count = size as usize;
        if count > MAX_OPS_PER_BATCH || count > self.0.len() / 8 {
            return None;
        }
        let bytes = self.slice(count * 8)?;
        Some(Some(bytes.as_chunks::<8>().0.iter().map(|&number| i64::from_le_bytes(number)).collect()))
    }
}
