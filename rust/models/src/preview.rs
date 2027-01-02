use crate::Limits;
use std::collections::HashMap;

pub const PAGE_BYTES: u64 = 1 << 20;
pub const HEADER_BYTES: usize = 12;
const PAGES_ON_THE_WAY: u64 = 2;
const MOST_REPLY_BYTES_PER_REQUEST: u64 = 128 << 20;
const MOST_FORMAT_BYTES: usize = 4;
const FAILURE_WINDOW_SECONDS: f64 = 60.0;
const MOST_FAILURES: usize = 8;

pub const FORMATS: [&str; 9] = ["gltf", "glb", "usdz", "usd", "usda", "usdc", "obj", "stl", "ply"];
const PLUGIN_FORMATS: [&str; 4] = ["usdz", "obj", "glb", "gltf"];

pub fn file_format(extension: &[u8], mime: &[u8]) -> Option<&'static str> {
    if !extension.is_empty() {
        return FORMATS.into_iter().find(|&name| !matches!(name, "gltf" | "glb") && name.as_bytes() == extension);
    }
    Some(match mime {
        b"model/vnd.usdz+zip" => "usdz",
        b"model/vnd.pixar.usd" | b"model/usd" => "usd",
        b"model/obj" => "obj",
        b"model/stl" | b"model/x.stl-binary" | b"model/x.stl-ascii" | b"application/sla" | b"application/vnd.ms-pki.stl" => "stl",
        b"model/ply" | b"application/ply" => "ply",
        _ => return None,
    })
}

pub fn format_limits(trust: u32, format: &[u8]) -> Option<Limits> {
    let (limits, formats): (Limits, &[&str]) = match trust {
        1 => (Limits::STANDARD, &FORMATS),
        2 => (Limits::PLUGIN, &PLUGIN_FORMATS),
        _ => return None,
    };
    formats.iter().any(|known| known.as_bytes() == format).then_some(limits)
}

fn word(bytes: &[u8], at: usize) -> Option<u32> {
    Some(u32::from_be_bytes(bytes.get(at..at.checked_add(4)?)?.try_into().ok()?))
}

pub fn check_request(message: &[u8]) -> Option<u32> {
    let trust = word(message, 0)?;
    let length = usize::try_from(word(message, 4)?).ok().filter(|length| *length <= MOST_FORMAT_BYTES)?;
    let format = message.get(8..8 + length)?;
    let count = u64::from(word(message, 8 + length)?);
    let limits = format_limits(trust, format)?;
    if message.len() != 12 + length || count == 0 || count > limits.max_file_size {
        return None;
    }
    u32::try_from((limits.max_payload_bytes as u64).min(MOST_REPLY_BYTES_PER_REQUEST)).ok()
}

pub fn check_page(header: &[u8], size: u64, received: u64, total: Option<u64>, maximum: u64) -> Option<u64> {
    if header.len() != HEADER_BYTES {
        return None;
    }
    let offset = u64::from(word(header, 0)?);
    let count = u64::from(word(header, 4)?);
    let declared = u64::from(word(header, 8)?);
    let is_next = offset == received && offset < count && count <= maximum && total.is_none_or(|total| total == count);
    (is_next && declared == size && size == PAGE_BYTES.min(count - offset)).then_some(count)
}

pub fn next_page(offset: u64, done: u64, total: Option<u64>) -> Option<(u32, bool)> {
    if total.is_some_and(|total| offset >= total) {
        return None;
    }
    let limit = total.map_or(1, |total| total.min(done.saturating_add(PAGES_ON_THE_WAY * PAGE_BYTES)));
    let length = total.map_or(PAGE_BYTES, |total| PAGE_BYTES.min(total - offset));
    Some((u32::try_from(length).ok()?, offset < limit))
}

pub struct Admission {
    most_requests: u64,
    most_bytes: u64,
    bytes: u64,
    last: u64,
    tickets: HashMap<u64, u64>,
    failures: Vec<f64>,
}

impl Admission {
    pub fn new(most_requests: u64, most_bytes: u64) -> Self {
        Self { most_requests, most_bytes, bytes: 0, last: 0, tickets: HashMap::new(), failures: Vec::new() }
    }

    pub fn take(&mut self) -> Option<u64> {
        if self.tickets.len() as u64 >= self.most_requests {
            return None;
        }
        self.last += 1;
        self.tickets.insert(self.last, 0);
        Some(self.last)
    }

    pub fn reserve(&mut self, ticket: u64, count: u64) -> bool {
        let free = self.most_bytes - self.bytes;
        match self.tickets.get_mut(&ticket) {
            Some(held) if *held == 0 && count > 0 && count <= MOST_REPLY_BYTES_PER_REQUEST && count <= free => {
                *held = count;
                self.bytes += count;
                true
            }
            _ => false,
        }
    }

    pub fn finish(&mut self, ticket: u64) {
        if let Some(held) = self.tickets.remove(&ticket) {
            self.bytes -= held;
        }
    }

    pub fn record_failure(&mut self, now: f64) -> &[f64] {
        self.failures.retain(|failure| is_recent(now, failure));
        if self.failures.len() == MOST_FAILURES {
            self.failures.remove(0);
        }
        self.failures.push(now);
        &self.failures
    }

    pub fn allows_connection(&self, now: f64) -> bool {
        self.failures.iter().filter(|failure| is_recent(now, failure)).count() < MOST_FAILURES
    }
}

fn is_recent(now: f64, failure: &f64) -> bool {
    now - failure < FAILURE_WINDOW_SECONDS
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Failure {
    HostileReply,
    Timeout,
    Crash,
    Other,
}

pub fn blames_file(failure: Failure, has_whole_file: bool) -> bool {
    failure == Failure::HostileReply || has_whole_file && matches!(failure, Failure::Timeout | Failure::Crash)
}
