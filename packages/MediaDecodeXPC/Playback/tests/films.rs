use media_playback::films::answer;
use playback_h264::Decoder;
use re_mp4::{Mp4, StsdBoxContent};

const BLOCK: usize = 256 << 10;
const TONE: &[u8] = include_bytes!("media/tone.mp4");
const CLIPS: [&[u8]; 11] = [
    TONE,
    include_bytes!("media/weighted.mp4"),
    include_bytes!("media/pyramid.mp4"),
    include_bytes!("media/open.mp4"),
    include_bytes!("media/direct-quarter.mp4"),
    include_bytes!("media/direct-cavlc.mp4"),
    include_bytes!("media/strong-matrix.mp4"),
    include_bytes!("media/strong-matrix-cavlc.mp4"),
    include_bytes!("media/raw-blocks.mp4"),
    include_bytes!("media/raw-blocks-cavlc-ipb.mp4"),
    include_bytes!("../../../../tools/tests/video-playback/fixtures/h264.mp4"),
];

fn request(command: u64, id: u64, fields: &[&[u8]]) -> Vec<u8> {
    [&command.to_le_bytes()[..], &id.to_le_bytes()].into_iter().chain(fields.iter().copied()).flatten().copied().collect()
}

fn word(bytes: &[u8], index: usize) -> u64 {
    u64::from_le_bytes(bytes[index * 8..index * 8 + 8].try_into().unwrap())
}

#[derive(Clone, Debug, PartialEq)]
struct Frame {
    pts: i64,
    duration: u64,
    timescale: u64,
    size: (u64, u64),
    pixels: Vec<u8>,
}

struct Film<'a> {
    data: &'a [u8],
    id: u64,
    asked: Vec<(usize, usize)>,
}

impl<'a> Film<'a> {
    fn new(data: &'a [u8], id: u64, ignores_edits: bool) -> Self {
        answer(&request(1, id, &[&(data.len() as u64).to_le_bytes(), &u64::from(ignores_edits).to_le_bytes()])).unwrap();
        Self { data, id, asked: Vec::new() }
    }

    fn ask(&mut self, command: u64, fields: &[&[u8]]) -> Option<Vec<u8>> {
        for _ in 0..200 {
            let reply = answer(&request(command, self.id, fields))?;
            if word(&reply, 0) != 1 {
                return Some(reply);
            }
            let (offset, length) = (word(&reply, 1) as usize, word(&reply, 2) as usize);
            self.asked.push((offset, length));
            answer(&request(2, self.id, &[&(offset as u64).to_le_bytes(), &self.data[offset..offset + length.min(2 * BLOCK)]]))?;
        }
        None
    }

    fn facts(&mut self) -> Option<Vec<u64>> {
        self.ask(3, &[]).map(|reply| (1..reply.len() / 8).map(|index| word(&reply, index)).collect())
    }

    fn next(&mut self) -> Option<Option<Frame>> {
        let reply = self.ask(4, &[])?;
        if word(&reply, 0) == 2 {
            return Some(None);
        }
        let (pts, duration, timescale, size) = (word(&reply, 1) as i64, word(&reply, 2), word(&reply, 3), (word(&reply, 4), word(&reply, 5)));
        Some(Some(Frame { pts, duration, timescale, size, pixels: reply[48..].to_vec() }))
    }

    fn all(&mut self) -> Vec<Frame> {
        std::iter::from_fn(|| self.next().unwrap()).collect()
    }

    fn seek(&mut self, micros: u64) {
        assert_eq!(self.ask(5, &[&micros.to_le_bytes()]), Some(vec![0; 8]));
    }
}

impl Drop for Film<'_> {
    fn drop(&mut self) {
        answer(&request(6, self.id, &[]));
    }
}

fn micros(frame: &Frame) -> u64 {
    (i128::from(frame.pts) * 1_000_000 / i128::from(frame.timescale)) as u64
}

fn expected(file: &[u8]) -> Vec<Frame> {
    let mp4 = Mp4::read_bytes(file).unwrap();
    let (trak, config) = mp4.moov.traks.iter().find_map(|trak| match &trak.mdia.minf.stbl.stsd.contents {
        StsdBoxContent::Avc1(avc) => Some((trak, &avc.avcc.contents)),
        _ => None,
    }).unwrap();
    let samples = &mp4.tracks()[&trak.tkhd.track_id].samples;
    let shift = trak.mdia.minf.stbl.ctts.as_ref().map_or(0, |ctts| i64::from(ctts.entries[0].sample_offset)) - samples[0].composition_timestamp;
    let mut decoder = Decoder::new().unwrap();
    let units = config.sequence_parameter_sets.iter().chain(&config.picture_parameter_sets);
    decoder.decode(&units.flat_map(|unit| [&[0, 0, 0, 1], &unit.bytes[..]].concat()).collect::<Vec<_>>(), false).unwrap();
    let mut frames: Vec<_> = samples.iter().enumerate().map(|(index, sample)| {
        let mut packet = file[sample.offset as usize..][..sample.size as usize].to_vec();
        let mut at = 0;
        while at < packet.len() {
            let size = u32::from_be_bytes(packet[at..at + 4].try_into().unwrap()) as usize;
            packet[at..at + 4].copy_from_slice(&[0, 0, 0, 1]);
            at += 4 + size;
        }
        let picture = decoder.decode(&packet, index == 0).unwrap().unwrap();
        let (width, height) = picture.size;
        let rows = |plane: usize, width: usize, height: usize| picture.planes[plane].chunks(picture.strides[plane]).take(height).flat_map(move |row| &row[..width]);
        let half = (width.div_ceil(2), height.div_ceil(2));
        let chroma = rows(1, half.0, half.1).zip(rows(2, half.0, half.1)).flat_map(|(blue, red)| [*blue, *red]);
        let pixels = rows(0, width, height).copied().chain(chroma).collect();
        Frame { pts: sample.composition_timestamp + shift, duration: sample.duration, timescale: sample.timescale, size: (width as u64, height as u64), pixels }
    }).collect();
    frames.sort_by_key(|frame| frame.pts);
    frames
}

fn place(bytes: &[u8], name: &[u8]) -> usize {
    bytes.windows(name.len()).position(|part| part == name).unwrap()
}

fn with_boxes(file: &[u8], new: &[u8]) -> Vec<u8> {
    let entry = place(file, b"avcC") - 4;
    let mut edited = [&file[..entry], new, &file[entry..]].concat();
    for parent in [&b"moov"[..], b"trak", b"mdia", b"minf", b"stbl", b"stsd", b"avc1"] {
        let head = file[..entry].windows(4).rposition(|part| part == parent).unwrap() - 4;
        let size = u32::from_be_bytes(file[head..head + 4].try_into().unwrap()) + new.len() as u32;
        edited[head..head + 4].copy_from_slice(&size.to_be_bytes());
    }
    edited
}

fn bx(name: &[u8; 4], body: &[u8]) -> Vec<u8> {
    [&(8 + body.len() as u32).to_be_bytes()[..], name, body].concat()
}

#[test]
fn every_picture_comes_whole_in_order_with_the_time_of_the_file() {
    for (clip, file) in (100..).zip(CLIPS) {
        let expected = expected(file);
        let shown = Film::new(file, clip, true).all();
        assert_eq!(shown.len(), expected.len(), "clip {clip}");
        for (index, (shown, expected)) in shown.iter().zip(&expected).enumerate() {
            assert!(shown == expected, "clip {clip}, picture {index}: {} and {}", shown.pts, expected.pts);
        }
    }
}

#[test]
fn a_seek_shows_the_picture_of_that_moment_and_goes_on() {
    for (clip, file) in (200..).zip(CLIPS) {
        let mut film = Film::new(file, clip, true);
        let whole = film.all();
        assert_eq!(film.next(), Some(None));
        for index in (0..whole.len()).rev().step_by(whole.len().div_ceil(20)) {
            let gap = whole.get(index + 1).map_or(0, |next| micros(next) - micros(&whole[index]));
            for inside in [0, gap / 2, gap.saturating_sub(1)] {
                film.seek(micros(&whole[index]) + inside);
                for expected in whole[index..].iter().take(3) {
                    let shown = film.next().unwrap();
                    let (shown, times) = (shown.as_ref(), (shown.as_ref().map(|shown| shown.pts), expected.pts));
                    assert!(shown == Some(expected), "clip {clip}, picture {index} at {inside}: {times:?}");
                }
            }
        }
        film.seek(u64::MAX / 2);
        assert_eq!(film.next(), Some(None));
        film.seek(0);
        assert!(film.all() == whole, "clip {clip}");
    }
}

#[test]
fn an_edit_list_moves_the_pictures_unless_it_is_ignored() {
    let (kept, raw) = (Film::new(TONE, 300, false).all(), Film::new(TONE, 301, true).all());
    assert_eq!((kept.len(), raw.len(), kept[0].pts, raw[0].pts), (120, 120, 0, 1024));
    assert!(kept.iter().zip(&raw).all(|(kept, whole)| kept.pixels == whole.pixels && whole.pts - kept.pts == 1024));
}

#[test]
fn says_how_the_film_is_shown() {
    let mut film = Film::new(TONE, 400, false);
    let identity = [0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x4000_0000];
    let facts = film.facts().unwrap();
    assert_eq!(facts[..3], [320, 180, 4_000_000]);
    assert_eq!(facts[3..12], identity);
    assert_eq!((facts[12], facts[13], facts[14] / facts[15]), (1, 1, 30));
    assert_eq!(facts[16..20], [1, 2, 1, 0]);
    assert!((120 * 64..120 * 160).contains(&facts[20]), "{}", facts[20]);
    let turned: Vec<u8> = [0i32, 0x10000, 0, -0x10000, 0, 0, 180 << 16, 0, 0x4000_0000].into_iter().flat_map(i32::to_be_bytes).collect();
    let mut data = TONE.to_vec();
    let first = place(TONE, b"tkhd") + 44;
    data[first..first + 36].copy_from_slice(&turned);
    let colour = |primaries: u16, transfer: u16, matrix: u16, full: u8| {
        let codes = [primaries, transfer, matrix].map(u16::to_be_bytes).concat();
        bx(b"colr", &[&b"nclx"[..], &codes, &[full]].concat())
    };
    let shape = bx(b"pasp", &[4u32.to_be_bytes(), 3u32.to_be_bytes()].concat());
    let data = with_boxes(&data, &[shape, colour(9, 16, 9, 0x80)].concat());
    let facts = Film::new(&data, 401, false).facts().unwrap();
    assert_eq!(facts[3..12], [0, 0x10000, 0, -0x10000i64 as u64, 0, 0, 180 << 16, 0, 0x4000_0000]);
    assert_eq!((facts[12], facts[13]), (4, 3));
    assert_eq!(facts[16..20], [3, 3, 3, 1]);
    for (id, (codes, expected)) in (402..).zip([((1, 1, 1), [2, 1, 1, 0]), ((6, 6, 6), [1, 2, 1, 0]), ((1, 13, 1), [2, 1, 2, 0]), ((9, 18, 10), [3, 3, 4, 0])]) {
        let data = with_boxes(TONE, &colour(codes.0, codes.1, codes.2, 0));
        assert_eq!(Film::new(&data, id, false).facts().unwrap()[16..20], expected, "{codes:?}");
    }
}

#[test]
fn asks_only_for_the_parts_it_needs() {
    let size = |padding: usize| (padding as u32 + 8).to_be_bytes();
    let padding = 6 * BLOCK;
    let moov = place(TONE, b"moov") - 4;
    let data = [&TONE[..moov], &size(padding), b"free", &vec![0; padding], &TONE[moov..]].concat();
    let mut film = Film::new(&data, 500, true);
    assert!(film.all() == Film::new(TONE, 501, true).all());
    let asked: usize = film.asked.iter().map(|part| part.1).sum();
    assert!(asked < 4 * BLOCK, "{asked} of {}", data.len());
    assert!(film.asked.iter().all(|part| part.0 % BLOCK == 0));
}

#[test]
fn films_do_not_disturb_each_other() {
    let threads: Vec<_> = (600..612).map(|id| {
        std::thread::spawn(move || {
            let file = CLIPS[id as usize % CLIPS.len()];
            assert!(Film::new(file, id, true).all() == expected(file), "{id}");
        })
    }).collect();
    threads.into_iter().for_each(|thread| thread.join().unwrap());
}

#[test]
fn refuses_what_is_no_h264_film() {
    let wrong: [&[u8]; 8] = [
        include_bytes!("media/ten-bit.mp4"),
        include_bytes!("media/wide-chroma.mp4"),
        include_bytes!("media/interlaced.mp4"),
        include_bytes!("media/tone.mp3"),
        include_bytes!("media/sticker.webm"),
        include_bytes!("../../../../tools/tests/video-playback/fixtures/hevc.mp4"),
        include_bytes!("../../../../tools/tests/video-playback/fixtures/av1.mp4"),
        &[0; 40],
    ];
    for (id, file) in (700..).zip(wrong) {
        let mut film = Film::new(file, id, false);
        assert!(film.facts().is_none() && film.next().is_none(), "{id}");
    }
    let mut cut = Film::new(&TONE[..TONE.len() / 3], 798, false);
    assert!(cut.facts().is_none() || cut.next().is_none());
    assert_eq!(answer(&request(4, 799, &[])), None);
    assert_eq!(answer(&request(1, 799, &[&[0; 16]])), None);
    assert_eq!(answer(&[1, 2, 3]), None);
}

#[test]
fn damaged_films_end_or_go_on() {
    let mut seed = 0x9e37_79b9_7f4a_7c15u64;
    let mut below = |limit: usize| {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        (seed % limit as u64) as usize
    };
    let (mut shown, mut refused) = (0, 0);
    for round in 0..std::env::var("ROUNDS").map_or(300, |rounds| rounds.parse().unwrap()) {
        let mut data = CLIPS[1 + round % 9].to_vec();
        for _ in 0..1 + below(8) {
            let at = below(data.len());
            data[at] = below(256) as u8;
        }
        let mut film = Film::new(&data, 800, round % 2 == 0);
        if film.facts().is_none() {
            refused += 1;
            continue;
        }
        for _ in 0..12 {
            if below(3) == 0 {
                film.ask(5, &[&(below(2_000_000) as u64).to_le_bytes()]);
            }
            match film.next() {
                Some(frame) => shown += usize::from(frame.is_some()),
                None => refused += 1,
            }
        }
    }
    println!("{shown} pictures, {refused} refused");
    assert!(shown > 500 && refused > 20);
}
