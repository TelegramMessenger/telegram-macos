use std::{env, fs, path::Path};
use telegram_sound::{
    Decoder, Encoder, FRAME, Gather, LARGEST_PACKET, LARGEST_SOUND, Levels, Message, Pages, Rate, Reader, again,
    stored_samples, trim, waveform,
};

struct Digest(u64);

impl Digest {
    fn new() -> Self {
        Self(0xcbf2_9ce4_8422_2325)
    }

    fn add(&mut self, bytes: &[u8]) {
        self.number(bytes.len() as u64);
        self.0 = bytes.iter().fold(self.0, |value, byte| (value ^ u64::from(*byte)).wrapping_mul(0x100_0000_01b3));
    }

    fn number(&mut self, number: u64) {
        self.0 = (self.0 ^ number).wrapping_mul(0x100_0000_01b3);
    }

    fn sound(&mut self, sound: &[i16]) {
        self.add(&bytes(sound));
    }
}

fn bytes(sound: &[i16]) -> Vec<u8> {
    sound.iter().flat_map(|sample| sample.to_le_bytes()).collect()
}

#[derive(Clone)]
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

    fn part(&mut self) -> usize {
        let any = self.pick(3000);
        self.one(&[0, 1, 2, 3, 99, 100, 101, 441, 512, 960, 1024, any])
    }

    fn sound(&mut self, count: usize) -> Vec<i16> {
        let (kind, first, step) = (self.pick(7), self.next() as i16, self.next() as i16);
        let level = self.one(&[i16::MIN, i16::MAX, -1, 1]);
        (0..count)
            .map(|index| match kind {
                0 => 0,
                1 => [i16::MIN, i16::MAX][index % 2],
                2 => self.next() as i16,
                3 => self.pick(101) as i16 - 50,
                4 => first.wrapping_add((index as i16).wrapping_mul(step)),
                5 => level,
                _ => ((self.next() as i16 as i32 * (index / 64 % 256) as i32) >> 8) as i16,
            })
            .collect()
    }
}

#[derive(Clone)]
struct Codec {
    plain: bool,
    calls: usize,
    fails: usize,
    seen: u64,
}

impl Encoder for Codec {
    fn encode(&mut self, frame: &[i16; FRAME], packet: &mut [u8; LARGEST_PACKET]) -> Option<usize> {
        self.calls += 1;
        if self.calls == self.fails {
            return None;
        }
        let sound = bytes(frame);
        if self.plain {
            packet[..sound.len()].copy_from_slice(&sound);
            return Some(sound.len());
        }
        let mut digest = Digest(self.seen);
        digest.add(&sound);
        self.seen = digest.0;
        let mut noise = Noise(digest.0 | 1);
        let size = noise.one(&[0, 1, 77, 80, 254, 255, 256, 509, 510, 511, 1275, 3832]);
        packet[..size].iter_mut().for_each(|byte| *byte = noise.next() as u8);
        Some(size)
    }
}

impl Decoder for Codec {
    fn decode(&mut self, packet: &[u8], sound: &mut [i16; LARGEST_SOUND]) -> Option<usize> {
        if self.plain {
            let (pairs, _) = packet.as_chunks::<2>();
            sound.iter_mut().zip(pairs).for_each(|(sample, pair)| *sample = i16::from_le_bytes(*pair));
            return (packet.len() == 1920).then_some(FRAME);
        }
        let mut digest = Digest::new();
        digest.add(packet);
        let mut noise = Noise(digest.0 | 1);
        let count = noise.one(&[FRAME, FRAME, FRAME, FRAME, FRAME, FRAME, 120, 5760, 1]);
        sound[..count].iter_mut().for_each(|sample| *sample = noise.next() as i16);
        (noise.pick(400) > 0).then_some(count)
    }
}

fn rates(noise: &mut Noise) -> Digest {
    let any = 1 + noise.pick(400_000) as i64;
    let input = noise.one(&[
        1,
        8000,
        11025,
        12000,
        16000,
        16000,
        16000,
        22050,
        24000,
        24000,
        24000,
        32000,
        44100,
        44100,
        47999,
        48000,
        48001,
        88200,
        96000,
        192_000,
        384_000,
        0x7fff_ffff,
        any,
        any,
    ]);
    let (mut digest, mut rate) = (Digest::new(), Rate::new(input).unwrap());
    let mut left = (1 + noise.pick(6000)).min(2 + (300_000 * input / 48000) as usize);
    while left > 0 {
        let count = noise.part().min(left);
        left -= count;
        let mut sound = bytes(&noise.sound(count));
        if noise.pick(8) == 0 {
            sound.push(7);
        }
        let mut output = vec![0; rate.room(&sound)];
        assert!(output.is_empty() || rate.clone().convert(&sound, &mut output[1..]).is_none());
        assert_eq!(rate.convert(&sound, &mut output), Some(output.len()));
        digest.sound(&output);
        if noise.pick(16) == 0 {
            let (tail, count) = rate.finish();
            digest.sound(&tail[..count]);
        }
    }
    digest
}

fn frames(noise: &mut Noise) -> Digest {
    let (mut digest, mut gather) = (Digest::new(), Gather::<u8, 1920>::default());
    for _ in 0..1 + noise.pick(20) {
        let count = noise.part();
        let mut sound = bytes(&noise.sound(count));
        if noise.pick(4) == 0 {
            sound.push(9);
        }
        let mut rest = &sound[..];
        while !rest.is_empty() {
            let (taken, frame) = gather.next(rest);
            if let Some(frame) = frame {
                digest.add(frame);
            }
            rest = &rest[taken..];
        }
    }
    digest.add(gather.held());
    digest
}

fn levels(noise: &mut Noise) -> Digest {
    let (mut digest, mut levels) = (Digest::new(), Levels::default());
    for _ in 0..1 + noise.pick(4) {
        for _ in 0..noise.pick(30) {
            let count = noise.part();
            levels.add(&noise.sound(count), |level| digest.number(u64::from(level.to_bits())));
        }
        digest.sound(levels.peaks());
        for buckets in [0, 1, 10, 100, 400] {
            match waveform(levels.peaks(), buckets) {
                Some(waveform) => {
                    digest.sound(&waveform.samples);
                    digest.number(waveform.peak as u64);
                }
                None => digest.number(0),
            }
        }
        let any = [noise.pick(1000) as f64 / 999.0, noise.pick(1000) as f64 / 999.0];
        let places = [any[0], any[1], 0.0, 1.0, -1.0, 7.5, f64::INFINITY, f64::NEG_INFINITY, f64::NAN];
        levels.trim(noise.one(&places), noise.one(&places));
        digest.sound(levels.peaks());
    }
    digest
}

fn pages(noise: &mut Noise) -> Digest {
    let (mut digest, mut pages, mut output) = (Digest::new(), Pages::new(noise.next() as u32), Vec::new());
    let count = 1 + noise.pick(300);
    for index in 0..count {
        let any = noise.pick(400);
        let size = if noise.pick(100) == 0 {
            noise.one(&[65024, 65025, 65026, 70000])
        } else {
            noise.one(&[0, 1, 254, 255, 256, 510, any, any, any, any])
        };
        let packet: Vec<u8> = (0..size).map(|_| noise.next() as u8).collect();
        let place = noise.next() as i64;
        pages.add(
            &packet,
            noise.one(&[index as i64, index as i64 * 960, -1, i64::MIN, i64::MAX, place]),
            index == count - 1,
        );
        while noise.pick(40) == 0 || (!pages.is_empty() && index == count - 1) || pages.is_full() {
            output.clear();
            pages.next(&mut output);
            digest.add(&output);
            digest.number(pages.position() as u64);
        }
    }
    digest
}

fn codec(noise: &mut Noise) -> Codec {
    let plain = noise.pick(2) == 0;
    Codec { plain, calls: 0, fails: 0, seen: 1 }
}

fn write(noise: &mut Noise, message: &mut Message, codec: &mut Codec, digest: &mut Digest, output: &mut Vec<u8>) {
    for _ in 0..1 + noise.pick(8) {
        let count = if noise.pick(4) == 0 { noise.pick(120_000) } else { noise.part() };
        let sound = noise.sound(count);
        digest.number(u64::from(message.write(&sound, codec, output)));
        digest.number(message.duration().to_bits());
        if noise.pick(6) == 0 {
            message.flush(output);
        }
        if noise.pick(6) == 0 && message.is_open() {
            let (mut other, mut copy, mut copied) = (message.clone(), codec.clone(), output.clone());
            let finished = other.finish(&mut copy, &mut copied);
            digest.number(u64::from(finished));
            digest.add(if finished { &copied } else { &[] });
        }
    }
}

fn message(noise: &mut Noise, serial: u32, lookahead: u16, codec: &mut Codec) -> (Digest, Vec<u8>) {
    let (mut digest, mut output) = (Digest::new(), Vec::new());
    let mut message = Message::new(serial, lookahead, "libopus 1.6.1", &mut output);
    write(noise, &mut message, codec, &mut digest, &mut output);
    digest.number(u64::from(message.finish(codec, &mut output)));
    digest.number(u64::from(message.finish(codec, &mut output)));
    digest.add(&output);
    (digest, output)
}

fn repair(page: &mut [u8]) {
    page[22..26].fill(0);
    let sum = page.iter().fold(0u32, |value, byte| {
        (0..8).fold(value ^ u32::from(*byte) << 24, |value, _| {
            if value & 0x8000_0000 == 0 { value << 1 } else { value << 1 ^ 0x04c1_1db7 }
        })
    });
    page[22..26].copy_from_slice(&sum.to_le_bytes());
}

fn damaged(noise: &mut Noise, whole: &[u8]) -> Vec<u8> {
    let (mut starts, mut offset) = (Vec::new(), 0);
    while offset < whole.len() {
        starts.push(offset);
        let count = usize::from(whole[offset + 26]);
        offset +=
            27 + count + whole[offset + 27..offset + 27 + count].iter().map(|size| usize::from(*size)).sum::<usize>();
    }
    let index = noise.pick(starts.len());
    let (start, end) = (starts[index], starts.get(index + 1).copied().unwrap_or(whole.len()));
    let mut data = whole.to_vec();
    match noise.pick(10) {
        0 => {}
        1 => {
            let at = noise.pick(data.len());
            data[at] ^= 1 << noise.pick(8);
        }
        2 => data.truncate(noise.pick(whole.len())),
        3 => data.extend_from_slice(whole),
        4 => drop(data.drain(start..end)),
        5 => data.extend_from_slice(&whole[start..end]),
        6 => {
            let at = noise.one(&[4, 5, 14, 18, 27]);
            data[start + at] ^= 1 << noise.pick(8);
            repair(&mut data[start..end]);
        }
        7 => {
            let position = noise.next() as i64 >> noise.one(&[1, 20, 40]);
            let last = *starts.last().unwrap();
            data[last + 6..last + 14].copy_from_slice(&noise.one(&[position, 0, -1, -2, i64::MAX, 5000]).to_le_bytes());
            repair(&mut data[last..]);
        }
        8 => {
            let at = 28 + noise.pick(19);
            data[at] = noise.next() as u8;
            repair(&mut data[..47]);
        }
        _ => data.extend_from_slice(&[b'O', b'g', b'g', b'S', 0][..noise.pick(6)]),
    }
    data
}

fn answers(seeds: u64) -> String {
    let mut lines = format!("{seeds}\n");
    for seed in 0..seeds {
        let mut noise = Noise(seed.wrapping_mul(0x9e37_79b9_7f4a_7c15) ^ 0x1234_5678_9abc_def1);
        let (rates, frames, levels, pages) =
            (rates(&mut noise), frames(&mut noise), levels(&mut noise), pages(&mut noise));
        let mut kind = codec(&mut noise);
        let (serial, lookahead) = (noise.next() as u32, noise.one(&[312, 312, 312, 0, 1, 959, 960, 961, 65535]));
        kind.fails = if noise.pick(6) == 0 { 1 + noise.pick(60) } else { 0 };
        let (written, file) = message(&mut noise, serial, lookahead, &mut kind);
        let (mut read, mut cut, mut continued) = (Digest::new(), Digest::new(), Digest::new());
        for _ in 0..6 {
            let data = damaged(&mut noise, &file);
            read.number(stored_samples(&data) as u64);
            let mut fresh = Codec { plain: kind.plain, calls: 0, fails: 0, seen: 1 };
            let (mut sound, mut length) = ([0; LARGEST_SOUND], 0);
            if let Some(mut reader) = Reader::open(&data[..]) {
                while let Some(sound) = reader.next(&mut fresh.clone(), &mut sound) {
                    length += sound.len();
                    read.sound(sound);
                }
                read.number(1 + u64::from(reader.is_at_end()));
            }
            let place =
                |noise: &mut Noise| noise.pick(length + 2000) as f64 / 48000.0 * noise.one(&[0.0, 0.5, 1.0, 1.0]);
            let (start, end) = (place(&mut noise), place(&mut noise));
            let (start, end) = match noise.pick(12) {
                0 => (start, end),
                1 => (-start, f64::INFINITY),
                2 => (f64::NAN, end),
                3 => (start, 1e300),
                4 => (0.0, length as f64 / 48000.0),
                _ => (start.min(end), start.max(end)),
            };
            let mut output = Vec::new();
            let begin = Message::new(serial, lookahead, "libopus 1.6.1", &mut output);
            let trimmed = trim(&data, start, end, begin, &mut fresh.clone(), &mut fresh.clone(), &mut output);
            cut.add(if trimmed { &output } else { &[] });
            output.clear();
            let begin = Message::new(serial, lookahead, "libopus 1.6.1", &mut output);
            if let Some(mut message) = again(&data, begin, &mut fresh.clone(), &mut fresh, &mut output) {
                let count = noise.part();
                continued.number(u64::from(message.write(&noise.sound(count), &mut fresh, &mut output)));
                continued.add(&output);
                continued.number(u64::from(message.finish(&mut fresh, &mut output)));
                continued.add(&output);
            }
        }
        for (name, digest) in [
            ("rates", rates),
            ("frames", frames),
            ("levels", levels),
            ("pages", pages),
            ("message", written),
            ("read", read),
            ("cut", cut),
            ("continued", continued),
        ] {
            lines += &format!("{seed} {name} {:016x}\n", digest.0);
        }
    }
    lines
}

#[test]
fn every_answer_equals_the_one_of_swift() {
    let path = env::var("SWIFT_ANSWERS").unwrap_or_else(|_| {
        Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/swift.txt").to_string_lossy().into_owned()
    });
    let swift = fs::read_to_string(path).unwrap().replace('\r', "");
    let rust = answers(swift.lines().next().unwrap().parse().unwrap());
    let different: Vec<_> = swift.lines().zip(rust.lines()).filter(|(swift, rust)| swift != rust).take(10).collect();
    assert!(different.is_empty(), "{different:#?}");
    assert_eq!(swift.lines().count(), rust.lines().count());
}
