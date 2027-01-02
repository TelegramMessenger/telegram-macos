use loom_bridge::{LoomBridgeAnswer, border, bytes, find, keep};
use std::ops::Range;
use std::sync::Mutex;
use telegram_media_mix::film::UPRIGHT;
use telegram_media_mix::film::{Cut, Edit, Film, Picture, Segment, Shot, Sound, Source, Timeline, Tone, ticks};
use telegram_media_mix::{Mix, Mixer, Transform, Want};

const WANT: usize = 5;
const FILE: i64 = 0;
const PLAN: i64 = 1;

border! {
    answer telegram_film_plan = plan;
    answer telegram_film_sound_open = sound_open;
}

border! {
    fill telegram_film_sound_read = sound_read;
}

struct Words<'a>(&'a [[u8; 8]]);

impl<'a> Words<'a> {
    fn new(input: &'a [u8]) -> Option<Self> {
        let (words, []) = input.as_chunks() else {
            return None;
        };
        Some(Self(words))
    }

    fn take<const COUNT: usize>(&mut self) -> Option<[i64; COUNT]> {
        let (words, rest) = self.0.split_first_chunk()?;
        self.0 = rest;
        Some(words.map(i64::from_le_bytes))
    }

    fn floats<const COUNT: usize>(&mut self) -> Option<[f64; COUNT]> {
        Some(self.take()?.map(|word| f64::from_bits(word.cast_unsigned())))
    }

    fn part(&mut self) -> Option<Self> {
        let [count] = self.take()?;
        let (part, rest) = self.0.split_at_checked(count.try_into().ok()?)?;
        self.0 = rest;
        Some(Self(part))
    }

    fn list<Item>(&mut self, mut item: impl FnMut(&mut Self) -> Option<Item>) -> Option<Vec<Item>> {
        let [count] = self.take()?;
        let mut items = Vec::with_capacity(self.0.len().min(count.try_into().ok()?));
        for _ in 0..count {
            items.push(item(self)?);
        }
        Some(items)
    }

    fn time(&mut self) -> Option<i64> {
        let [value, scale] = self.take()?;
        ticks(value, scale.try_into().ok()?)
    }

    fn span(&mut self) -> Option<Range<i64>> {
        let start = self.time()?;
        Some(start..start + self.time()?)
    }

    fn transform(&mut self) -> Option<Transform> {
        let [a, b, c, d, x, y] = self.floats()?;
        Some(Transform { matrix: [a, b, c, d], translation: [x, y] })
    }

    fn file(&mut self) -> Option<Film> {
        let duration = self.time()?;
        let picture = match self.take()? {
            [0] => None,
            _ => {
                let span = self.span()?;
                let [width, height, rate] = self.floats()?;
                let size = [width, height];
                Some(Picture { span, transform: self.transform()?, shot: Shot { size, rate } })
            }
        };
        let sounds = self.list(|words| {
            let span = words.span()?;
            let [rate, channels] = words.take()?;
            Some(Sound { span, rate: rate.try_into().ok()?, channels: channels.try_into().ok()? })
        })?;
        Some(Film::of_file(duration, picture, sounds))
    }

    fn picture(&mut self) -> Option<Timeline<Shot>> {
        let [id, start, end, _] = self.take()?;
        let _: [f64; 5] = self.floats()?;
        let transform = self.transform()?;
        self.transform()?;
        let segments = self.list(|words| {
            let [file, source, start, end] = words.take()?;
            let [width, height, rate, _, _] = words.floats()?;
            Some(Segment {
                file: file.try_into().ok()?,
                part: Shot { size: [width, height], rate },
                source,
                span: start..end,
            })
        })?;
        Some(Timeline { id: id.try_into().ok()?, transform, segments, span: start..end })
    }

    fn sound(&mut self) -> Option<Timeline<Tone>> {
        let [id, start, end] = self.take()?;
        let segments = self.list(|words| {
            let [file, stream, channels, rate, source, start, end] = words.take()?;
            let (stream, channels) = (stream.try_into().ok()?, channels.try_into().ok()?);
            Some(Segment {
                file: file.try_into().ok()?,
                part: Tone { stream, rate: rate.try_into().ok()?, channels },
                source,
                span: start..end,
            })
        })?;
        Some(Timeline { segments, span: start..end, ..Timeline::empty(id.try_into().ok()?) })
    }

    fn film(&mut self) -> Option<Film> {
        if self.0.is_empty() {
            return Some(Film::default());
        }
        let film = match self.take()? {
            [FILE] => self.file(),
            [PLAN] => {
                let _: [i64; 3] = self.take()?;
                self.floats::<2>()?;
                self.transform()?;
                let [length, _, _, _, last] = self.take()?;
                let mut numbers = || self.list(|words| words.take().map(|[number]| number));
                Some(Film {
                    length,
                    last: last.try_into().ok()?,
                    files: numbers()?.len(),
                    cuts: numbers()?,
                    pictures: self.list(Self::picture)?,
                    sounds: self.list(Self::sound)?,
                })
            }
            _ => None,
        };
        film.filter(|_| self.0.is_empty())
    }

    fn edit<'b>(&mut self, film: &'b Film) -> Option<Edit<'b>> {
        let [source, cut, start, end, at, track, keeps_transform] = self.take()?;
        Some(Edit {
            film,
            source: usize::try_from(source).map_or(Source::Picture, Source::Sound),
            cut: match cut {
                0 => Cut::Whole,
                1 => Cut::Track(start..end),
                _ => Cut::Film(start..end),
            },
            at,
            track: track.try_into().ok(),
            keeps_transform: keeps_transform != 0,
        })
    }
}

#[derive(Default)]
struct Plan(Vec<u8>);

impl Plan {
    fn words<const COUNT: usize>(&mut self, words: [i64; COUNT]) {
        self.0.extend_from_slice(words.map(i64::to_le_bytes).as_flattened());
    }

    fn floats<const COUNT: usize>(&mut self, numbers: [f64; COUNT]) {
        self.words(numbers.map(|number| number.to_bits().cast_signed()));
    }

    fn transform(&mut self, Transform { matrix: [a, b, c, d], translation: [x, y] }: Transform) {
        self.floats([a, b, c, d, x, y]);
    }

    fn film(&mut self, film: &Film, files: &[usize]) {
        let tones = || film.sounds.iter().flat_map(|track| &track.segments).map(|segment| segment.part);
        let rate = tones().map(|tone| tone.rate).max().unwrap_or(0);
        let channels = tones().map(|tone| tone.channels).max().unwrap_or(0);
        self.words([film.length, film.sound_end(), rate.into(), channels as i64, film.last.into()]);
        self.words([files.len() as i64]);
        files.iter().for_each(|file| self.words([*file as i64]));
        self.words([film.cuts.len() as i64]);
        film.cuts.iter().for_each(|cut| self.words([*cut]));
        self.words([film.pictures.len() as i64]);
        for track in &film.pictures {
            self.words([track.id.into(), track.span.start, track.span.end, track.step()]);
            let ([width, height], [across, down]) = (track.size(), track.oriented_size());
            self.floats([track.rate(), width, height, across, down]);
            self.transform(track.transform);
            self.transform(track.orientation(track.size()));
            self.words([track.segments.len() as i64]);
            for segment in &track.segments {
                self.words([segment.file as i64, segment.source, segment.span.start, segment.span.end]);
                let [width, height] = segment.part.size;
                let [x, y] = track.orientation(segment.part.size).translation;
                self.floats([width, height, segment.part.rate, x, y]);
            }
        }
        self.words([film.sounds.len() as i64]);
        for track in &film.sounds {
            self.words([track.id.into(), track.span.start, track.span.end, track.segments.len() as i64]);
            for segment in &track.segments {
                let Tone { stream, rate, channels } = segment.part;
                self.words([segment.file as i64, stream as i64, channels as i64, rate.into()]);
                self.words([segment.source, segment.span.start, segment.span.end]);
            }
        }
    }
}

fn plan(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut words = Words::new(input)?;
        let mut film = words.part()?.film()?;
        let mut plan = Plan(Vec::with_capacity(input.len() * 2));
        plan.words([PLAN]);
        match words.take()? {
            [0] => plan.words([0; 11]),
            [1] => {
                let source = words.part()?.film()?;
                let (id, clip) = film.insert(&words.edit(&source)?)?;
                plan.words([id.into(), clip.start, clip.end]);
                let shown = source.pictures.first();
                plan.floats(shown.map_or([0.0; 2], Timeline::size));
                plan.transform(shown.map_or(UPRIGHT, |track| track.transform));
            }
            _ => return None,
        }
        let files = film.keep_used_files()?;
        plan.film(&film, &files);
        let ends: Vec<_> = words.0.iter().map(|end| i64::from_le_bytes(*end)).collect();
        for span in film.spans(&ends) {
            plan.words([span.start, span.end]);
        }
        Some(plan.0)
    })
}

fn sound_open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let film = Words::new(input)?.film()?;
            Some(Mutex::new(Mixer::new(&film, id as u32, (id >> 32) as usize)?))
        },
    )
}

fn sound_read(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(mixer) = find::<Mutex<Mixer>>(id) else {
        return false;
    };
    let Ok(mut mixer) = mixer.lock() else {
        return false;
    };
    read(&mut mixer, input, output).is_some()
}

fn read(mixer: &mut Mixer, input: &[u8], output: &mut [u8]) -> Option<()> {
    let (input, []) = input.as_chunks::<4>() else {
        return None;
    };
    let (output, []) = output.as_chunks_mut::<4>() else {
        return None;
    };
    let (samples, want) = output.split_at_mut(output.len().checked_sub(WANT)?);
    let ([low, high, few, many], input) = input.split_first_chunk()?;
    let frames = usize::try_from(long(*few, *many)).ok()?;
    if !samples.is_empty() && Some(samples.len()) != frames.checked_mul(mixer.channels()) {
        return None;
    }
    let (volumes, mut input) = input.split_at_checked(mixer.voices())?;
    while let Some((&[low, high, scale, count], rest)) = input.split_first_chunk() {
        let (part, rest) = rest.split_at_checked(u32::from_le_bytes(count) as usize)?;
        input = rest;
        let time = ticks(long(low, high), i32::from_le_bytes(scale));
        mixer.add(time.map(|time| (time, part.iter().map(|sample| f32::from_le_bytes(*sample)))))?;
    }
    if !input.is_empty() {
        return None;
    }
    let volumes: Vec<_> = volumes.iter().map(|volume| f32::from_le_bytes(*volume)).collect();
    let words = match mixer.mix(long(*low, *high), frames, &volumes)? {
        Mix::Ready(mixed) => {
            samples.iter_mut().zip(mixed).for_each(|(sample, mixed)| *sample = mixed.to_le_bytes());
            if samples.is_empty() {
                mixer.hold();
            }
            [0; WANT]
        }
        Mix::Wants(Want { voice, segment, seek, frames }) => {
            let seek = seek.unwrap_or(-1);
            [voice as u32 + 1, segment as u32, seek as u32, (seek >> 32) as u32, frames.try_into().ok()?]
        }
    };
    want.iter_mut().zip(words).for_each(|(place, word)| *place = word.to_le_bytes());
    Some(())
}

fn long(low: [u8; 4], high: [u8; 4]) -> i64 {
    i64::from(i32::from_le_bytes(high)) << 32 | i64::from(u32::from_le_bytes(low))
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::loom_bridge_free;

    const SECOND: i64 = 705_600_000;
    const CUT: [i64; 7] = [0, 1, SECOND / 4, SECOND / 2, 0, 0, 0];

    fn bits<const COUNT: usize>(numbers: [f64; COUNT]) -> [i64; COUNT] {
        numbers.map(|number| number.to_bits().cast_signed())
    }

    fn movie() -> Vec<i64> {
        let shot = bits([8.0, 4.0, 10.0, 0.0, 1.0, -1.0, 0.0, 4.0, 0.0]);
        [&[FILE, 3, 1, 1, 1, 2, 3, 2][..], &shot, &[1, 0, 1, 1, 1, 48000, 1]].concat()
    }

    fn input(words: &[i64]) -> Vec<u8> {
        words.iter().flat_map(|word| word.to_le_bytes()).collect()
    }

    fn planned(film: &[i64], source: Option<&[i64]>, rest: &[i64]) -> Option<Vec<i64>> {
        let source = source.map_or(vec![0], |source| [&[1, source.len() as i64], source].concat());
        let answer = plan(0, &input(&[&[film.len() as i64], film, &source, rest].concat()));
        let bytes = find::<Vec<u8>>(answer.id)?;
        assert!(answer.state == 0 && loom_bridge_free(answer.id));
        let words = bytes.as_chunks().0.iter();
        Some(words.map(|word| i64::from_le_bytes(*word)).collect())
    }

    #[test]
    fn a_plan_lists_the_tracks_their_clips_and_the_spans() {
        let half = SECOND / 2;
        let turned = bits([0.0, 1.0, -1.0, 0.0, 4.0, 0.0]);
        let of_file = [
            &[PLAN, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3 * SECOND, SECOND, 48000, 1, 2, 1, 0, 0][..],
            &[1, 1, half, 2 * SECOND, 9000],
            &bits([10.0, 8.0, 4.0, 4.0, 8.0]),
            &turned,
            &bits([0.0, -1.0, 1.0, 0.0, 0.0, 8.0]),
            &[1, 0, half, half, 2 * SECOND],
            &bits([8.0, 4.0, 10.0, 0.0, 8.0]),
            &[1, 2, 0, SECOND, 1, 0, 0, 1, 48000, 0, 0, SECOND],
        ];
        assert_eq!(planned(&movie(), None, &[]).unwrap(), of_file.concat());
        let edit = [0, 2, half, 3 * half, 0, -1, 0];
        let clip = planned(&[], Some(&movie()), &[&edit[..], &[half / 2, 0]].concat()).unwrap();
        assert_eq!(clip[..6], [&[PLAN, 1, half, SECOND][..], &bits([8.0, 4.0])].concat());
        assert_eq!(clip[6..12], turned);
        assert_eq!(clip[12..21], [half, half, 48000, 1, 1, 1, 0, 0, 0]);
        assert_eq!(clip[21..33], [1, 1, 0, half, 1, 0, 0, 1, 48000, half, 0, half]);
        assert_eq!(clip[33..], [0, half / 2, half / 2, half]);
        assert_eq!(planned(&[], None, &[]).unwrap(), [&[PLAN][..], &[0; 20]].concat());
    }

    #[test]
    fn a_plan_is_a_film_to_go_on_with() {
        let plan = planned(&movie(), None, &[]).unwrap();
        assert_eq!(planned(&plan, None, &[]).unwrap(), plan);
        let picture = [-1, 1, SECOND / 2, SECOND, SECOND, 0, 1];
        let once = planned(&[], Some(&movie()), &picture).unwrap();
        assert_eq!(planned(&[], Some(&plan), &picture).unwrap(), once);
        let twice = planned(&once, Some(&plan), &[0, 0, 0, 0, SECOND, 0, 0]).unwrap();
        assert_eq!(twice[..4], [PLAN, 2, 0, SECOND]);
        assert_eq!(twice[12..25], [2 * SECOND, 2 * SECOND, 48000, 1, 2, 2, 0, 1, 2, SECOND, 3 * SECOND / 2, 1, 1]);
        assert_eq!(twice[twice.len() - 12..], [1, 2, 0, 2 * SECOND, 1, 1, 0, 1, 48000, 0, SECOND, 2 * SECOND]);
        assert_eq!(planned(&twice, None, &[]).unwrap()[12..], twice[12..]);
        assert_eq!(once[32..38], movie()[11..17]);
        let mut fast = movie();
        fast[8..11].copy_from_slice(&bits([16.0, 4.0, 20.0]));
        let joined = planned(&once, Some(&fast), &[-1, 2, 0, SECOND, SECOND, 1, 0]).unwrap();
        assert_eq!(joined[..4], [PLAN, 1, 0, SECOND]);
        let (wide, narrow) = (bits([16.0, 4.0, 20.0, 0.0, 16.0]), bits([8.0, 4.0, 10.0, 0.0, 8.0]));
        assert_eq!(
            joined[joined.len() - 15..],
            [&wide[..], &[1, SECOND / 2, 2 * SECOND, 5 * SECOND / 2], &narrow, &[0]].concat()
        );
        assert_eq!(joined[17..20], [2, 1, 0]);
        let again = planned(&joined, None, &[]).unwrap();
        assert_eq!((&again[12..18], &again[20..]), (&joined[12..18], &joined[20..]));
        assert_eq!(again[18..20], [0, 1]);
    }

    #[test]
    fn broken_films_are_refused() {
        let whole = movie();
        let plan = planned(&[], Some(&whole), &CUT).unwrap();
        for film in [&whole, &plan] {
            for count in 1..film.len() {
                assert_eq!(planned(&film[..count], None, &[]), None, "{count}");
                assert!(sound_open(48000 | 1 << 32, &input(&film[..count])).state != 0);
            }
            assert_eq!(planned(&[film, &[0][..]].concat(), None, &[]), None);
        }
        assert!(plan[18..20] == [0, 0] && planned(&[&plan[..26], &[1], &plan[27..]].concat(), None, &[]).is_none());
        for (place, value) in [(0, 2), (2, 0), (2, i64::MAX), (1, -1), (17, -1), (17, i64::MAX), (22, -1), (23, -1)] {
            let mut film = movie();
            film[place] = value;
            assert_eq!(planned(&film, None, &[]), None, "{place}");
        }
        assert!((0..CUT.len()).all(|count| planned(&[], Some(&whole), &CUT[..count]).is_none()));
        assert_eq!(planned(&[], Some(&whole), &[1, 0, 0, 0, 0, -1, 0]), None);
        assert!(super::plan(0, &input(&[0, 2])).state != 0);
        assert!([-1, 0].iter().all(|source| planned(&whole, Some(&[]), &[*source, 0, 0, 0, 0, -1, 0]).is_none()));
        assert!(super::plan(0, &input(&[0, 0])[1..]).state != 0 && super::plan(0, &input(&[-1, 0])).state != 0);
        assert!(sound_open(48000 | 3 << 32, &input(&whole)).state != 0);
        assert!(sound_open(48000 | 1 << 32, &input(&whole)[1..]).state != 0);
    }

    #[test]
    fn sound_is_asked_for_given_and_mixed() {
        let mixer = sound_open(48000 | 1 << 32, &input(&planned(&[], Some(&movie()), &CUT).unwrap())).id;
        let read = |words: &[u32], size| {
            let bytes: Vec<_> = words.iter().flat_map(|word| word.to_le_bytes()).collect();
            let mut output = vec![9; size];
            let words = |output: Vec<u8>| output.as_chunks().0.iter().map(|word| u32::from_le_bytes(*word)).collect();
            sound_read(mixer, &bytes, &mut output).then(|| -> Vec<u32> { words(output) })
        };
        let (volume, level) = (0.5_f32.to_bits(), 0.25_f32.to_bits());
        let [low, high] = [(SECOND / 4) as u32, 0];
        let first = [0, 0, 2, 0, volume, 0, 0, 1, 1, level];
        let block = &first[..5];
        assert_eq!(read(block, 20).unwrap(), [1, 0, low, high, 2]);
        for words in [&first[..], block] {
            assert_eq!(read(words, 28).unwrap()[2..], [1, 0, u32::MAX, u32::MAX, 2]);
        }
        let given = [0, 0, 2, 0, volume, 12000, 0, 48000, 1, level, 0, 0, 0, 0];
        let mixed = [0.125_f32.to_bits(), 0, 0, 0, 0, 0, 0];
        assert_eq!(read(&given, 28).unwrap(), mixed);
        assert_eq!(read(block, 20).unwrap(), [0; WANT]);
        assert_eq!(read(&[0, 0, 2, 0, 0], 28).unwrap(), mixed);
        assert_eq!(read(&[0, 0, 2, 0, 0], 28).unwrap(), [0; 7]);
        assert_eq!(read(&[2, 0, 2, 0, volume], 28).unwrap(), [0; 7]);
        for wrong in [&given[..13], &given[..9], &given[..4], &[0; 6], &[0, 0, 2, u32::MAX, 0], &given] {
            assert_eq!(read(wrong, 28), None);
        }
        assert!([16, 19, 24, 30, 32].iter().all(|size| read(block, *size).is_none()));
        assert!(loom_bridge_free(mixer) && read(block, 28).is_none());
    }
}
