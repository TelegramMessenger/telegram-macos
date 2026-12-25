use crate::store::Store;
use std::io::{self, Read, Seek, SeekFrom};

pub const MAX_ITEMS: u64 = 4_194_304;
pub const MAX_PARSED: u64 = 64 << 20;
const TOP: [u8; 4] = [0; 4];

#[derive(Clone, Copy, Default)]
pub struct Total {
    done: u64,
    items: u64,
    parsed: u64,
    samples: u64,
    chunks: u64,
    joined: bool,
    each_sample: bool,
}

pub struct Limited<R> {
    inner: R,
    left: u64,
}

impl<R> Limited<R> {
    pub fn new(inner: R, checked: &Total) -> Self {
        Self { inner, left: 2 * checked.parsed + (1 << 20) }
    }
}

impl<R: Read> Read for Limited<R> {
    fn read(&mut self, out: &mut [u8]) -> io::Result<usize> {
        let allow = self.left.min(out.len() as u64) as usize;
        let count = self.inner.read(&mut out[..allow])?;
        self.left -= count as u64;
        Ok(count)
    }
}

impl<R: Seek> Seek for Limited<R> {
    fn seek(&mut self, to: SeekFrom) -> io::Result<u64> {
        self.inner.seek(to)
    }
}

pub fn fits(store: &Store, checked: &mut Total) -> bool {
    count(store, checked, MAX_ITEMS.min(store.size()))
}

fn count(store: &Store, checked: &mut Total, most: u64) -> bool {
    loop {
        if checked.items > most {
            return false;
        }
        let mut total = *checked;
        if walk(store, TOP, total.done, store.size(), &mut total).is_none() {
            return false;
        }
        if total.done == checked.done {
            return true;
        }
        *checked = total;
    }
}

fn number(store: &Store, at: u64, length: usize) -> Option<u64> {
    let mut bytes = [0; 4];
    store.read_exact_slice(at, &mut bytes[4 - length..])?;
    Some(u64::from(u32::from_be_bytes(bytes)))
}

fn walk(store: &Store, inside: [u8; 4], mut at: u64, end: u64, total: &mut Total) -> Option<()> {
    let top = inside == TOP;
    while at < end {
        let mut head = [0; 16];
        if end - at < 8 || store.read_exact_slice(at, &mut head[..8]).is_none() {
            return top.then_some(());
        }
        let (mut size, mut body) = (u64::from(u32::from_be_bytes([head[0], head[1], head[2], head[3]])), at + 8);
        if size == 1 {
            if matches!(&inside, b"stsd" | b"avc1" | b"hvc1" | b"hev1") {
                return None;
            }
            if end - at < 16 || store.read_exact_slice(body, &mut head[8..]).is_none() {
                return top.then_some(());
            }
            (size, body) = (u64::from_be_bytes(head[8..].try_into().ok()?), at + 16);
        }
        if top && (size == 0 || size > end - at) {
            return Some(());
        }
        if size < body - at || size > end - at {
            return None;
        }
        let (name, next) = ([head[4], head[5], head[6], head[7]], at + size);
        if !top {
            total.items += 1;
        } else {
            total.parsed += if matches!(&name, b"ftyp" | b"moov" | b"moof" | b"emsg") { size } else { body - at };
            if total.parsed > MAX_PARSED {
                return None;
            }
        }
        let count = |fields: u64| if next - body < fields + 4 { None } else { number(store, body + fields, 4) };
        let fields = match (&inside, &name) {
            (&TOP, b"moov" | b"moof") | (b"moov", b"trak" | b"mvex" | b"udta") | (b"trak", b"mdia") | (b"mdia", b"minf") => Some(0),
            (b"minf", b"stbl" | b"dinf") | (b"moof", b"traf") | (b"meta", b"ilst") | (b"ilst", b"\xa9nam" | b"\xa9day" | b"covr" | b"desc") => Some(0),
            (b"moov" | b"trak" | b"udta", b"meta") => Some(if count(0)? == 0 { 4 } else { 0 }),
            (b"stbl", b"stsd") | (b"dinf", b"dref") => Some(8),
            (b"stsd", b"avc1" | b"hvc1" | b"hev1") => Some(78),
            (b"avc1", b"avcC") => return Some(()),
            (b"hvc1" | b"hev1", b"hvcC") => {
                if next - body < 23 {
                    return None;
                }
                let read = |at: u64, length: usize| if at > next || next - at < length as u64 { None } else { number(store, at, length) };
                let mut at = body + 23;
                for _ in 0..read(body + 22, 1)? {
                    let units = read(at.saturating_add(1), 2)?;
                    at = at.saturating_add(3);
                    for _ in 0..units {
                        at = at.saturating_add(2).saturating_add(read(at, 2)?);
                        total.items += 1;
                        if total.items > MAX_ITEMS {
                            return None;
                        }
                    }
                }
                return (at <= next).then_some(());
            }
            _ => None,
        };
        match (&inside, &name) {
            (b"traf", b"trun") => total.items += count(4)?,
            (b"stbl", b"stsz") => total.samples += count(8)?,
            (b"stbl", b"stco" | b"co64") => total.chunks += count(4)?,
            (b"mdia", b"hdlr") if count(8)? == u64::from(u32::from_be_bytes(*b"soun")) => {}
            (b"stsd", b"twos" | b"sowt" | b"raw " | b"in24" | b"in32" | b"fl32" | b"fl64" | b"lpcm" | b"ipcm" | b"fpcm" | b"ulaw" | b"alaw") => total.joined = true,
            (b"mdia", b"hdlr") | (b"stsd", _) | (b"stbl", b"ctts") => total.each_sample = true,
            (b"stbl", b"stsd") if total.joined => total.each_sample = true,
            _ => {}
        }
        if let Some(fields) = fields {
            walk(store, name, body + fields.min(next - body), next, total)?;
        }
        if &name == b"trak" && &inside == b"moov" {
            total.items += if total.joined && !total.each_sample { total.chunks } else { total.samples };
            (total.samples, total.chunks, total.joined, total.each_sample) = (0, 0, false, false);
        }
        if &inside == b"stsd" {
            break;
        }
        if top {
            total.done = next;
            break;
        }
        at = next;
    }
    Some(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::store::Reader;
    use re_mp4::Mp4;

    const TONE: &[u8] = include_bytes!("../tests/media/tone.mp4");

    fn bx(name: &[u8; 4], body: &[u8]) -> Vec<u8> {
        [&(8 + body.len() as u32).to_be_bytes()[..], name, body].concat()
    }

    fn wide(name: &[u8; 4], body: &[u8]) -> Vec<u8> {
        [&1u32.to_be_bytes()[..], name, &(16 + body.len() as u64).to_be_bytes(), body].concat()
    }

    fn trun(count: u32) -> Vec<u8> {
        bx(b"trun", &[&[0; 4][..], &count.to_be_bytes()].concat())
    }

    fn stsz(size: u32, count: u32) -> Vec<u8> {
        bx(b"stsz", &[&[0; 4][..], &size.to_be_bytes(), &count.to_be_bytes()].concat())
    }

    fn table(inner: &[u8]) -> Vec<u8> {
        bx(b"moov", &bx(b"trak", &bx(b"mdia", &bx(b"minf", &bx(b"stbl", inner)))))
    }

    fn piece(inner: &[u8]) -> Vec<u8> {
        bx(b"moof", &bx(b"traf", inner))
    }

    fn store(file: &[u8]) -> Store {
        let store = Store::new(file.len() as u64);
        assert!(file.chunks(1 << 20).enumerate().all(|(index, part)| store.provide((index as u64) << 20, part)));
        store
    }

    fn counted(file: &[u8]) -> Option<u64> {
        let mut total = Total::default();
        count(&store(file), &mut total, u64::MAX).then_some(total.items)
    }

    #[test]
    fn adds_the_samples_of_every_table_and_piece() {
        assert_eq!(counted(&[table(&stsz(0, 7)), piece(&trun(5)), piece(&[trun(1), trun(2)].concat())].concat()), Some(5 + 7 + 2 + 5 + 3 + 3));
        assert_eq!(counted(&table(&stsz(1, u32::MAX))), Some(5 + u64::from(u32::MAX)));
        assert_eq!(counted(&[piece(&trun(u32::MAX)), piece(&trun(u32::MAX))].concat()), Some(4 + 2 * u64::from(u32::MAX)));
        assert_eq!(counted(&wide(b"moof", &bx(b"traf", &trun(9)))), Some(11));
        assert_eq!(counted(&wide(b"moof", &wide(b"traf", &trun(9)))), Some(11));
        assert_eq!(counted(&table(&bx(b"stsd", &[&[0; 8][..], &wide(b"avc1", &[0; 78])].concat()))), None);
        assert_eq!(counted(&[wide(b"free", &[0; 40]), piece(&trun(3))].concat()), Some(5));
    }

    #[test]
    fn counts_chunks_for_plain_sound_and_samples_for_all_other_tracks() {
        let track = |kind: &[u8; 4], format: &[u8; 4], more: &[u8]| {
            let tables = [bx(b"stsd", &[&[0; 8][..], &bx(format, &[0; 28])].concat()), stsz(4, 1 << 20), bx(b"stco", &[0, 0, 0, 0, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]), more.to_vec()].concat();
            let kind = bx(b"hdlr", &[&[0; 8][..], kind, &[0; 13]].concat());
            counted(&bx(b"moov", &bx(b"trak", &bx(b"mdia", &[kind, bx(b"minf", &bx(b"stbl", &tables))].concat()))))
        };
        assert_eq!(track(b"soun", b"sowt", &[]), Some(9 + 3));
        assert_eq!(track(b"soun", b"lpcm", &bx(b"co64", &[0, 0, 0, 0, 0, 0, 0, 2])), Some(10 + 5));
        assert_eq!(track(b"vide", b"raw ", &[]), Some(9 + (1 << 20)));
        assert_eq!(track(b"soun", b"mp4a", &[]), Some(9 + (1 << 20)));
        assert_eq!(track(b"soun", b"sowt", &bx(b"ctts", &[0; 8])), Some(10 + (1 << 20)));
        assert_eq!(track(b"soun", b"sowt", &bx(b"stsd", &[&[0; 8][..], &bx(b"mp4a", &[0; 28])].concat())), Some(11 + (1 << 20)));
        assert_eq!(track(b"soun", b"sowt", &bx(b"stsd", &[0; 8])), Some(10 + (1 << 20)));
        assert_eq!(track(b"soun", b"sowt", &bx(b"stco", &[0, 0, 0, 0, 0xff, 0xff, 0xff, 0xff])), Some(10 + 3 + u64::from(u32::MAX)));
    }

    #[test]
    fn goes_on_where_the_last_attempt_stopped() {
        let file = [piece(&trun(3)), bx(b"free", &vec![0; 300 << 10]), piece(&trun(4))].concat();
        let (store, mut total) = (Store::new(file.len() as u64), Total::default());
        assert!(store.provide(0, &file[..256 << 10]) && count(&store, &mut total, u64::MAX));
        assert_eq!((total.done, total.items, store.has_missing()), (40 + (300 << 10), 5, true));
        assert!(store.provide(256 << 10, &file[256 << 10..]) && count(&store, &mut total, u64::MAX));
        assert_eq!((total.done, total.items), (file.len() as u64, 11));
    }

    #[test]
    fn refuses_at_once_when_the_part_that_is_there_is_above_the_limit() {
        let file = [piece(&trun(300)), bx(b"free", &vec![0; 300 << 10]), piece(&trun(4))].concat();
        let (store, mut total) = (Store::new(file.len() as u64), Total::default());
        assert!(store.provide(0, &file[..256 << 10]) && !count(&store, &mut total, 200));
        assert!(!store.has_missing());
    }

    #[test]
    fn counts_a_table_only_in_its_place() {
        assert_eq!(counted(&bx(b"free", &piece(&trun(8)))), Some(0));
        assert_eq!(counted(&bx(b"traf", &trun(8))), Some(0));
        assert_eq!(counted(&bx(b"moov", &bx(b"trak", &bx(b"udta", &[0; 4])))), Some(2));
        assert_eq!(counted(&bx(b"moof", &bx(b"stbl", &stsz(1, 8)))), Some(1));
    }

    #[test]
    fn stops_at_the_top_at_an_empty_or_cut_box() {
        let good = piece(&trun(4));
        let wide_zero = [&[0, 0, 0, 1][..], b"moof", &[0; 8]].concat();
        for tail in [&[0, 0, 0, 0][..], &[0; 3], b"\0\0\0\0moof", b"\0\0\x01\0moof", b"\0\0\x01\0free", b"\0\0\0\x01moof\0\0\0", &wide_zero] {
            assert_eq!(counted(&[&good[..], tail, &piece(&trun(1 << 30))].concat()), Some(6), "{tail:?}");
        }
    }

    #[test]
    fn refuses_a_box_at_the_top_that_is_shorter_than_its_header() {
        let wide_short = [&[0, 0, 0, 1][..], b"free", &9u64.to_be_bytes()].concat();
        for start in [&b"\0\0\0\x04"[..], b"\0\0\0\x07free", &wide_short] {
            assert_eq!(counted(&[start, &piece(&trun(1))].concat()), None, "{start:?}");
        }
    }

    #[test]
    fn refuses_a_damaged_box_inside_another() {
        for inner in [&b"\0\0\0\0free"[..], b"\0\0\0\x07free", b"\0\0\0\x63free", &[0; 3], &[0; 4], b"\0\0\0\x08trun", b"\0\0\0\x0btrun\0\0\0"] {
            assert_eq!(counted(&[piece(inner), bx(b"free", &[0; 64])].concat()), None, "{inner:?}");
            if inner.get(4..8) == Some(b"trun") {
                continue;
            }
            for outer in [&b"udta"[..], b"trak", b"mvex"] {
                assert_eq!(counted(&[bx(b"moov", &bx(outer.try_into().unwrap(), inner)), bx(b"free", &[0; 64])].concat()), None, "{inner:?}");
            }
            assert_eq!(counted(&[table(&bx(b"stsd", &[&[0; 8][..], inner].concat())), bx(b"free", &[0; 64])].concat()), None, "{inner:?}");
            assert_eq!(counted(&[bx(b"moov", &bx(b"trak", &bx(b"mdia", &bx(b"minf", &bx(b"dinf", &bx(b"dref", &[&[0; 8][..], inner].concat())))))), bx(b"free", &[0; 64])].concat()), None, "{inner:?}");
        }
        assert_eq!(counted(&table(&bx(b"stsz", &[0; 11]))), None);
        assert_eq!(counted(&table(&bx(b"stsz", &[0; 12]))), Some(5));
    }

    #[test]
    fn checks_the_boxes_of_a_description_until_the_decoder_settings() {
        let entry = |rest: &[u8]| table(&bx(b"stsd", &[&[0; 8][..], &bx(b"avc1", &[&[0; 78][..], rest].concat())].concat()));
        assert_eq!(counted(&entry(&[&bx(b"avcC", &[1; 9])[..], &[0; 4]].concat())), Some(7));
        assert_eq!(counted(&entry(&[&bx(b"pasp", &[0; 8])[..], &bx(b"avcC", &[1; 9])].concat())), Some(8));
        assert_eq!(counted(&entry(b"\0\0\0\0pasp")), None);
        assert_eq!(counted(&entry(&[])), Some(6));
        assert_eq!(counted(&table(&bx(b"stsd", &[0; 4]))), Some(5));
        assert_eq!(counted(&table(&bx(b"stsd", &[&[0; 8][..], &bx(b"mp4a", &[0; 28]), &[0; 4]].concat()))), Some(6));
    }

    #[test]
    fn checks_the_units_of_the_other_decoder_settings() {
        let entry = |name: &[u8; 4], units: &[u8]| table(&bx(b"stsd", &[&[0; 8][..], &bx(name, &[&[0; 78][..], &bx(b"hvcC", &[&[0; 22][..], units].concat())].concat())].concat()));
        assert_eq!(counted(&entry(b"hvc1", &[0])), Some(7));
        assert_eq!(counted(&entry(b"hev1", &[2, 32, 0, 2, 0, 1, 9, 0, 0, 33, 0, 1, 0, 3, 9, 9, 9])), Some(7 + 3));
        assert_eq!(counted(&entry(b"hvc1", &[])), None);
        assert_eq!(counted(&entry(b"hvc1", &[1])), None);
        assert_eq!(counted(&entry(b"hvc1", &[1, 32, 0, 1, 0, 2, 9])), None);
        assert_eq!(counted(&entry(b"hvc1", &[1, 32, 0, 2, 0, 1, 9])), None);
        assert_eq!(counted(&entry(b"avc1", &[1, 32, 0, 2, 0, 1, 9])), Some(7));
    }

    #[test]
    fn the_file_is_read_no_further_than_twice_its_kept_boxes() {
        let total = Total { parsed: 100, ..Total::default() };
        let mut reader = Limited::new(io::repeat(0), &total);
        let mut part = vec![0; 100 + (1 << 19)];
        assert!(reader.read_exact(&mut part).is_ok() && reader.read_exact(&mut part).is_ok());
        assert_eq!(reader.read(&mut [0; 8]).ok(), Some(0));
        assert_eq!(counted(&[bx(b"free", &[]), wide(b"mdat", &[0; 4]), bx(b"moov", &[])].concat()).map(|_| ()), Some(()));
    }

    #[test]
    fn checks_the_boxes_of_a_description_of_the_file() {
        let about = |inner: &[u8]| bx(b"moov", &bx(b"udta", &bx(b"meta", inner)));
        let kind = bx(b"hdlr", &[0; 24]);
        assert_eq!(counted(&about(&[&[0; 4][..], &kind].concat())), Some(3));
        assert_eq!(counted(&about(&kind)), Some(3));
        assert_eq!(counted(&[about(&[]), bx(b"free", &[])].concat()), None);
        assert_eq!(counted(&about(&[&[0; 4][..], &kind, b"\xff\xff\xff\xf0data"].concat())), None);
        assert_eq!(counted(&about(&[&[0; 4][..], &kind, &bx(b"ilst", &bx(b"covr", &bx(b"data", &[0; 9])))].concat())), Some(6));
        assert_eq!(counted(&about(&[&[0; 4][..], &kind, &bx(b"ilst", &bx(b"covr", b"\0\0\0\0data"))].concat())), None);
    }

    #[test]
    fn refuses_parsed_boxes_above_the_size_limit_without_reading_them() {
        let wide_head = |name: &[u8; 4], size: u64| [&[0, 0, 0, 1][..], name, &size.to_be_bytes()].concat();
        let large = [bx(b"ftyp", &[0; 8]), wide_head(b"moov", MAX_PARSED - 15), vec![0; (256 << 10) - 32]].concat();
        let store = Store::new(16 + MAX_PARSED - 15);
        assert!(store.provide(0, &large));
        assert!(!fits(&store, &mut Total::default()));
        assert!(!store.has_missing());
        let half = MAX_PARSED / 2 + (256 << 10);
        for (name, fit) in [(b"emsg", false), (b"mdat", true)] {
            let (store, block) = (Store::new(half * 2), [wide_head(name, half), vec![0; (256 << 10) - 16]].concat());
            assert!(store.provide(0, &block) && store.provide(half, &block));
            assert_eq!(fits(&store, &mut Total::default()), fit);
            assert!(!store.has_missing());
        }
    }

    #[test]
    fn refuses_more_samples_than_the_limit_or_than_the_file_has_bytes() {
        let padded = |count: u32, length: usize| store(&[piece(&trun(count)), bx(b"free", &vec![0; length])].concat());
        assert!(fits(&padded(100, 100), &mut Total::default()));
        assert!(!fits(&padded(200, 100), &mut Total::default()));
        assert!(fits(&padded(MAX_ITEMS as u32 - 2, 5 << 20), &mut Total::default()));
        assert!(!fits(&padded(MAX_ITEMS as u32 - 1, 5 << 20), &mut Total::default()));
        let tabled = |count: u32| store(&[table(&stsz(1, count)), bx(b"free", &[0; 100])].concat());
        assert!(fits(&tabled(100), &mut Total::default()));
        assert!(!fits(&tabled(200), &mut Total::default()));
        assert!(!fits(&tabled(u32::MAX), &mut Total::default()));
    }

    fn mutated(seed: &mut u64, file: &mut [u8], from: usize, to: usize) {
        let mut next = || {
            *seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            (*seed >> 33) as usize
        };
        for _ in 0..1 + next() % 3 {
            let at = from + next() % (to - from);
            file[at] = match next() % 4 {
                0 => 0,
                1 => 0xff,
                2 => file[at] ^ 1 << (next() % 8),
                _ => next() as u8,
            };
        }
    }

    fn inside(file: &[u8], mut at: usize, end: usize, above: &[usize], found: &mut Vec<Vec<usize>>) {
        while at + 8 <= end {
            let size = u32::from_be_bytes(file[at..at + 4].try_into().unwrap()) as usize;
            if size < 8 || size > end - at {
                return;
            }
            let path = [above, &[at]].concat();
            let skipped = match &file[at + 4..at + 8] {
                b"moov" | b"trak" | b"mdia" | b"minf" | b"stbl" => 8,
                b"stsd" => 16,
                b"avc1" | b"hvc1" | b"hev1" | b"av01" | b"vp09" => 86,
                b"mp4a" | b"Opus" => 36,
                _ => size,
            };
            inside(file, at + skipped.min(size), at + size, &path, found);
            found.push(path);
            at += size;
        }
    }

    fn reshaped(seed: &mut u64, file: &mut Vec<u8>, moov: usize) {
        let mut found = Vec::new();
        inside(file, moov, file.len(), &[], &mut found);
        found.retain(|path| path.len() > 1);
        if found.is_empty() {
            return;
        }
        *seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        let path = &found[(*seed >> 33) as usize % found.len()];
        let at = path[path.len() - 1];
        let size = u32::from_be_bytes(file[at..at + 4].try_into().unwrap());
        let (kind, copy) = (*seed >> 40 & 3, file[at..at + size as usize].to_vec());
        for &above in &path[..path.len() - 1] {
            let old = u32::from_be_bytes(file[above..above + 4].try_into().unwrap());
            let new = [old.wrapping_add(size), old.wrapping_sub(size), old.wrapping_add(8), old.wrapping_add(8)][kind as usize];
            file[above..above + 4].copy_from_slice(&new.to_be_bytes());
        }
        match kind {
            0 => drop(file.splice(at..at, copy)),
            1 => drop(file.splice(at..at + size as usize, [])),
            2 => drop(file.splice(at..at + 8, [&[0, 0, 0, 1][..], &copy[4..8], &(u64::from(size) + 8).to_be_bytes()].concat())),
            _ => {
                file[at..at + 4].copy_from_slice(&size.wrapping_add(8).to_be_bytes());
                let place = at + (*seed >> 44) as usize % size as usize;
                file.splice(place..place, [0, 0, 0, 8, b'f', b'r', b'e', b'e']);
            }
        }
    }

    #[test]
    fn the_reader_keeps_no_more_samples_than_were_counted() {
        let moov = TONE.windows(4).position(|name| name == b"moov").unwrap() - 4;
        assert_eq!(moov + u32::from_be_bytes(TONE[moov..moov + 4].try_into().unwrap()) as usize, TONE.len());
        let rounds = std::env::var("ROUNDS").ok().and_then(|value| value.parse().ok()).unwrap_or(20_000u64);
        let (mut seed, mut accepted, mut read) = (1, 0, 0);
        for round in 0..rounds {
            let mut file = TONE.to_vec();
            for _ in 0..round % 3 {
                reshaped(&mut seed, &mut file, moov);
            }
            let length = file.len() - moov;
            mutated(&mut seed, &mut file, moov, moov + length);
            let store = store(&file);
            let mut total = Total::default();
            if !fits(&store, &mut total) {
                continue;
            }
            accepted += 1;
            let Ok(Ok(mp4)) = std::panic::catch_unwind(|| Mp4::read(Limited::new(Reader::new(&store), &total), store.size())) else { continue };
            read += 1;
            let kept: usize = mp4.tracks().values().map(|track| track.samples.len()).sum();
            assert!(kept as u64 <= total.items, "{kept} {}", total.items);
        }
        assert!(accepted * 2 > rounds && read * 4 > rounds, "{accepted} {read}");
    }
}
