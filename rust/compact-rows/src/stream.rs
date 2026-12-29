use std::collections::HashMap;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    RestartOutOfRange,
    RangeOverflow,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Reveal {
    pub from: i64,
    pub to: i64,
    pub duration: f64,
    pub restart: i64,
}

#[derive(Clone, Copy, Debug)]
pub struct Range {
    pub location: i64,
    pub length: i64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Window {
    from: i64,
    to: i64,
    start: f64,
    duration: f64,
}

impl Window {
    fn shown(self, time: f64) -> i64 {
        let fraction = ((time - self.start) / self.duration).clamp(0.0, 1.0);
        self.from + ((self.to - self.from) as f64 * fraction) as i64
    }

    pub fn reveal(self, time: f64) -> Result<Option<Reveal>, Refusal> {
        let remaining = self.start + self.duration - time;
        if remaining <= 0.0 || remaining.is_nan() {
            return Ok(None);
        }
        let millis = self.start * 1000.0;
        if !(i64::MIN as f64..-(i64::MIN as f64)).contains(&millis) {
            return Err(Refusal::RestartOutOfRange);
        }
        Ok(Some(Reveal {
            from: self.shown(time),
            to: self.to,
            duration: remaining,
            restart: millis as i64 & 0x7fff_ffff,
        }))
    }

    pub fn blocks(self, ranges: &[Range], time: f64) -> Result<Vec<Option<Reveal>>, Refusal> {
        let Some(whole) = self.reveal(time)? else {
            return Ok(vec![None; ranges.len()]);
        };
        let mut blocks = Vec::with_capacity(ranges.len());
        for range in ranges {
            let local = |index: i64| {
                index.checked_sub(range.location).map(|n| n.min(range.length).max(0)).ok_or(Refusal::RangeOverflow)
            };
            let from = local(whole.from)?;
            let to = local(whole.to)?;
            blocks.push((to > from).then_some(Reveal { from, to, ..whole }));
        }
        Ok(blocks)
    }
}

#[derive(Default)]
struct Track {
    text: String,
    window: Option<Window>,
    order: u64,
}

fn utf16_len(text: &str) -> i64 {
    if text.is_ascii() { return text.len() as i64; }
    text.bytes()
        .map(|b| match b {
            0x80..=0xbf => 0,
            0xf0.. => 2,
            _ => 1,
        })
        .sum()
}

fn reusable_prefix(old: &str, new: &str) -> usize {
    const BLOCK: usize = 64;
    let blocks = old.as_bytes().chunks_exact(BLOCK).zip(new.as_bytes().chunks_exact(BLOCK));
    let mut start = blocks.take_while(|(a, b)| a == b).count() * BLOCK;
    if new.as_bytes()[start..].starts_with(&old.as_bytes()[start..]) {
        return old.len();
    }
    while !new.is_char_boundary(start) {
        start -= 1;
    }
    start
}

pub fn prefix_and_length(old: &str, new: &str) -> (i64, i64) {
    let start = reusable_prefix(old, new);
    let base = utf16_len(&new[..start]);
    let tail = &new[start..];
    let prefix = base + old[start..].encode_utf16().zip(tail.encode_utf16()).take_while(|(a,b)| a == b).count() as i64;
    (prefix, base + utf16_len(tail))
}

pub fn map_prefix(old_len: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 16 || input.len() > i64::MAX as usize { return false; }
    let Some((old,new)) = usize::try_from(old_len).ok().and_then(|n| input.split_at_checked(n)) else { return false; };
    let (Ok(old), Ok(new)) = (std::str::from_utf8(old), std::str::from_utf8(new)) else { return false; };
    let (prefix,len)=prefix_and_length(old,new);
    output[..8].copy_from_slice(&prefix.to_le_bytes());
    output[8..].copy_from_slice(&len.to_le_bytes());
    true
}

#[derive(Default)]
pub struct Tracks {
    tracks: HashMap<u64, Track>,
    order: u64,
}

impl Tracks {
    pub fn begin(&mut self, key: u64, now: f64) {
        const CAPACITY: usize = 32;
        if self.tracks.contains_key(&key) {
            return;
        }
        self.order += 1;
        self.tracks.insert(key, Track { order: self.order, ..Track::default() });
        if self.tracks.len() <= CAPACITY {
            return;
        }
        let mut finished: Vec<_> = self
            .tracks
            .iter()
            .filter(|&(&id, track)| id != key && track.window.is_none_or(|w| now >= w.start + w.duration))
            .map(|(&id, track)| (track.order, id))
            .collect();
        finished.sort_unstable();
        for (_, id) in finished.into_iter().take(self.tracks.len() - CAPACITY) {
            self.tracks.remove(&id);
        }
    }

    pub fn update(
        &mut self,
        key: u64,
        text: &str,
        now: f64,
        swift_equal: impl FnOnce(&str, &str) -> bool,
    ) -> Option<Window> {
        let track = self.tracks.get_mut(&key)?;
        if swift_equal(&track.text, text) {
            return track.window;
        }
        let start = reusable_prefix(&track.text, text);
        let old = &track.text[start..];
        let tail = &text[start..];
        let base = match track.window {
            Some(w) if start > old.len() => w.to - utf16_len(old),
            _ => utf16_len(&text[..start]),
        };
        let prefix = base + old.encode_utf16().zip(tail.encode_utf16()).take_while(|(a, b)| a == b).count() as i64;
        let to = base + utf16_len(tail);
        let from = prefix.min(track.window.map_or(0, |w| w.shown(now)));
        track.text.truncate(start);
        track.text.push_str(tail);
        let gap = to - from;
        track.window = (gap > 0).then(|| Window { from, to, start: now, duration: (gap as f64 / 80.0).min(0.25) });
        self.order += 1;
        track.order = self.order;
        track.window
    }
}
