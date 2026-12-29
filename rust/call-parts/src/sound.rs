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
    pub video_channels: Vec<(&'a str, i32)>,
    pub voices: Vec<Voice<'a>>,
}

fn channel<'a>(r: &mut Reader<'a>) -> Option<(&'a str, i32)> {
    let name = r.text(255)?;
    let value = r.i32()?;
    (1..=32).contains(&value).then_some((name, value))
}

fn voice<'a>(r: &mut Reader<'a>) -> Option<Voice<'a>> {
    let source = u32::from_be_bytes(r.take()?);
    let start = u32::from_be_bytes(r.take()?);
    let max = 48_000u32.checked_sub(start)? as usize * 2;
    let samples = r.bytes(max)?;
    (samples.len() % 2 == 0).then_some(Voice { source, start, samples })
}

fn read<'a, C, V>(
    bytes: &'a [u8],
    channels: impl FnOnce(usize, &mut Reader<'a>) -> Option<C>,
    voices: impl FnOnce(usize, &mut Reader<'a>) -> Option<V>,
) -> Option<(u32, C, V)> {
    let mut r = Reader(bytes);
    let milliseconds = u32::from_be_bytes(r.take()?);
    if milliseconds > 60_000 {
        return None;
    }
    let count = r.count(32)?;
    if count > r.0.len() / 8 {
        return None;
    }
    let channels = channels(count, &mut r)?;
    let count = r.count(256)?;
    if count > r.0.len() / 12 {
        return None;
    }
    let voices = voices(count, &mut r)?;
    r.end((milliseconds, channels, voices))
}

impl<'a> Sound<'a> {
    pub fn read(bytes: &'a [u8]) -> Option<Self> {
        let (milliseconds, video_channels, voices) = read(bytes, |count, r| {
            let mut video_channels = Vec::with_capacity(count);
            let mut names = HashSet::with_capacity(count);
            for _ in 0..count {
                let (name, value) = channel(r)?;
                if names.insert(canonical(name)) {
                    video_channels.push((name, value));
                }
            }
            Some(video_channels)
        }, |count, r| {
            let mut voices = Vec::with_capacity(count);
            for _ in 0..count {
                voices.push(voice(r)?);
            }
            Some(voices)
        })?;
        Some(Self { milliseconds, video_channels, voices })
    }

    pub fn validates(bytes: &[u8]) -> bool {
        read(bytes, |count, r| {
            for _ in 0..count { channel(r)?; }
            Some(())
        }, |count, r| {
            for _ in 0..count { voice(r)?; }
            Some(())
        }).is_some()
    }
}
