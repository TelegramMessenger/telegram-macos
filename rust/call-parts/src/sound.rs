use std::collections::HashSet;
use telegram_characters::canonical;
use telegram_isolated_payload::Reader;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Voice<'a> {
    pub source: u32,
    pub start: u32,
    pub samples: &'a [u8],
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Sound<'a> {
    pub milliseconds: u32,
    pub video_channels: Vec<(&'a str,i32)>,
    pub voices: Vec<Voice<'a>>,
}

impl<'a> Sound<'a> {
    pub fn read(bytes: &'a [u8]) -> Option<Self> {
        let mut r = Reader(bytes);
        let milliseconds = u32::from_be_bytes(r.take()?);
        if milliseconds > 60_000 { return None; }
        let count = r.count(32)?;
        if count > r.0.len()/8 { return None; }
        let mut video_channels = Vec::with_capacity(count);
        let mut names = HashSet::with_capacity(count);
        for _ in 0..count {
            let name = r.text(255)?;
            let channel = r.i32()?;
            if !(1..=32).contains(&channel) { return None; }
            if names.insert(canonical(name)) { video_channels.push((name,channel)); }
        }
        let count = r.count(256)?;
        if count > r.0.len()/12 { return None; }
        let mut voices = Vec::with_capacity(count);
        for _ in 0..count {
            let source = u32::from_be_bytes(r.take()?);
            let start = u32::from_be_bytes(r.take()?);
            let max = 48_000u32.checked_sub(start)? as usize * 2;
            let samples = r.bytes(max)?;
            if samples.len()%2 != 0 { return None; }
            voices.push(Voice { source,start,samples });
        }
        r.end(Self {milliseconds,video_channels,voices})
    }
}
