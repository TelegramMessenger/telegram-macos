//! Segments built box by box in the shape that the server sends, and in the shapes that are left to FFmpeg.

use telegram_hls_playback::{Codec, Timing, Track, timing};

const PLAIN_AAC: &[u8] = &[0x11, 0x90];
const PLAIN_AAC_WITHOUT_SBR: &[u8] = &[0x11, 0x88, 0x56, 0xe5, 0x00];
const MDAT: usize = 24;

#[derive(Clone)]
struct Spec {
    id: u32,
    handler: &'static [u8; 4],
    entry: &'static [u8; 4],
    timescale: u32,
    edits: Vec<(u32, i32)>,
    long_edit: Option<i64>,
    default_duration: u32,
    start: u64,
    durations: Option<Vec<u32>>,
    offsets: Option<Vec<i32>>,
    samples: usize,
    declared_samples: Option<u32>,
    has_sizes: bool,
    aac: Option<(&'static [u8], u32)>,
}

fn video() -> Spec {
    Spec {
        id: 1,
        handler: b"vide",
        entry: b"avc1",
        timescale: 25000,
        edits: vec![(0, 2000)],
        long_edit: None,
        default_duration: 1000,
        start: 39_543_000,
        durations: None,
        offsets: Some(vec![2000, 4000, 0, 2000]),
        samples: 4,
        declared_samples: None,
        has_sizes: true,
        aac: None,
    }
}

fn audio() -> Spec {
    Spec {
        id: 2,
        handler: b"soun",
        entry: b"mp4a",
        timescale: 48000,
        edits: Vec::new(),
        default_duration: 1024,
        start: 75_922_432,
        offsets: None,
        samples: 3,
        ..video()
    }
}

fn primed(config: &'static [u8]) -> Spec {
    Spec { edits: vec![(0, 2112)], aac: Some((config, 48000)), ..audio() }
}

fn words(words: &[u32]) -> Vec<u8> {
    words.iter().flat_map(|word| word.to_be_bytes()).collect()
}

fn mp4_box(kind: &[u8; 4], body: &[u8]) -> Vec<u8> {
    [&words(&[8 + body.len() as u32])[..], kind, body].concat()
}

fn full_box(kind: &[u8; 4], version: u32, flags: u32, body: &[u8]) -> Vec<u8> {
    mp4_box(kind, &[&words(&[version << 24 | flags])[..], body].concat())
}

fn descriptor(tag: u8, body: &[u8]) -> Vec<u8> {
    [&[tag, body.len() as u8], body].concat()
}

fn sample_entry(spec: &Spec) -> Vec<u8> {
    let Some((config, rate)) = spec.aac else {
        return mp4_box(spec.entry, &[0; 8]);
    };
    let decoder = [&[0x40, 0x15, 0, 0, 0][..], &words(&[128_000, 128_000]), &descriptor(0x05, config)].concat();
    let stream = [&[0, 2, 0][..], &descriptor(0x04, &decoder), &descriptor(0x06, &[2])].concat();
    let esds = full_box(b"esds", 0, 0, &descriptor(0x03, &stream));
    let sound =
        [&[0, 0, 0, 0, 0, 0, 0, 1][..], &[0; 8], &[0, 2, 0, 16], &[0; 4], &words(&[rate << 16]), &esds].concat();
    mp4_box(spec.entry, &sound)
}

fn trak(spec: &Spec) -> Vec<u8> {
    let tkhd = full_box(b"tkhd", 0, 0, &[&words(&[0, 0, spec.id])[..], &[0; 68]].concat());
    let edits = if let Some(start) = spec.long_edit {
        let entry = [&words(&[1, 0, 0])[..], &start.to_be_bytes(), &words(&[0x0001_0000])].concat();
        mp4_box(b"edts", &full_box(b"elst", 1, 0, &entry))
    } else if spec.edits.is_empty() {
        Vec::new()
    } else {
        let mut list = words(&[spec.edits.len() as u32]);
        for &(length, start) in &spec.edits {
            list.extend(words(&[length, start as u32, 0x0001_0000]));
        }
        mp4_box(b"edts", &full_box(b"elst", 0, 0, &list))
    };
    let mdhd = full_box(b"mdhd", 0, 0, &words(&[0, 0, spec.timescale, 0, 0]));
    let hdlr = full_box(b"hdlr", 0, 0, &[&[0; 4][..], spec.handler, &[0; 13]].concat());
    let stsd = full_box(b"stsd", 0, 0, &[words(&[1]), sample_entry(spec)].concat());
    let minf = mp4_box(b"minf", &mp4_box(b"stbl", &stsd));
    mp4_box(b"trak", &[tkhd, edits, mp4_box(b"mdia", &[mdhd, hdlr, minf].concat())].concat())
}

fn trex(spec: &Spec) -> Vec<u8> {
    full_box(b"trex", 0, 0, &words(&[spec.id, 1, spec.default_duration, 0, 0]))
}

fn traf(spec: &Spec) -> Vec<u8> {
    let flag = |is_set, flag| if is_set { flag } else { 0 };
    let flags =
        0x1 | flag(spec.has_sizes, 0x200) | flag(spec.durations.is_some(), 0x100) | flag(spec.offsets.is_some(), 0x800);
    let mut run = words(&[spec.declared_samples.unwrap_or(spec.samples as u32), 0]);
    for sample in 0..spec.samples {
        run.extend(spec.durations.iter().flat_map(|durations| words(&durations[sample..=sample])));
        run.extend(words(if spec.has_sizes { &[100] } else { &[] }));
        run.extend(spec.offsets.iter().flat_map(|offsets| offsets[sample].to_be_bytes()));
    }
    let tfhd = full_box(b"tfhd", 0, 0x20000, &words(&[spec.id]));
    let tfdt = full_box(b"tfdt", 1, 0, &spec.start.to_be_bytes());
    mp4_box(b"traf", &[tfhd, tfdt, full_box(b"trun", 0, flags, &run)].concat())
}

fn moov(specs: &[&Spec]) -> Vec<u8> {
    let traks = specs.iter().flat_map(|spec| trak(spec));
    let defaults: Vec<u8> = specs.iter().flat_map(|spec| trex(spec)).collect();
    mp4_box(b"moov", &traks.chain(mp4_box(b"mvex", &defaults)).collect::<Vec<u8>>())
}

fn moof(trafs: &[Vec<u8>]) -> Vec<u8> {
    mp4_box(b"moof", &[full_box(b"mfhd", 0, 0, &words(&[1])), trafs.concat()].concat())
}

fn ftyp() -> Vec<u8> {
    mp4_box(b"ftyp", b"iso6\0\0\0\0")
}

fn part(specs: &[&Spec]) -> Vec<u8> {
    let trafs: Vec<_> = specs.iter().map(|spec| traf(spec)).collect();
    [ftyp(), moov(specs), moof(&trafs), mp4_box(b"mdat", &[0; MDAT - 8])].concat()
}

fn read(specs: &[&Spec]) -> Option<Timing> {
    timing(&part(specs))
}

fn track(start: f64, duration: f64, timescale: f64) -> Option<Track> {
    Some(Track { start: start / timescale, duration: duration / timescale })
}

#[test]
fn a_track_starts_with_its_first_sample_and_ends_with_its_last() {
    let expected = Timing {
        audio: track(75_922_432.0, 3072.0, 48000.0),
        video: track(39_543_000.0, 4000.0, 25000.0),
        codec: Some(Codec::H264),
    };
    assert_eq!(read(&[&video(), &audio()]), Some(expected));
    let sound = Spec { durations: Some(vec![1024, 1024, 512]), ..audio() };
    assert_eq!(read(&[&video(), &sound]).unwrap().audio, track(75_922_432.0, 2560.0, 48000.0));
    let text = Spec { id: 3, handler: b"subt", entry: b"tx3g", edits: Vec::new(), ..video() };
    assert_eq!(read(&[&video(), &audio(), &text]), Some(expected));
}

#[test]
fn codecs_have_the_names_of_ffmpeg() {
    for (entry, name) in [
        (b"avc1", "h264"),
        (b"avc3", "h264"),
        (b"hvc1", "hevc"),
        (b"hev1", "hevc"),
        (b"av01", "av1"),
        (b"vp09", "vp9"),
        (b"vp08", "vp8"),
    ] {
        assert_eq!(read(&[&Spec { entry, ..video() }]).unwrap().codec.map(Codec::name), Some(name));
    }
    assert_eq!(read(&[&audio()]).unwrap().codec, None);
}

#[test]
fn a_part_starts_with_its_first_sample_even_if_a_later_one_plays_before_it() {
    let picture = Spec { edits: Vec::new(), offsets: Some(vec![4000, 0, 0, 3000]), ..video() };
    assert_eq!(read(&[&picture, &audio()]).unwrap().video.unwrap().start, (39_543_000.0 + 4000.0) / 25000.0);
}

#[test]
fn several_runs_of_samples_follow_each_other() {
    let picture = Spec { edits: Vec::new(), ..video() };
    let run = |words_of_run: &[u32]| {
        full_box(b"trun", 0, if words_of_run[0] == 0 { 0x1 } else { 0x901 }, &words(words_of_run))
    };
    let track_of = |runs: &[Vec<u8>]| {
        let tfhd = full_box(b"tfhd", 0, 0x20000, &words(&[1]));
        let tfdt = full_box(b"tfdt", 1, 0, &10_000_u64.to_be_bytes());
        mp4_box(b"traf", &[tfhd, tfdt, runs.concat()].concat())
    };
    let runs = [run(&[0, 0]), run(&[2, 0, 1000, 3000, 1500, 0]), run(&[1, 0, 2500, 1000])];
    let whole = [moov(&[&picture]), moof(&[track_of(&runs)])].concat();
    assert_eq!(timing(&whole).unwrap().video, track(13_000.0, 2000.0, 25000.0));
}

#[test]
fn other_shapes_are_left_to_ffmpeg() {
    let [video, audio] = [video(), audio()];
    for picture in [
        Spec { edits: vec![(500, -1), (0, 2000)], ..video.clone() },
        Spec { edits: vec![(4000, 2000)], ..video.clone() },
        Spec { edits: vec![(0, -1)], ..video.clone() },
        Spec { entry: b"mp4v", ..video.clone() },
        Spec { start: i64::MAX as u64 - 100, ..video.clone() },
        Spec { start: u64::MAX, ..video.clone() },
        Spec { start: 0, long_edit: Some(i64::MAX), ..video.clone() },
        Spec { offsets: Some(vec![-1, 3000, 1000, 0]), ..video.clone() },
        Spec { offsets: Some(vec![2000, 3000, 1000, -1]), ..video.clone() },
        Spec { offsets: Some(vec![2000, 3000, 1000, -1]), durations: Some(vec![1000; 4]), ..video.clone() },
        Spec { timescale: 0, ..video.clone() },
    ] {
        assert_eq!(read(&[&picture, &audio]), None);
    }
    for sound in [
        Spec { edits: vec![(0, 1024)], ..audio.clone() },
        Spec { start: i64::MAX as u64 - 500, samples: 2, default_duration: 1000, ..audio.clone() },
        Spec { has_sizes: false, declared_samples: Some(1 << 20), ..audio.clone() },
        Spec { declared_samples: Some(4), ..audio.clone() },
    ] {
        assert_eq!(read(&[&video, &sound]), None);
    }
    let tracks = [traf(&video), traf(&audio)];
    let head = [ftyp(), moov(&[&video, &audio])].concat();
    assert_eq!(timing(&[&head[..], &moof(&tracks), &moof(&tracks)].concat()), None);
    assert_eq!(timing(&[&head[..], &moof(&[traf(&video), traf(&audio), traf(&video)])].concat()), None);
    assert!(timing(&[&head[..], &moof(&tracks)].concat()).is_some());
}

#[test]
fn samples_before_the_start_are_taken_away_only_for_plain_aac() {
    for config in [PLAIN_AAC, PLAIN_AAC_WITHOUT_SBR] {
        assert_eq!(read(&[&video(), &primed(config)]).unwrap().audio, track(75_922_432.0, 3072.0, 48000.0));
    }
    let high_efficiency: &[u8] = &[0x2b, 0x10, 0x88, 0x00];
    let with_sbr: &[u8] = &[0x13, 0x10, 0x56, 0xe5, 0x98];
    let another_rate: &[u8] = &[0x12, 0x10];
    let program_config: &[u8] = &[0x11, 0x80];
    for config in [high_efficiency, with_sbr, another_rate, program_config] {
        assert_eq!(read(&[&video(), &primed(config)]), None, "{config:x?}");
    }
}

#[test]
fn a_box_ends_before_the_next_one() {
    let video = video();
    let tfhd = full_box(b"tfhd", 0, 0x20008, &words(&[1, 1000]));
    let short_tfdt = full_box(b"tfdt", 1, 0, &words(&[0]));
    let trun = full_box(b"trun", 0, 0x1, &words(&[1, 0]));
    let fragment = moof(&[mp4_box(b"traf", &[tfhd, short_tfdt, trun].concat())]);
    assert_eq!(timing(&[moov(&[&video]), fragment].concat()), None);

    let short_trex = [full_box(b"trex", 0, 0, &words(&[1, 1])), mp4_box(b"free", &[0; 16])].concat();
    let head = mp4_box(b"moov", &[trak(&video), mp4_box(b"mvex", &short_trex)].concat());
    assert_eq!(timing(&[head, moof(&[traf(&video)])].concat()), None);
}

#[test]
fn broken_bytes_never_panic() {
    let whole = part(&[&video(), &audio()]);
    for length in 0..whole.len() - MDAT {
        assert_eq!(timing(&whole[..length]), None, "{length}");
    }
    let huge = [&words(&[1])[..], b"free", &(i64::MAX as u64 - 4).to_be_bytes()].concat();
    assert_eq!(timing(&[ftyp(), huge, whole.clone()].concat()), None);
    for whole in [whole, part(&[&video(), &primed(PLAIN_AAC_WITHOUT_SBR)])] {
        for index in 0..whole.len() - MDAT {
            for value in [0x00, 0x01, 0x7f, 0xff] {
                let mut broken = whole.clone();
                broken[index] = value;
                timing(&broken);
            }
        }
    }
}
