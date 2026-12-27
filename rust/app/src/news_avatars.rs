use loom_bridge::{LoomBridgeAnswer, border, find, keep};
use std::sync::Mutex;
use telegram_news_avatars::{Avatar, FeedRuns, Placed, PlacedRow, Row, place_run};

const MAX_ROWS: usize = 1 << 20;

border! {
    answer telegram_news_avatars_open = open;
}

border! {
    fill telegram_news_avatars_place = place;
    fill telegram_news_avatars_rebuild = rebuild;
    fill telegram_news_avatars_scroll = scroll;
    fill telegram_news_avatars_suspend = suspend;
}

struct Reader<'a> {
    words: &'a [[u8; 8]],
    cursor: usize,
}

impl<'a> Reader<'a> {
    fn new(input: &'a [u8]) -> Option<Self> {
        let (words, []) = input.as_chunks::<8>() else {
            return None;
        };
        Some(Self { words, cursor: 0 })
    }

    fn u64(&mut self) -> Option<u64> {
        let word = *self.words.get(self.cursor)?;
        self.cursor += 1;
        Some(u64::from_ne_bytes(word))
    }

    fn i64(&mut self) -> Option<i64> {
        self.u64().map(|v| v as i64)
    }

    fn f64(&mut self) -> Option<f64> {
        self.u64().map(f64::from_bits)
    }

    fn count(&mut self, stride: usize) -> Option<usize> {
        let count = usize::try_from(self.u64()?).ok()?;
        let remaining = self.words.len().saturating_sub(self.cursor);
        let needed = count.checked_mul(stride)?;
        (count <= MAX_ROWS && needed <= remaining).then_some(count)
    }

    fn is_empty(&self) -> bool {
        self.cursor == self.words.len()
    }
}

struct Writer<'a> {
    words: &'a mut [[u8; 8]],
    cursor: usize,
}

impl<'a> Writer<'a> {
    fn new(output: &'a mut [u8]) -> Option<Self> {
        let (words, []) = output.as_chunks_mut::<8>() else {
            return None;
        };
        Some(Self { words, cursor: 0 })
    }

    fn push(&mut self, value: u64) -> Option<()> {
        *self.words.get_mut(self.cursor)? = value.to_ne_bytes();
        self.cursor += 1;
        Some(())
    }

    fn push_f64(&mut self, value: f64) -> Option<()> {
        self.push(value.to_bits())
    }
}

fn encode_avatar(avatar: Option<Avatar>) -> (u64, f64) {
    match avatar {
        None => (0, 0.0),
        Some(Avatar::Hidden) => (1, 0.0),
        Some(Avatar::Own(x)) => (2, x),
        Some(Avatar::End(x)) => (3, x),
    }
}

pub fn open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            if !input.is_empty() {
                return None;
            }
            let state = if id == 0 {
                FeedRuns::default()
            } else {
                find::<Mutex<FeedRuns>>(id)?.lock().ok()?.clone()
            };
            Some(Mutex::new(state))
        },
    )
}

pub fn place(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(mut reader) = Reader::new(input) else {
        return false;
    };
    let Some(mut writer) = Writer::new(output) else {
        return false;
    };
    let (Some(viewport_top), Some(inset), Some(run_count)) =
        (reader.f64(), reader.f64(), reader.count(1))
    else {
        return false;
    };
    let mut rows = Vec::new();
    for _ in 0..run_count {
        let Some(row_count) = reader.count(5) else {
            return false;
        };
        rows.clear();
        rows.reserve(row_count);
        for _ in 0..row_count {
            let (
                Some(top),
                Some(height),
                Some(gallery_top),
                Some(gallery_height),
                Some(gallery_offset),
            ) = (
                reader.f64(),
                reader.f64(),
                reader.f64(),
                reader.f64(),
                reader.f64(),
            )
            else {
                return false;
            };
            rows.push(PlacedRow {
                top,
                height,
                gallery_top,
                gallery_height,
                gallery_offset,
            });
        }
        let (tag, owner, x, y) = match place_run(&rows, viewport_top, inset) {
            None => (0u64, 0u64, 0.0, 0.0),
            Some(Placed::Own(x)) => (1, 0, x, 0.0),
            Some(Placed::End(x)) => (2, 0, x, 0.0),
            Some(Placed::Pinned { owner, x, y }) => (3, owner as u64, x, y),
        };
        if writer.push(tag).is_none()
            || writer.push(owner).is_none()
            || writer.push_f64(x).is_none()
            || writer.push_f64(y).is_none()
        {
            return false;
        }
    }
    reader.is_empty()
}

pub fn rebuild(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(handle) = find::<Mutex<FeedRuns>>(id) else {
        return false;
    };
    let Some(mut reader) = Reader::new(input) else {
        return false;
    };
    let Some(mut writer) = Writer::new(output) else {
        return false;
    };
    let (Some(viewport_top), Some(inset), Some(height), Some(row_count)) =
        (reader.f64(), reader.f64(), reader.f64(), reader.count(5))
    else {
        return false;
    };
    let mut rows = Vec::with_capacity(row_count);
    for _ in 0..row_count {
        let (Some(channel), Some(h), Some(gallery_top), Some(gallery_height), Some(gallery_offset)) = (
            reader.i64(),
            reader.f64(),
            reader.f64(),
            reader.f64(),
            reader.f64(),
        ) else {
            return false;
        };
        rows.push(Row {
            height: h,
            channel: (channel != 0).then_some(channel),
            gallery_top,
            gallery_height,
            gallery_offset,
        });
    }
    if !reader.is_empty() {
        return false;
    }
    let Ok(mut state) = handle.lock() else {
        return false;
    };
    let placement = state.rebuild(rows, viewport_top, inset, height);
    if writer.push(placement.pinned.len() as u64).is_none() {
        return false;
    }
    for avatar in placement.rows {
        let (mode, x) = encode_avatar(avatar);
        if writer.push(mode).is_none() || writer.push_f64(x).is_none() {
            return false;
        }
    }
    for pinned in placement.pinned {
        if writer.push(pinned.first as u64).is_none()
            || writer.push(pinned.owner as u64).is_none()
            || writer.push_f64(pinned.x).is_none()
            || writer.push_f64(pinned.y).is_none()
        {
            return false;
        }
    }
    true
}

pub fn scroll(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(handle) = find::<Mutex<FeedRuns>>(id) else {
        return false;
    };
    let Some(mut reader) = Reader::new(input) else {
        return false;
    };
    let Some(mut writer) = Writer::new(output) else {
        return false;
    };
    let (Some(viewport_top), Some(inset), Some(height), Some(offset_count)) =
        (reader.f64(), reader.f64(), reader.f64(), reader.count(2))
    else {
        return false;
    };
    let mut offsets = Vec::with_capacity(offset_count);
    for _ in 0..offset_count {
        let (Some(index), Some(offset)) = (reader.u64(), reader.f64()) else {
            return false;
        };
        let Ok(index) = usize::try_from(index) else {
            return false;
        };
        offsets.push((index, offset));
    }
    if !reader.is_empty() {
        return false;
    }
    let Ok(mut state) = handle.lock() else {
        return false;
    };
    let placement = state.scroll(viewport_top, inset, height, &offsets);
    if writer.push(placement.updates.len() as u64).is_none()
        || writer.push(placement.pinned.len() as u64).is_none()
    {
        return false;
    }
    for update in placement.updates {
        let (mode, x) = encode_avatar(Some(update.avatar));
        let packed = mode | (u64::from(update.changed) << 8);
        if writer.push(update.index as u64).is_none()
            || writer.push(packed).is_none()
            || writer.push_f64(x).is_none()
        {
            return false;
        }
    }
    for pinned in placement.pinned {
        if writer.push(pinned.first as u64).is_none()
            || writer.push(pinned.owner as u64).is_none()
            || writer.push_f64(pinned.x).is_none()
            || writer.push_f64(pinned.y).is_none()
        {
            return false;
        }
    }
    true
}

pub fn suspend(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !input.is_empty() || !output.is_empty() {
        return false;
    }
    let Some(handle) = find::<Mutex<FeedRuns>>(id) else {
        return false;
    };
    let Ok(mut state) = handle.lock() else {
        return false;
    };
    state.suspend();
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    fn words_as_bytes(words: &[u64]) -> Vec<u8> {
        words.iter().flat_map(|w| w.to_ne_bytes()).collect()
    }

    fn word_at(bytes: &[u8], index: usize) -> u64 {
        u64::from_ne_bytes(bytes[index * 8..(index + 1) * 8].try_into().unwrap())
    }

    #[test]
    fn place_and_session_round_trip() {
        let input = words_as_bytes(&[
            101.0f64.to_bits(),
            50.0f64.to_bits(),
            1,
            3,
            100.0f64.to_bits(),
            200.0f64.to_bits(),
            100.0f64.to_bits(),
            0.0f64.to_bits(),
            0.0f64.to_bits(),
            300.0f64.to_bits(),
            300.0f64.to_bits(),
            300.0f64.to_bits(),
            0.0f64.to_bits(),
            0.0f64.to_bits(),
            600.0f64.to_bits(),
            100.0f64.to_bits(),
            600.0f64.to_bits(),
            0.0f64.to_bits(),
            0.0f64.to_bits(),
        ]);
        let mut out = vec![0u8; 4 * 8];
        assert!(place(0, &input, &mut out));
        assert_eq!(word_at(&out, 0), 3);
        assert_eq!(word_at(&out, 1), 0);
        assert_eq!(f64::from_bits(word_at(&out, 2)), 0.0);
        assert_eq!(f64::from_bits(word_at(&out, 3)), 62.0);
        assert!(!place(0, &[1, 2, 3], &mut out));
        assert!(!place(0, &input, &mut out[..8]));

        let opened = open(0, &[]);
        let text = format!("{opened:?}");
        let id: u64 = text
            .split(['{', ':', ','])
            .nth(2)
            .unwrap()
            .trim()
            .parse()
            .unwrap();
        let reb_in = words_as_bytes(&[
            0.0f64.to_bits(),
            0.0f64.to_bits(),
            300.0f64.to_bits(),
            2,
            1,
            200.0f64.to_bits(),
            40.0f64.to_bits(),
            100.0f64.to_bits(),
            0.0f64.to_bits(),
            1,
            200.0f64.to_bits(),
            40.0f64.to_bits(),
            100.0f64.to_bits(),
            0.0f64.to_bits(),
        ]);
        let mut reb_out = vec![0u8; (1 + 2 * 6) * 8];
        assert!(rebuild(id, &reb_in, &mut reb_out));
        assert_eq!(word_at(&reb_out, 0), 0);
        assert_eq!(word_at(&reb_out, 1), 2);
        assert_eq!(word_at(&reb_out, 3), 1);

        let scr_in = words_as_bytes(&[
            50.0f64.to_bits(),
            0.0f64.to_bits(),
            300.0f64.to_bits(),
            1,
            0,
            25.0f64.to_bits(),
        ]);
        let mut scr_out = vec![0u8; (2 + 2 * 7) * 8];
        assert!(scroll(id, &scr_in, &mut scr_out));
        assert_eq!(word_at(&scr_out, 0), 1);
        assert_eq!(word_at(&scr_out, 1), 1);
        assert_eq!(word_at(&scr_out, 2), 0);
        assert_eq!(word_at(&scr_out, 3), 1 | (1 << 8));
        assert_eq!(f64::from_bits(word_at(&scr_out, 7)), -25.0);

        assert!(suspend(id, &[], &mut []));
    }
}
