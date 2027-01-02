use std::{
    env,
    f64::consts::{PI, TAU},
    fs,
    path::Path,
};
use telegram_sound::Captions;

struct Noise(u64);

impl Noise {
    fn next(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0
    }

    fn pick(&mut self, count: usize) -> usize {
        ((self.next() >> 20) % count as u64) as usize
    }

    fn one<T: Copy>(&mut self, of: &[T]) -> T {
        of[self.pick(of.len())]
    }

    fn sound(&mut self, count: usize) -> Vec<u8> {
        let (kind, level) = (self.pick(6), self.one(&[i16::MIN, i16::MAX, -1, 1]));
        (0..count)
            .flat_map(|index| {
                match kind {
                    0 => 0,
                    1 => [i16::MIN, i16::MAX][index % 2],
                    2 => self.pick(101) as i16 - 50,
                    3 => level,
                    _ => self.next() as i16,
                }
                .to_le_bytes()
            })
            .collect()
    }
}

struct Digest(u64);

impl Digest {
    fn number(&mut self, number: u64) {
        self.0 = (self.0 ^ number).wrapping_mul(0x100_0000_01b3);
    }

    fn add(&mut self, sound: &[[u8; 4]]) {
        self.number(sound.len() as u64);
        sound.iter().for_each(|sample| self.number(u32::from_le_bytes(*sample).into()));
    }
}

fn answers(rounds: u64) -> String {
    let (mut lines, mut output) = (format!("{rounds}\n"), vec![[0; 4]; 16_000]);
    for round in 0..rounds {
        let mut noise = Noise(round.wrapping_mul(0x9e37_79b9_7f4a_7c15) ^ 0x1234_5678_9abc_def1);
        let any = 8_000 + noise.pick(184_001);
        let rate = noise.one(&[
            8_000, 11_025, 15_999, 16_000, 16_001, 22_050, 24_000, 32_000, 44_100, 48_000, 48_000, 96_000, 192_000,
            any, any, any,
        ]);
        let (mut captions, mut digest) = (Captions::new(rate as i64).unwrap(), Digest(0xcbf2_9ce4_8422_2325));
        for _ in 0..12 {
            let any = noise.pick(6_000);
            let count = noise.one(&[0, 1, 2, 3, 31, 1_023, 1_024, 1_025, rate / 100, rate * 6 / 100, any, any]);
            let mut sound = noise.sound(count);
            sound.resize(sound.len() + noise.pick(2), 0xff);
            let written = captions.convert(&sound, &mut output).unwrap();
            digest.add(&output[..written]);
        }
        lines += &format!("{round} {rate} {:016x}\n", digest.0);
    }
    lines
}

#[test]
fn every_answer_equals_the_one_of_swift() {
    let path = env::var("SWIFT_CAPTIONS").unwrap_or_else(|_| {
        Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/captions.txt").to_string_lossy().into_owned()
    });
    let swift = fs::read_to_string(path).unwrap().replace('\r', "");
    let rust = answers(swift.lines().next().unwrap().parse().unwrap());
    let different: Vec<_> = swift.lines().zip(rust.lines()).filter(|(swift, rust)| swift != rust).take(10).collect();
    assert!(different.is_empty(), "{different:#?}");
    assert_eq!(swift.lines().count(), rust.lines().count());
}

#[test]
fn only_rates_of_swift_are_taken() {
    for rate in [i64::MIN, -48_000, 0, 7_999, 192_001, i64::MAX] {
        assert!(Captions::new(rate).is_none());
    }
    for rate in [8_000, 16_000, 192_000] {
        assert!(Captions::new(rate).is_some());
    }
}

#[test]
fn the_size_of_the_pieces_changes_nothing() {
    for rate in [8_000, 16_000, 22_050, 44_100, 48_000, 176_400, 192_000] {
        let sound = Noise(rate).sound(20_000);
        let mut whole = vec![[0; 4]; 50_000];
        let count = Captions::new(rate as i64).unwrap().convert(&sound, &mut whole).unwrap();
        for piece in [1, 7, 480, 1_024, 1_025, 5_000] {
            let (mut captions, mut output, mut written) =
                (Captions::new(rate as i64).unwrap(), vec![[0; 4]; 50_000], 0);
            for sound in sound.chunks(2 * piece) {
                let room = captions.room(sound);
                assert_eq!(captions.convert(sound, &mut output[written..written + room]), Some(room));
                written += room;
            }
            assert_eq!(written, count);
            assert_eq!(whole, output);
        }
    }
}

#[test]
fn a_buffer_that_is_too_small_changes_nothing() {
    for rate in [8_000, 16_000, 44_100, 48_000] {
        let sound = Noise(rate).sound(3_000);
        let mut captions = Captions::new(rate as i64).unwrap();
        captions.convert(&sound[..1_000], &mut [[0; 4]; 1_000]).unwrap();
        let (mut same, room) = (captions.clone(), captions.room(&sound));
        let mut output = vec![[7; 4]; room - 1];
        assert_eq!(captions.convert(&sound, &mut output), None);
        assert!(output.iter().all(|sample| *sample == [7; 4]));
        let (mut first, mut second) = (vec![[7; 4]; room + 1], vec![[7; 4]; room + 1]);
        assert_eq!(captions.convert(&sound, &mut first), Some(room));
        assert_eq!(same.convert(&sound, &mut second), Some(room));
        assert_eq!(first, second);
        assert_eq!(first[room], [7; 4]);
    }
}

fn floats(captions: &mut Captions, sound: &[u8]) -> Vec<f32> {
    let mut output = vec![[0; 4]; captions.room(sound)];
    assert_eq!(captions.convert(sound, &mut output), Some(output.len()));
    output.into_iter().map(f32::from_le_bytes).collect()
}

fn resampled(rate: usize, sound: &[u8], bytes: usize) -> Vec<f32> {
    let mut captions = Captions::new(rate as i64).unwrap();
    sound.chunks(bytes).flat_map(|sound| floats(&mut captions, sound)).collect()
}

fn int16(values: &[i16]) -> Vec<u8> {
    values.iter().flat_map(|value| value.to_le_bytes()).collect()
}

fn tone(frequency: f64, rate: usize) -> Vec<u8> {
    let sample = |at: usize| (0.5 * (TAU * frequency * at as f64 / rate as f64).sin()) as f32;
    int16(&(0..rate).map(|at| (sample(at) * 32_768.).round() as i16).collect::<Vec<_>>())
}

fn loudness(sound: impl ExactSizeIterator<Item = f64>) -> f64 {
    let count = sound.len() as f64;
    (sound.map(|sample| sample * sample).sum::<f64>() / count).sqrt()
}

fn speech(count: usize, rate: usize) -> Vec<u8> {
    let mut state = 7_u32;
    let values = (0..count).map(|index| {
        state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
        let time = index as f64 / rate as f64;
        let wave = |frequency: f64| (TAU * frequency * time).sin();
        let voice = 0.45 * wave(210.) + 0.2 * wave(1_330.) + 0.1 * wave(9_100.);
        let noise = f64::from((state >> 24) as u8 as i8);
        ((voice * 32_768.).round() + noise * 16.).clamp(-32_768., 32_767.) as i16
    });
    int16(&values.collect::<Vec<_>>())
}

fn reference(samples: &[f64], rate: usize, count: usize) -> Vec<f64> {
    let half = 8 * rate.div_ceil(16_000) as isize;
    let cutoff = 7_200. / rate as f64;
    let weights: Vec<f64> = (-half..=half)
        .map(|offset| {
            let x = PI * offset as f64;
            let sinc = if offset == 0 { 2. * cutoff } else { (2. * cutoff * x).sin() / x };
            let angle = x / half as f64;
            sinc * (0.42 + 0.5 * angle.cos() + 0.08 * (2. * angle).cos())
        })
        .collect();
    let gain: f64 = weights.iter().sum();
    let filtered = |start: usize| -> f64 {
        weights.iter().zip(&samples[start..]).map(|(weight, sample)| weight * sample).sum::<f64>() / gain
    };
    (0..count)
        .map(|index| {
            let position = (index * rate) as f64 / 16_000.;
            let (start, fraction) = (position as usize, position.fract());
            if fraction == 0. {
                filtered(start)
            } else {
                (1. - fraction) * filtered(start) + fraction * filtered(start + 1)
            }
        })
        .collect()
}

#[test]
fn samples_at_the_output_rate_are_only_scaled() {
    let mut captions = Captions::new(16_000).unwrap();
    assert_eq!(floats(&mut captions, &int16(&[0, 16_384, -16_384, -32_768])), [0., 0.5, -0.5, -1.]);
    let odd = floats(&mut captions, &[0x00, 0x80, 0xff, 0x7f, 0xff, 0xff, 0x01, 0x00, 0x00, 0x00, 0x42]);
    let bits: Vec<_> = odd.into_iter().map(f32::to_bits).collect();
    assert_eq!(bits, [0xbf80_0000, 0x3f7f_fe00, 0xb800_0000, 0x3800_0000, 0]);
    for sound in [&[][..], &[0x7f]] {
        assert!(floats(&mut captions, sound).is_empty());
    }
    assert!(floats(&mut Captions::new(48_000).unwrap(), &int16(&[16_384])).is_empty());
}

#[test]
fn fractional_rates_wait_for_the_next_window() {
    for (rate, lookahead, count) in [(44_100, 49, 480), (22_050, 33, 960), (11_025, 1, 1_920)] {
        let sound = int16(&vec![8_192; 3 * 441 + lookahead]);
        let next = if rate < 16_000 { 2 } else { 1 };
        for bytes in [sound.len(), 882] {
            let mut captions = Captions::new(rate).unwrap();
            let made: usize = sound.chunks(bytes).map(|sound| floats(&mut captions, sound).len()).sum();
            assert_eq!(made, count, "{rate} {bytes}");
            assert_eq!(floats(&mut captions, &[0, 0]).len(), next, "{rate} {bytes}");
        }
    }
}

#[test]
fn speech_stays_and_aliases_go() {
    let resampled = |frequency, rate| resampled(rate, &tone(frequency, rate), rate / 100 * 2);
    let after_start = |sound: &[f32]| loudness(sound[400..].iter().map(|&sample| f64::from(sample)));
    for rate in [48_000, 32_000, 44_100, 24_000] {
        let speech = resampled(1_000., rate);
        assert!(speech.len().abs_diff(16_000) <= 120, "{rate}");
        assert!((after_start(&speech) - 0.5 / 2_f64.sqrt()).abs() <= 0.02, "{rate}");
        let crossings = speech[400..].windows(2).filter(|pair| pair[0] < 0. && pair[1] >= 0.).count();
        assert!((crossings as f64 - 1_000. * (speech.len() - 400) as f64 / 16_000.).abs() <= 4., "{rate}");
        if rate >= 32_000 {
            assert!(after_start(&resampled(11_000., rate)) < 0.354 * 0.03, "{rate}");
        }
    }
}

#[test]
fn filtered_speech_matches_a_double_precision_reference() {
    for (rate, count) in [
        (22_050, 3_203),
        (24_000, 3_203),
        (32_000, 3_203),
        (44_100, 3_196),
        (48_000, 3_197),
        (96_000, 3_191),
        (192_000, 3_188),
    ] {
        let sound = speech(rate / 5 + 37, rate);
        let samples: Vec<f64> =
            floats(&mut Captions::new(16_000).unwrap(), &sound).into_iter().map(f64::from).collect();
        let expected = reference(&samples, rate, count);
        let output = resampled(rate, &sound, sound.len());
        assert_eq!(output.len(), count, "{rate}");
        for (actual, expected) in output.iter().zip(&expected) {
            assert!((f64::from(*actual) - expected).abs() <= 0.000_000_5, "{rate}");
        }
        let actual = loudness(output.iter().map(|&sample| f64::from(sample)));
        assert!((actual - loudness(expected.iter().copied())).abs() <= 0.000_001, "{rate}");
        let bits = |sound: &[f32]| sound.iter().map(|sample| sample.to_bits()).collect::<Vec<_>>();
        for bytes in [rate / 100 * 2, 6, 2_002] {
            assert_eq!(bits(&resampled(rate, &sound, bytes)), bits(&output), "{rate} {bytes}");
        }
    }
}
