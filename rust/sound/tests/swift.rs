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
        let any = noise.pick(3833);
        let size = noise.one(&[0, 1, 77, 80, 254, 255, 256, 509, 510, 511, 1275, 3832, any, any]);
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
        let any = 1 + noise.pick(5760);
        let count = noise.one(&[FRAME, FRAME, FRAME, FRAME, FRAME, FRAME, FRAME, FRAME, 120, 5760, 1, any]);
        sound[..count].iter_mut().for_each(|sample| *sample = noise.next() as i16);
        match noise.pick(400) {
            0 => None,
            1 => Some(0),
            _ => Some(count),
        }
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
        let (any, count) = (noise.pick(6000), noise.part());
        let sound = noise.sound(count);
        for (source, buckets) in
            [0, 1, 10, 100, 400, any].into_iter().flat_map(|buckets| [(levels.peaks(), buckets), (&sound, buckets)])
        {
            match waveform(source, buckets) {
                Some(waveform) => {
                    digest.sound(&waveform.samples);
                    digest.number(waveform.peak as u64);
                }
                None => digest.number(0),
            }
        }
        let parts = [noise.pick(1000) as f64 / 999.0, noise.pick(1000) as f64 / 999.0];
        let places = [parts[0], parts[1], 0.0, 1.0, -1.0, 7.5, f64::INFINITY, f64::NEG_INFINITY, f64::NAN];
        let (start, end) = (noise.one(&places), noise.one(&places));
        let samples = levels.peaks().len() * 100 + levels.peak_count();
        let edge = |part: f64| (part.min(1.0).max(0.0) * samples as f64) as usize / 100;
        let expected = levels.peaks()[edge(start).min(edge(end))..edge(end)].to_vec();
        levels.trim(start, end);
        assert_eq!(levels.peaks(), expected);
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

fn message(noise: &mut Noise, serial: u32, lookahead: u16, version: &str, codec: &mut Codec) -> (Digest, Vec<u8>) {
    let (mut digest, mut output) = (Digest::new(), Vec::new());
    let mut message = Message::new(serial, lookahead, version, &mut output);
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

fn foreign(noise: &mut Noise, serial: u32, plain: bool, lookahead: u16) -> Vec<u8> {
    let some = |noise: &mut Noise, count: usize| -> Vec<u8> { (0..count).map(|_| noise.next() as u8).collect() };
    let any = noise.next();
    let form = noise.one(&[1, 1, 1, 0, 15, 16, any as u8]);
    let channels = noise.one(&[1, 1, 1, 1, 1, 1, 1, 2]);
    let family = noise.one(&[0, 0, 0, 0, 0, 0, 0, 1]);
    let more = noise.one(&[0, 0, 0, 0, 0, 0, 0, 1]);
    let mut head = b"OpusHead".to_vec();
    head.extend_from_slice(&[form, channels]);
    head.extend_from_slice(&lookahead.to_le_bytes());
    head.extend_from_slice(&((any >> 8) as u32).to_le_bytes());
    head.extend_from_slice(&((any >> 40) as u16).to_le_bytes());
    head.push(family);
    head.resize(head.len() + more, 0);
    let length = noise.pick(700);
    let tags = noise.one(&[0, 246, 247, 248, length]);
    let mut named = if noise.pick(16) == 0 { b"OpusTagz".to_vec() } else { b"OpusTags".to_vec() };
    named.extend(some(noise, tags));
    let mut packets = vec![head, named];
    for _ in 0..noise.pick(40) {
        let any = noise.pick(600);
        let size = if plain && noise.pick(50) > 0 { 1920 } else { noise.one(&[0, 1, 255, 510, any, any]) };
        packets.push(some(noise, size));
    }
    let mut laces = Vec::new();
    for packet in &packets {
        laces.resize(laces.len() + packet.len() / 255, 255);
        laces.push((packet.len() % 255) as u8);
    }
    let (body, mut data, mut number, mut at) = (packets.concat(), Vec::new(), 0u32, 0);
    let (mut start, mut inside) = (0, false);
    while at < laces.len() {
        let any = 1 + noise.pick(255);
        let wanted = if noise.pick(10) == 0 { 0 } else { noise.one(&[1, 2, 3, 255, any]) };
        let taken = &laces[at..laces.len().min(at + wanted)];
        let size = taken.iter().map(|size| usize::from(*size)).sum::<usize>();
        let (place, time) = (noise.next() as i64 >> 1, (at + taken.len()) as i64 * 120);
        let position = noise.one(&[time, time, time, time, time, -1, 0, place]);
        let other = noise.next() as u8 & 6;
        let (wrong, first) = (noise.pick(300) == 0, data.len());
        data.extend_from_slice(b"OggS\0");
        data.push(other | u8::from(inside != wrong));
        data.extend_from_slice(&position.to_le_bytes());
        data.extend_from_slice(&serial.to_le_bytes());
        data.extend_from_slice(&number.to_le_bytes());
        data.extend_from_slice(&[0, 0, 0, 0, taken.len() as u8]);
        data.extend_from_slice(taken);
        data.extend_from_slice(&body[start..start + size]);
        repair(&mut data[first..]);
        inside = taken.last().map_or(inside, |last| *last == 255);
        (number, at, start) = (number + 1, at + taken.len(), start + size);
    }
    data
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
        let (serial, any) = (noise.next() as u32, noise.pick(65536) as u16);
        let lookahead = noise.one(&[312, 312, 312, 0, 1, 959, 960, 961, 65535, any]);
        let size = noise.pick(700);
        let version = match noise.pick(8) {
            0..4 => "libopus 1.6.1".into(),
            4 => "x".repeat(237),
            5 => "x".repeat(492),
            6 => "x".repeat(size),
            _ => "é".repeat(size),
        };
        kind.fails = if noise.pick(6) == 0 { 1 + noise.pick(60) } else { 0 };
        let (written, file) = message(&mut noise, serial, lookahead, &version, &mut kind);
        let (mut read, mut cut, mut continued) = (Digest::new(), Digest::new(), Digest::new());
        for _ in 0..6 {
            let data = match noise.pick(16) {
                0 => Vec::new(),
                1..6 => foreign(&mut noise, serial, kind.plain, lookahead),
                _ => damaged(&mut noise, &file),
            };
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
                3 => (start, noise.one(&[1e300, 192_153_584_101_141.0, 192_153_584_101_142.0])),
                4 => (0.0, length as f64 / 48000.0),
                5 => (0.0, noise.one(&[0.49, 0.5, 1.49, 1.5, 2.5]) / 48000.0),
                _ => (start.min(end), start.max(end)),
            };
            let mut output = Vec::new();
            let begin = Message::new(serial, lookahead, &version, &mut output);
            let trimmed = trim(&data, start, end, begin, &mut fresh.clone(), &mut fresh.clone(), &mut output);
            cut.add(if trimmed { &output } else { &[] });
            output.clear();
            let begin = Message::new(serial, lookahead, &version, &mut output);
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
fn answers_match_swift_except_for_trims_with_a_partial_peak() {
    let path = env::var("SWIFT_ANSWERS").unwrap_or_else(|_| {
        Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/swift.txt").to_string_lossy().into_owned()
    });
    let swift = fs::read_to_string(path).unwrap().replace('\r', "");
    let rust = answers(swift.lines().next().unwrap().parse().unwrap());
    let expected = swift.lines().map(|line| match line {
        "14 levels 7b21599d3aab6e04" => "14 levels 78a53b7c4d770430",
        "27 levels ef0b7068a5d0e70a" => "27 levels e6b7a82f09f48f11",
        _ => line,
    });
    let different: Vec<_> = expected.zip(rust.lines()).filter(|(swift, rust)| swift != rust).take(10).collect();
    assert!(different.is_empty(), "{different:#?}");
    assert_eq!(swift.lines().count(), rust.lines().count());
}

#[test]
fn trimming_at_a_peak_boundary_removes_the_last_loud_peak() {
    let mut levels = Levels::default();
    let mut sound = vec![0; 480_000];
    sound[98_399] = 9000;
    levels.add(&sound, |_| {});
    levels.trim(2.05 / 10.0, 1.0);
    assert_eq!(waveform(levels.peaks(), 100), None);
    assert_eq!(waveform(levels.peaks(), 400), None);
    assert_eq!(levels.peaks().len(), 3816);
}

#[test]
fn trimming_to_a_peak_boundary_keeps_the_last_loud_peak() {
    let mut levels = Levels::default();
    let mut sound = vec![0; 480_000];
    sound[98_399] = 9000;
    levels.add(&sound, |_| {});
    levels.trim(0.0, 2.05 / 10.0);
    assert_eq!(levels.peaks().len(), 984);
    assert_eq!(levels.peaks().last(), Some(&9000));
}

#[test]
fn dragging_the_end_back_keeps_the_peak_up_to_the_cut() {
    let mut levels = Levels::default();
    let mut sound = vec![0; 480_000];
    sound[57_599] = 9000;
    levels.add(&sound, |_| {});
    let duration = 10.0;
    let end = duration + (-528.0 / 600.0) * duration;
    let mut earlier = levels.clone();
    earlier.trim(0.0, (end - 1.0 / 48_000.0) / duration);
    assert_eq!(earlier.peaks().len(), 575);
    assert_eq!(earlier.peaks().last(), Some(&0));
    levels.trim(0.0, end / duration);
    assert_eq!(levels.peaks().len(), 576);
    assert_eq!(levels.peaks().last(), Some(&9000));
}

#[test]
fn trimming_inside_a_peak_still_rounds_down() {
    let mut levels = Levels::default();
    levels.add(&[100; 100], |_| {});
    levels.add(&[200; 100], |_| {});
    levels.trim(99.0 / 200.0, 199.0 / 200.0);
    assert_eq!(levels.peaks(), [100]);
}

#[test]
fn display_waveform_buckets_and_peak() {
    let source: Vec<_> = (0..37).map(|i| ((i * 977) % 9000) as i16).collect();
    let ten = waveform(&source, 10).unwrap();
    assert_eq!(ten.samples, [1954, 5862, 8793, 3701, 7609, 8586, 5448, 8379, 4264, 8172]);
    assert_eq!(ten.peak, 11298);
    let all = waveform(&source, 400).unwrap();
    assert_eq!(all.samples.len(), 37);
    assert_eq!(all.peak, 8011);
    assert_eq!(&all.samples[..5], &[0, 977, 1954, 2931, 3908]);
    assert!(waveform(&[], 10).is_none());
    assert!(waveform(&[0, 0], 10).is_none());
    assert!(waveform(&[100], 0).is_none());
}
