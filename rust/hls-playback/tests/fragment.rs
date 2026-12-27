mod support;

use telegram_hls_playback::{Codec, MAXIMUM_SAMPLES, PartTiming, Span, Timing, part_timing};

const FAST_START: u32 = 0x20000;
const AAC: &[u8] = &[0x11, 0x90];
const AAC_WITHOUT_SBR: &[u8] = &[0x11, 0x88, 0x56, 0xe5, 0x00];

#[derive(Clone)]
struct Track {
    id: u32,
    handler: &'static [u8; 4],
    entry: &'static [u8; 4],
    timescale: u32,
    edits: Vec<(u32, i32)>,
    long_edit: Option<i64>,
    duration: u32,
    start: u64,
    durations: Option<Vec<u32>>,
    delays: Option<Vec<u32>>,
    samples: usize,
    declared: Option<u32>,
    has_sizes: bool,
    config: Option<&'static [u8]>,
}

fn video() -> Track {
    Track {
        id: 1,
        handler: b"vide",
        entry: b"avc1",
        timescale: 25000,
        edits: vec![(0, 2000)],
        long_edit: None,
        duration: 1000,
        start: 39_543_000,
        durations: None,
        delays: Some(vec![2000, 4000, 0, 2000]),
        samples: 4,
        declared: None,
        has_sizes: true,
        config: None,
    }
}

fn audio() -> Track {
    Track {
        id: 2,
        handler: b"soun",
        entry: b"mp4a",
        timescale: 48000,
        edits: vec![],
        duration: 1024,
        start: 75_922_432,
        delays: None,
        samples: 3,
        ..video()
    }
}

fn primed_audio(config: &'static [u8]) -> Track {
    Track { edits: vec![(0, 2112)], config: Some(config), ..audio() }
}

fn words(all: &[u32]) -> Vec<u8> {
    all.iter().flat_map(|word| word.to_be_bytes()).collect()
}

fn file_box(name: &[u8; 4], body: &[u8]) -> Vec<u8> {
    [&words(&[body.len() as u32 + 8])[..], name, body].concat()
}

fn full(name: &[u8; 4], version: u32, flags: u32, body: &[u8]) -> Vec<u8> {
    file_box(name, &[&words(&[version << 24 | flags])[..], body].concat())
}

fn descriptor(tag: u8, body: &[u8]) -> Vec<u8> {
    [&[tag, body.len() as u8], body].concat()
}

fn entry(track: &Track) -> Vec<u8> {
    let Some(config) = track.config else { return file_box(track.entry, &[0; 8]) };
    let decoder = [&[0x40, 0x15, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0][..], &descriptor(5, config)].concat();
    let stream = [&[0, 2, 0][..], &descriptor(4, &decoder), &descriptor(6, &[2])].concat();
    let start = [0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 16, 0, 0, 0, 0, 0xbb, 0x80, 0, 0];
    file_box(track.entry, &[&start[..], &full(b"esds", 0, 0, &descriptor(3, &stream))].concat())
}

fn trak(track: &Track) -> Vec<u8> {
    let header = full(b"tkhd", 0, 0, &[words(&[0, 0, track.id]), vec![0; 68]].concat());
    let edits = if let Some(start) = track.long_edit {
        let body = [&words(&[1, 0, 0])[..], &start.to_be_bytes(), &words(&[0x10000])].concat();
        file_box(b"edts", &full(b"elst", 1, 0, &body))
    } else if track.edits.is_empty() {
        vec![]
    } else {
        let all = track.edits.iter().flat_map(|&(duration, start)| [duration, start.cast_unsigned(), 0x10000]);
        let body = words(&[track.edits.len() as u32].into_iter().chain(all).collect::<Vec<_>>());
        file_box(b"edts", &full(b"elst", 0, 0, &body))
    };
    let media = full(b"mdhd", 0, 0, &words(&[0, 0, track.timescale, 0, 0]));
    let handler = full(b"hdlr", 0, 0, &[&[0; 4], &track.handler[..], &[0; 13]].concat());
    let samples = full(b"stsd", 0, 0, &[words(&[1]), entry(track)].concat());
    let information = file_box(b"minf", &file_box(b"stbl", &samples));
    file_box(b"trak", &[header, edits, file_box(b"mdia", &[media, handler, information].concat())].concat())
}

fn traf(track: &Track) -> Vec<u8> {
    let header = full(b"tfhd", 0, FAST_START, &words(&[track.id]));
    let time = full(b"tfdt", 1, 0, &track.start.to_be_bytes());
    let mut flags = 1;
    for (is_there, flag) in
        [(track.durations.is_some(), 0x100), (track.has_sizes, 0x200), (track.delays.is_some(), 0x800)]
    {
        flags |= if is_there { flag } else { 0 };
    }
    let mut run = vec![track.declared.unwrap_or(track.samples as u32), 0];
    for index in 0..track.samples {
        run.extend(track.durations.iter().map(|all| all[index]));
        run.extend(track.has_sizes.then_some(100));
        run.extend(track.delays.iter().map(|all| all[index]));
    }
    file_box(b"traf", &[header, time, full(b"trun", 0, flags, &words(&run))].concat())
}

fn moov(tracks: &[Track]) -> Vec<u8> {
    let extends = tracks.iter().flat_map(|track| full(b"trex", 0, 0, &words(&[track.id, 1, track.duration, 0, 0])));
    let mut body: Vec<u8> = tracks.iter().flat_map(trak).collect();
    body.extend(file_box(b"mvex", &extends.collect::<Vec<_>>()));
    file_box(b"moov", &body)
}

fn moof(fragments: &[u8]) -> Vec<u8> {
    file_box(b"moof", &[&full(b"mfhd", 0, 0, &words(&[1])), fragments].concat())
}

fn part(tracks: &[Track]) -> Vec<u8> {
    let fragment = moof(&tracks.iter().flat_map(traf).collect::<Vec<_>>());
    [file_box(b"ftyp", b"iso6\0\0\0\0"), moov(tracks), fragment, file_box(b"mdat", &[0; 16])].concat()
}

fn read(part: &[u8]) -> Option<Timing> {
    match part_timing(part, part.len() as u64) {
        PartTiming::Known(timing) => Some(timing),
        PartTiming::Unknown => None,
        PartTiming::NeedsBytes(count) => panic!("the whole part is there, but {count} bytes are asked for"),
    }
}

fn read_all(tracks: &[Track]) -> Option<Timing> {
    read(&part(tracks))
}

fn span(start: f64, duration: f64, timescale: f64) -> Option<Span> {
    Some(Span { start: start / timescale, duration: duration / timescale })
}

#[test]
fn tracks_start_at_their_first_sample_and_end_at_the_last_decode_time() {
    let timing = read_all(&[video(), audio()]).expect("timing");
    assert_eq!(timing.video, span(39_543_000.0, 4000.0, 25000.0));
    assert_eq!(timing.audio, span(75_922_432.0, 3072.0, 48000.0));
    assert_eq!(timing.codec, Some(Codec::H264));
}

#[test]
fn durations_of_samples_win_over_the_default() {
    let audio = Track { durations: Some(vec![1024, 1024, 512]), ..audio() };
    let timing = read_all(&[video(), audio]).expect("timing");
    assert_eq!(timing.audio, span(75_922_432.0, 2560.0, 48000.0));
}

#[test]
fn codecs_are_told_apart() {
    for (entry, codec) in [
        (b"avc3", Codec::H264),
        (b"hvc1", Codec::Hevc),
        (b"hev1", Codec::Hevc),
        (b"av01", Codec::Av1),
        (b"vp09", Codec::Vp9),
        (b"vp08", Codec::Vp8),
    ] {
        let timing = read_all(&[Track { entry, ..video() }, audio()]);
        assert_eq!(timing.and_then(|timing| timing.codec), Some(codec));
    }
}

#[test]
fn other_shapes_are_left_to_ffmpeg() {
    let fragment = moof(&[video(), audio()].iter().flat_map(traf).collect::<Vec<_>>());
    assert_eq!(read(&[part(&[video(), audio()]), fragment].concat()), None);
    let twice = moof(&[video(), audio(), video()].iter().flat_map(traf).collect::<Vec<_>>());
    assert_eq!(read(&[moov(&[video(), audio()]), twice].concat()), None);
    for edits in [vec![(500, -1), (0, 2000)], vec![(4000, 2000)], vec![(0, -1)]] {
        assert_eq!(read_all(&[Track { edits, ..video() }, audio()]), None);
    }
    assert_eq!(read_all(&[Track { entry: b"mp4v", ..video() }, audio()]), None);
    assert_eq!(read_all(&[video(), Track { edits: vec![(0, 1024)], ..audio() }]), None);
}

#[test]
fn a_part_cut_short_is_left_to_ffmpeg() {
    let whole = part(&[video(), audio()]);
    for length in 0..whole.len() - 24 {
        assert_eq!(read(&whole[..length]), None, "{length} of {} bytes", whole.len());
    }
}

#[test]
fn a_part_starts_at_its_first_sample_when_a_later_one_is_shown_earlier() {
    let video = Track { edits: vec![], delays: Some(vec![4000, 0, 0, 3000]), ..video() };
    let timing = read_all(&[video, audio()]).expect("timing");
    assert_eq!(timing.video.map(|span| span.start), Some(39_547_000.0 / 25000.0));
}

#[test]
fn a_part_shown_after_its_last_decode_time_has_no_length() {
    let video = Track { edits: vec![], delays: Some(vec![9000]), samples: 1, ..video() };
    let timing = read_all(&[video, audio()]).expect("timing");
    assert_eq!(timing.video, span(39_552_000.0, 0.0, 25000.0));
}

#[test]
fn negative_delays_are_left_to_ffmpeg() {
    let negative = u32::MAX;
    for delays in [vec![negative, 0, 0, 0], vec![2000, negative - 999, 0, 2000], vec![2000, 3000, 1000, negative]] {
        for durations in [None, Some(vec![1000; 4])] {
            assert_eq!(read_all(&[Track { delays: Some(delays.clone()), durations, ..video() }, audio()]), None);
        }
    }
}

#[test]
fn sizes_past_the_end_are_refused() {
    let whole = part(&[video(), audio()]);
    for size in [i64::MAX as u64 - 4, u64::MAX, 1 << 63, 15] {
        let free = [&words(&[1])[..], b"free", &size.to_be_bytes()].concat();
        assert_eq!(read(&[file_box(b"ftyp", b"iso6"), free, whole.clone()].concat()), None);
    }
}

#[test]
fn times_that_overflow_are_refused() {
    let late = i64::MAX as u64;
    assert_eq!(read_all(&[Track { start: late - 100, ..video() }, audio()]), None);
    assert_eq!(read_all(&[Track { start: late + 1, ..video() }, audio()]), None);
    assert_eq!(read_all(&[Track { start: 0, long_edit: Some(i64::MAX), ..video() }, audio()]), None);
    assert_eq!(read_all(&[Track { start: late - 500, samples: 2, duration: 1000, ..audio() }]), None);
}

#[test]
fn samples_are_counted_up_to_the_limit() {
    let audio = |count| Track { has_sizes: false, declared: Some(count), ..audio() };
    assert_eq!(read_all(&[video(), audio(1 << 20)]), None);
    assert_eq!(read_all(&[video(), audio(MAXIMUM_SAMPLES + 1)]), None);
    let timing = read_all(&[video(), audio(MAXIMUM_SAMPLES)]).expect("timing");
    assert_eq!(timing.audio, span(75_922_432.0, 65_536.0 * 1024.0, 48000.0));

    let track = audio(MAXIMUM_SAMPLES);
    let run = |count| full(b"trun", 0, 0, &words(&[count]));
    let start = [full(b"tfhd", 0, 0, &words(&[2])), full(b"tfdt", 0, 0, &words(&[0]))].concat();
    let fragment = |second| file_box(b"traf", &[start.clone(), run(MAXIMUM_SAMPLES - 1), run(second)].concat());
    assert!(read(&[moov(std::slice::from_ref(&track)), moof(&fragment(1))].concat()).is_some());
    assert_eq!(read(&[moov(std::slice::from_ref(&track)), moof(&fragment(2))].concat()), None);
}

#[test]
fn damaged_bytes_never_panic() {
    for whole in [part(&[video(), audio()]), part(&[video(), primed_audio(AAC_WITHOUT_SBR)])] {
        for index in 0..whole.len() - 24 {
            for value in [0, 0x7f, 0x80, 0xff] {
                let mut damaged = whole.clone();
                damaged[index] = value;
                let _ = read(&damaged);
            }
        }
    }
}

#[test]
fn priming_of_plain_aac_starts_at_the_first_decode_time() {
    for config in [AAC, AAC_WITHOUT_SBR] {
        let timing = read_all(&[video(), primed_audio(config)]).expect("timing");
        assert_eq!(timing.audio, span(75_922_432.0, 3072.0, 48000.0));
    }
}

#[test]
fn priming_of_other_sound_is_left_to_ffmpeg() {
    let with_sbr: &[u8] = &[0x13, 0x10, 0x56, 0xe5, 0x98];
    let others: [&[u8]; 8] =
        [&[0x2b, 0x10, 0x88, 0x00], with_sbr, &[0x12, 0x10], &[0x11, 0x80], &[0x11, 0xc0], &[0x29, 0x90], &[0x11], &[]];
    for config in others {
        assert_eq!(read_all(&[video(), primed_audio(config)]), None, "{config:x?}");
    }
}

#[test]
fn a_box_cut_short_is_not_read_into_the_next_one() {
    let track = video();
    let header = full(b"tfhd", 0, FAST_START | 8, &words(&[track.id, track.duration]));
    let time = full(b"tfdt", 1, 0, &words(&[0]));
    let run = full(b"trun", 0, 1, &words(&[1, 0]));
    let fragment = moof(&file_box(b"traf", &[header, time, run].concat()));
    assert_eq!(read(&[moov(std::slice::from_ref(&track)), fragment].concat()), None);

    let extends = [full(b"trex", 0, 0, &words(&[track.id, 1])), file_box(b"free", &[0; 16])].concat();
    let movie = file_box(b"moov", &[trak(&track), file_box(b"mvex", &extends)].concat());
    assert_eq!(read(&[movie, moof(&traf(&track))].concat()), None);
}

#[test]
fn several_runs_and_tracks_are_read() {
    let text = Track { id: 3, handler: b"subt", entry: b"tx3g", samples: 4, ..audio() };
    let timing = read_all(&[video(), audio(), text]).expect("timing");
    assert_eq!(timing.video, span(39_543_000.0, 4000.0, 25000.0));
    assert_eq!(timing.audio, span(75_922_432.0, 3072.0, 48000.0));

    let runs = [
        full(b"trun", 0, 1, &words(&[0, 0])),
        full(b"trun", 0, 0x901, &words(&[2, 0, 1000, 3000, 1500, 0])),
        full(b"trun", 0, 0x901, &words(&[1, 0, 2500, 1000])),
    ];
    let start = [full(b"tfhd", 0, FAST_START, &words(&[1])), full(b"tfdt", 1, 0, &10_000u64.to_be_bytes())];
    let fragment = moof(&file_box(b"traf", &[start.concat(), runs.concat()].concat()));
    let movie = moov(&[Track { edits: vec![], ..video() }]);
    let timing = read(&[movie, fragment].concat()).expect("timing");
    assert_eq!(timing.video, span(13_000.0, 2000.0, 25000.0));
}

#[test]
fn the_first_of_two_equal_boxes_counts() {
    let track = Track { edits: vec![], ..video() };
    let other = Track { timescale: 90000, ..track.clone() };
    let fragment = moof(&traf(&track));
    let known = read(&[moov(std::slice::from_ref(&track)), fragment.clone()].concat());
    assert!(known.is_some());
    let movies = [moov(std::slice::from_ref(&track)), moov(std::slice::from_ref(&other))].concat();
    assert_eq!(read(&[movies, fragment.clone()].concat()), known);
    let tracks = moov(&[track.clone(), other]);
    assert_eq!(read(&[tracks, fragment].concat()), known);

    let times = [full(b"tfdt", 0, 0, &words(&[7])), full(b"tfdt", 0, 0, &words(&[9000]))].concat();
    let start = [full(b"tfhd", 0, 0, &words(&[1])), times, full(b"trun", 0, 0, &words(&[1]))].concat();
    let part = [moov(&[track]), moof(&file_box(b"traf", &start))].concat();
    assert_eq!(read(&part).and_then(|timing| timing.video), span(7.0, 1000.0, 25000.0));
}

#[test]
fn only_the_start_of_a_part_is_needed() {
    let whole = part(&[video(), audio()]);
    let start = whole.len() - 24;
    let length = 5_000_000_000 + start as u64;
    let mut long = whole[..start].to_vec();
    long.extend([&words(&[1])[..], b"mdat", &5_000_000_000u64.to_be_bytes()].concat());
    assert_eq!(part_timing(&long, length), PartTiming::Known(read(&whole).expect("timing")));
    assert_eq!(part_timing(&long[..start], length), PartTiming::NeedsBytes(start as u64 + 16));
}

#[test]
fn asking_for_more_bytes_ends_with_the_same_answer() {
    for seed in 0..4000 {
        let whole = support::part(seed);
        let length = whole.len() as u64;
        let (mut held, mut questions) = (0, 0);
        let answer = loop {
            match part_timing(&whole[..held], length) {
                PartTiming::NeedsBytes(count) => {
                    assert!(count > held as u64 && count <= length, "{count} of {length} with {held}, seed {seed}");
                    held = (count as usize).max(held * 2).min(whole.len());
                    questions += 1;
                }
                answer => break answer,
            }
        };
        assert_eq!(answer, part_timing(&whole, length), "seed {seed}");
        assert!(questions <= 18, "{questions} questions, seed {seed}");
    }
}
