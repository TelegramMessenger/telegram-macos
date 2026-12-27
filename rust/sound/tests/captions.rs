use std::{env, fs, path::Path};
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

    fn add(&mut self, sound: &[f32]) {
        self.number(sound.len() as u64);
        sound.iter().for_each(|sample| self.number(sample.to_bits().into()));
    }
}

fn answers(rounds: u64) -> String {
    let (mut lines, mut output) = (format!("{rounds}\n"), vec![0.; 16_000]);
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
        let mut whole = vec![0.; 50_000];
        let count = Captions::new(rate as i64).unwrap().convert(&sound, &mut whole).unwrap();
        for piece in [1, 7, 480, 1_024, 1_025, 5_000] {
            let (mut captions, mut output, mut written) = (Captions::new(rate as i64).unwrap(), vec![0.; 50_000], 0);
            for sound in sound.chunks(2 * piece) {
                let room = captions.room(sound);
                assert_eq!(captions.convert(sound, &mut output[written..written + room]), Some(room));
                written += room;
            }
            assert_eq!(written, count);
            assert!(whole.iter().zip(&output).all(|(whole, output)| whole.to_bits() == output.to_bits()));
        }
    }
}

#[test]
fn a_buffer_that_is_too_small_changes_nothing() {
    for rate in [8_000, 16_000, 44_100, 48_000] {
        let sound = Noise(rate).sound(3_000);
        let mut captions = Captions::new(rate as i64).unwrap();
        captions.convert(&sound[..1_000], &mut [0.; 1_000]).unwrap();
        let (mut same, room) = (captions.clone(), captions.room(&sound));
        let mut output = vec![7.; room - 1];
        assert_eq!(captions.convert(&sound, &mut output), None);
        assert!(output.iter().all(|sample| *sample == 7.));
        let (mut first, mut second) = (vec![7.; room + 1], vec![7.; room + 1]);
        assert_eq!(captions.convert(&sound, &mut first), Some(room));
        assert_eq!(same.convert(&sound, &mut second), Some(room));
        assert_eq!(first, second);
        assert_eq!(first[room], 7.);
    }
}
