use std::ops::Range;
use telegram_media_mix::film::{Cut, Edit, Film, SECOND, Sound, Source, ticks};
use telegram_media_mix::{Mix, Mixer, Track, Want, frame_at};

const PART: i64 = 1024;
const NOTHING: Option<(i64, std::vec::IntoIter<f32>)> = None;

struct Song {
    rate: u32,
    channels: usize,
    frames: i64,
    sample: fn(i64, usize) -> f32,
    time: fn(i64) -> i64,
}

impl Song {
    fn film(&self) -> Film {
        let length = ticks(self.frames, self.rate as i32).unwrap();
        Film::of_file(0, None, vec![Sound { span: 0..length, rate: self.rate, channels: self.channels }])
    }
}

fn song(rate: u32, channels: usize, frames: i64, sample: fn(i64, usize) -> f32) -> Song {
    Song { rate, channels, frames, sample, time: |frame| frame }
}

struct Player<'a> {
    mixer: Mixer,
    files: Vec<&'a Song>,
    sources: Vec<Vec<usize>>,
    places: Vec<i64>,
    seeks: usize,
    parts: usize,
    calls: usize,
}

impl<'a> Player<'a> {
    fn new(film: &Film, files: Vec<&'a Song>, rate: u32, channels: usize) -> Self {
        let sources: Vec<Vec<_>> =
            film.sounds.iter().map(|track| track.segments.iter().map(|segment| segment.file).collect()).collect();
        let (mixer, places) = (Mixer::new(film, rate, channels).unwrap(), vec![0; sources.len()]);
        Self { mixer, files, sources, places, seeks: 0, parts: 0, calls: 0 }
    }

    fn give(&mut self, want: Want) {
        let song = self.files[self.sources[want.voice][want.segment]];
        let place = &mut self.places[want.voice];
        if let Some(time) = want.seek {
            self.seeks += 1;
            *place = (time as f64 / SECOND as f64 * f64::from(song.rate)) as i64 / PART * PART;
        }
        let mut missing = want.frames as i64;
        while missing > 0 {
            let part = *place..(*place + PART).min(song.frames);
            if part.is_empty() {
                self.mixer.add(NOTHING).unwrap();
                return;
            }
            (self.parts, *place, missing) = (self.parts + 1, part.end, missing - (part.end - part.start));
            let time = ticks((song.time)(part.start), song.rate as i32).unwrap();
            let samples = part.flat_map(|frame| (0..song.channels).map(move |channel| (song.sample)(frame, channel)));
            self.mixer.add(Some((time, samples.collect::<Vec<_>>().into_iter()))).unwrap();
        }
    }

    fn read(&mut self, start: i64, frames: usize, volumes: &[f32]) -> Vec<f32> {
        loop {
            self.calls += 1;
            match self.mixer.mix(start, frames, volumes).unwrap() {
                Mix::Ready(mixed) => return mixed.to_vec(),
                Mix::Wants(want) => self.give(want),
            }
        }
    }

    fn all(&mut self, blocks: &[usize], range: Range<i64>, volumes: &[f32]) -> Vec<f32> {
        let (mut start, mut mixed) = (range.start, Vec::new());
        for block in blocks.iter().cycle() {
            let frames = (*block as i64).min(range.end - start);
            if frames <= 0 {
                break;
            }
            mixed.extend(self.read(start, frames as usize, volumes));
            start += frames;
        }
        mixed
    }
}

fn insert(film: &mut Film, source: &Film, cut: Cut, at: i64, track: Option<i32>) -> i32 {
    let edit = Edit { film: source, source: Source::Sound(0), cut, at, track, keeps_transform: false };
    film.insert(&edit).unwrap().0
}

fn noise(frame: i64, channel: usize) -> f32 {
    ((frame * 37 + channel as i64 * 11) % 101 - 50) as f32 / 64.0
}

#[test]
fn channels_and_volumes_are_mixed() {
    let stereo = song(48000, 2, 24000, |_, channel| if channel == 0 { 0.5 } else { 0.25 });
    let mono = song(48000, 1, 12000, |_, _| 0.125);
    let mut film = Film::default();
    insert(&mut film, &stereo.film(), Cut::Whole, 0, None);
    insert(&mut film, &mono.film(), Cut::Whole, SECOND / 4, None);
    let files = vec![&stereo, &mono];
    let both = Player::new(&film, files.clone(), 48000, 2).all(&[8192], 0..24000, &[1.0, 1.0]);
    assert_eq!(both[..24000], [0.5, 0.25].repeat(12000));
    assert_eq!(both[24000..], [0.625, 0.375].repeat(12000));
    let one = Player::new(&film, files.clone(), 48000, 1).read(0, 1, &[1.0, 1.0]);
    assert!((one[0] - 0.75 * 0.5_f32.sqrt()).abs() < 1e-6);
    let mut player = Player::new(&film, files.clone(), 48000, 2);
    assert_eq!([1.0, 0.5].map(|volume| player.read(0, 1, &[volume, 1.0])), [[0.5, 0.25], [0.25, 0.125]]);
    let quiet = Player::new(&film, files, 48000, 2).all(&[8192], 0..24000, &[0.0, 0.5]);
    assert_eq!(quiet, [[0.0; 2].repeat(12000), [0.0625; 2].repeat(12000)].concat());
}

#[test]
fn blocks_of_any_size_give_the_sound_of_one_pass() {
    for (rate, source, output, channels) in
        [(44100, 1, 48000, 2), (48000, 2, 44100, 1), (8000, 1, 48000, 1), (48000, 2, 48000, 2)]
    {
        let song = song(rate, source, i64::from(rate), noise);
        let mut film = Film::default();
        insert(&mut film, &song.film(), Cut::Track(SECOND / 7..SECOND / 2), SECOND / 9, None);
        let track = Track::new(rate, output, source, channels).unwrap();
        let segment = &film.sounds[0].segments[0];
        let part = frame_at(segment.span.start, output)..frame_at(segment.span.end, output);
        let samples: Vec<_> =
            (0..song.frames).flat_map(|frame| (0..source).map(move |channel| noise(frame, channel))).collect();
        let end = part.end + 100;
        let mut expected = vec![0.0; end as usize * channels];
        let target = &mut expected[part.start as usize * channels..part.end as usize * channels];
        let offset = (segment.source - segment.span.start) as f64 / SECOND as f64 * f64::from(rate);
        if rate == output {
            let first = (segment.source as f64 / SECOND as f64 * f64::from(rate) + 0.000_01).floor() as usize;
            assert!(track.add(&samples, 0, first, 0.0, 0.5, target));
        } else {
            assert!(track.add(&samples, 0, part.start as usize, offset, 0.5, target));
        }
        for blocks in [&[8192][..], &[1600], &[1, 700, 33, 5000]] {
            let mut player = Player::new(&film, vec![&song], output, channels);
            assert!(player.all(blocks, 0..end, &[0.5]) == expected, "{rate} to {output}, {blocks:?}");
            assert_eq!(player.seeks, 1);
        }
    }
}

#[test]
fn a_block_asks_for_what_it_misses_and_no_more() {
    let song = song(48000, 1, 48000, noise);
    let mut player = Player::new(&song.film(), vec![&song], 48000, 1);
    let want = |seek, frames| Mix::Wants(Want { voice: 0, segment: 0, seek, frames });
    assert_eq!(player.mixer.mix(0, 1500, &[1.0]), Some(want(Some(0), 1500)));
    assert_eq!(player.mixer.mix(0, 1500, &[1.0]), Some(want(Some(0), 1500)));
    player.all(&[1500], 0..1500, &[1.0]);
    assert_eq!((player.parts, player.calls), (2, 2));
    player.read(1500, 500, &[1.0]);
    assert_eq!((player.parts, player.calls), (2, 3));
    assert_eq!(player.mixer.mix(2000, 100, &[1.0]), Some(want(None, 52)));
    let slow = self::song(24000, 1, 24000, noise);
    let mut filtered = Mixer::new(&slow.film(), 48000, 1).unwrap();
    assert_eq!(filtered.mix(0, 8, &[1.0]), Some(want(Some(0), 20)));
}

#[test]
fn jumps_seek_and_short_steps_read_on() {
    let song = song(48000, 1, 480_000, noise);
    let mut player = Player::new(&song.film(), vec![&song], 48000, 1);
    for (start, seeks) in [(0, 1), (100, 1), (40_000, 1), (39_000, 2), (200_000, 3), (200_100, 3)] {
        let expected: Vec<_> = (start..start + 100).map(|frame| noise(frame, 0)).collect();
        assert_eq!(player.read(start, 100, &[1.0]), expected);
        assert_eq!(player.seeks, seeks, "{start}");
    }
}

#[test]
fn clips_on_one_track_follow_each_other_inside_a_block() {
    let (first, second) = (song(48000, 1, 4800, |_, _| 0.25), song(44100, 2, 44100, |_, _| 0.5));
    let mut film = Film::default();
    let id = insert(&mut film, &first.film(), Cut::Whole, 0, None);
    insert(&mut film, &second.film(), Cut::Track(SECOND / 2..3 * SECOND / 5), SECOND / 5, Some(id));
    insert(&mut film, &first.film(), Cut::Track(0..SECOND / 20), 3 * SECOND / 10, Some(id));
    let mut player = Player::new(&film, vec![&first, &second, &first], 48000, 1);
    let mixed = player.read(0, 20_000, &[1.0]);
    for (range, level) in [(0..4800, 0.25), (4800..9600, 0.0), (14_400..16_800, 0.25), (16_800..20_000, 0.0)] {
        assert!(mixed[range].iter().all(|sample| *sample == level));
    }
    let both = 0.5_f32.sqrt();
    assert!(mixed[9600..14_400].iter().all(|sample| (sample - both).abs() < 0.01));
    assert_eq!((player.seeks, film.sounds.len()), (3, 1));
}

#[test]
fn a_long_silence_keeps_its_length() {
    const PAUSE: i64 = 90 * 8000;
    let time = |frame| if frame < 8192 { frame } else { frame + PAUSE };
    let level = |frame, _| if frame < 8192 { 0.25 } else { 0.5 };
    let song = Song { time, ..song(8000, 1, 800_000 - PAUSE, level) };
    let film = Film::of_file(0, None, vec![Sound { span: 0..100 * SECOND, rate: 8000, channels: 1 }]);
    let mut player = Player::new(&film, vec![&song], 8000, 1);
    let mixed = player.all(&[8192], 0..800_000, &[1.0]);
    let expected = |frame| {
        if frame < 8192 {
            0.25
        } else if frame < 8192 + PAUSE {
            0.0
        } else {
            0.5
        }
    };
    assert!((0..).zip(&mixed).all(|(frame, sample)| *sample == expected(frame)));
    assert_eq!((mixed.len(), player.seeks), (800_000, 1));
}

#[test]
fn sound_far_in_the_future_is_silence() {
    let time = |frame| if frame < 4096 { frame } else { i64::MAX };
    let song = Song { time, ..song(48000, 2, 48000, |_, _| 0.5) };
    let mixed = Player::new(&song.film(), vec![&song], 48000, 2).all(&[8192], 0..28_800, &[1.0]);
    assert!(mixed.iter().enumerate().all(|(index, sample)| *sample == if index < 8192 { 0.5 } else { 0.0 }));
}

#[test]
fn parts_that_overlap_are_heard_once_and_the_end_is_silent() {
    let film = Film::of_file(0, None, vec![Sound { span: 0..SECOND, rate: 48000, channels: 1 }]);
    let mut mixer = Mixer::new(&film, 48000, 1).unwrap();
    assert!(matches!(mixer.mix(0, 8, &[1.0]), Some(Mix::Wants(_))));
    let at = |frame: i64| frame * SECOND / 48000;
    mixer.add(Some((at(0), vec![1.0, 2.0, 3.0].into_iter()))).unwrap();
    mixer.add(Some((at(1), vec![7.0, 8.0, 4.0].into_iter()))).unwrap();
    for frame in [3, 0] {
        mixer.add(Some((at(frame), vec![9.0].into_iter()))).unwrap();
    }
    mixer.add(Some((at(5), vec![6.0].into_iter()))).unwrap();
    assert!(matches!(mixer.mix(0, 8, &[1.0]), Some(Mix::Wants(Want { seek: None, frames: 2, .. }))));
    mixer.add(NOTHING).unwrap();
    assert_eq!(mixer.mix(0, 8, &[1.0]), Some(Mix::Ready(&[1.0, 2.0, 3.0, 4.0, 0.0, 6.0, 0.0, 0.0])));
    assert_eq!(mixer.mix(8, 4, &[1.0]), Some(Mix::Ready(&[0.0; 4])));
}

#[test]
fn a_block_that_was_left_starts_again() {
    let (first, second) = (song(48000, 1, 4800, |_, _| 0.25), song(48000, 1, 4800, |_, _| 0.5));
    let mut film = Film::default();
    insert(&mut film, &first.film(), Cut::Whole, 0, None);
    insert(&mut film, &second.film(), Cut::Whole, 0, None);
    let mut player = Player::new(&film, vec![&first, &second], 48000, 1);
    let Some(Mix::Wants(want)) = player.mixer.mix(0, 100, &[1.0, 1.0]) else { panic!() };
    player.give(want);
    assert!(matches!(player.mixer.mix(0, 100, &[1.0, 1.0]), Some(Mix::Wants(Want { voice: 1, .. }))));
    assert_eq!(player.read(50, 100, &[0.5, 1.0]), [0.625; 100]);
    for (start, frames) in [(4750, 100), (0, 50)] {
        let mut player = Player::new(&film, vec![&first, &second], 48000, 1);
        for _ in 0..2 {
            let Some(Mix::Wants(want)) = player.mixer.mix(0, 100, &[1.0, 1.0]) else { panic!() };
            player.give(want);
        }
        let heard = (4800 - start).min(frames) as usize;
        let expected = [vec![0.75; heard], vec![0.0; frames as usize - heard]].concat();
        assert_eq!(player.read(start, frames as usize, &[1.0, 1.0]), expected);
    }
}

#[test]
fn a_muted_track_is_never_asked_for() {
    let song = song(48000, 1, 4800, noise);
    let mut player = Player::new(&song.film(), vec![&song], 48000, 1);
    assert_eq!(player.all(&[1024], 0..4800, &[0.0]), [0.0; 4800]);
    assert_eq!((player.seeks, player.parts), (0, 0));
}

#[test]
fn a_sound_that_ended_early_is_not_asked_for_again() {
    let song = song(8000, 1, 1000, |_, _| 0.5);
    let film = Film::of_file(0, None, vec![Sound { span: 0..5 * SECOND, rate: 8000, channels: 1 }]);
    let mut player = Player::new(&film, vec![&song], 8000, 1);
    let mixed = player.all(&[1000, 19_000], 0..40_000, &[1.0]);
    assert!(mixed.iter().enumerate().all(|(frame, sample)| *sample == if frame < 1000 { 0.5 } else { 0.0 }));
    assert_eq!((player.seeks, player.parts), (1, 1));
}

#[test]
fn clips_of_other_rates_and_channels_share_a_track() {
    let songs = [(44100, 1), (48000, 1), (48000, 2), (44100, 2)]
        .map(|(rate, channels)| song(rate, channels, 9600, |_, channel| [0.5, 0.25][channel]));
    let mut film = Film::default();
    for (index, song) in songs.iter().enumerate() {
        insert(&mut film, &song.film(), Cut::Track(0..SECOND / 10), index as i64 * SECOND / 10, Some(1));
    }
    let mixed = Player::new(&film, songs.iter().collect(), 48000, 2).read(0, 19_200, &[1.0]);
    assert_eq!(film.sounds.len(), 1);
    for (clip, song) in mixed.as_chunks::<9600>().0.iter().zip(&songs) {
        let right = if song.channels == 2 { 0.25 } else { 0.5 };
        let is_heard = |pair: &[f32; 2]| (pair[0] - 0.5).abs() < 0.01 && (pair[1] - right).abs() < 0.01;
        assert!(clip[400..9200].as_chunks().0.iter().all(is_heard));
    }
}

#[test]
fn wrong_questions_are_refused() {
    let song = song(48000, 2, 48000, noise);
    assert!(Mixer::new(&song.film(), 48000, 0).is_none());
    assert!(Mixer::new(&song.film(), 48000, 3).is_none());
    assert!(Mixer::new(&song.film(), 0, 2).is_none());
    let mut mixer = Mixer::new(&song.film(), 48000, 2).unwrap();
    assert_eq!(mixer.add(NOTHING), None);
    assert_eq!(mixer.mix(0, 10, &[]), None);
    assert_eq!(mixer.mix(0, usize::MAX, &[1.0]), None);
    assert_eq!(mixer.mix(0, 1 << 26, &[1.0]), None);
    assert_eq!(mixer.mix(i64::MAX, 10, &[1.0]), None);
    assert!(matches!(mixer.mix(0, 10, &[1.0]), Some(Mix::Wants(_))));
    assert_eq!(mixer.add(Some((0, vec![0.0; 3].into_iter()))), None);
    mixer.add(Some((0, vec![0.0; 20].into_iter()))).unwrap();
    assert_eq!(mixer.mix(0, 10, &[1.0]), Some(Mix::Ready(&[0.0; 20])));
    assert_eq!(mixer.add(Some((0, vec![0.0; 20].into_iter()))), None);
    assert_eq!(Mixer::new(&song.film(), 2000, 2).unwrap().mix(0, 10, &[1.0]), None);
}
