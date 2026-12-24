use client_vp9::Decoder;
use std::{env, ffi::c_int, process::Command};

type Transform = unsafe extern "C" fn(input: *const i16, output: *mut u8, stride: c_int, kind: c_int);

unsafe extern "C" {
    fn client_vp9_select(level: c_int);
    fn vp9_iht16x16_256_add_c(input: *const i16, output: *mut u8, stride: c_int, kind: c_int);
    static vp9_iht16x16_256_add: Transform;
}

const DECODED: &str = "generated 7e811343ce4db64e 480 shown 0 refused, whole 055842b0abbcb05c 120 shown 0 refused, damaged 4382da81cb2925c5 1100 shown 1781 refused";

struct Random(u64);

impl Random {
    fn below(&mut self, limit: u64) -> u64 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mixed = (self.0 ^ self.0 >> 30).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        let mixed = (mixed ^ mixed >> 27).wrapping_mul(0x94d0_49bb_1331_11eb);
        (mixed ^ mixed >> 31) % limit
    }

    fn bytes(&mut self, count: usize) -> Vec<u8> {
        (0..count).map(|_| self.below(256) as u8).collect()
    }
}

/// A frame with a valid header and random contents: random bits are a valid choice of blocks, modes, motion and residue.
fn frame(random: &mut Random, size: Option<(u64, u64)>, is_key: bool) -> Vec<u8> {
    let mut bits = Vec::new();
    let mut put = |value: u64, count: u32| bits.extend((0..count).rev().map(|bit| (value >> bit & 1) as u8));
    put(0b10000, 5);
    put(!is_key as u64, 1);
    put(0b10, 2);
    if is_key {
        put(0x49_8342, 24);
        put(0b0100, 4);
    } else {
        put(0, 2);
        put(1 << random.below(3), 8);
        for reference in 0..3 {
            put(reference << 1 | random.below(2), 4);
        }
    }
    match size {
        Some((width, height)) => {
            put(0, if is_key { 0 } else { 3 });
            put(width - 1, 16);
            put(height - 1, 16);
        }
        None => put(1, 1),
    }
    put(0, 1);
    if !is_key {
        put(random.below(2), 1);
        // One of the four filters for the frame, or a choice for each block, which excludes the bilinear filter.
        match random.below(5) {
            4 => put(1, 1),
            filter => put(filter, 3),
        }
    }
    put(0b1100, 4);
    put(random.below(64), 6);
    put(random.below(8), 3);
    put(0, 1);
    let quality = if random.below(2) == 0 { 256 } else { 120 };
    put(random.below(quality), 8);
    put(0, 3 + 1 + 1);
    let modes = random.bytes(600);
    put(modes.len() as u64, 16);
    let mut packet: Vec<u8> = bits.chunks(8).map(|byte| byte.iter().enumerate().fold(0, |sum, (index, bit)| sum | bit << (7 - index))).collect();
    let blocks = random.bytes(60_000);
    for part in [modes, blocks] {
        packet.push(part[0] & 0x7f);
        packet.extend(&part[1..]);
    }
    packet
}

/// The frames of a packet: a superframe ends with the sizes of its frames.
fn split(packet: &[u8]) -> Vec<&[u8]> {
    let last = packet[packet.len() - 1];
    let (count, width) = ((last & 7) as usize + 1, (last >> 3 & 3) as usize + 1);
    let end = packet.len() - 1;
    let start = end.saturating_sub(count * width);
    if last & 0xe0 != 0xc0 || start == 0 || packet[start - 1] != last {
        return vec![packet];
    }
    let mut rest = packet;
    let sizes = packet[start..end].chunks(width).map(|bytes| bytes.iter().rev().fold(0, |size, byte| size << 8 | *byte as usize));
    sizes.map(|size| rest.split_off(..size).unwrap()).collect()
}

/// The colour and the alpha frames of a WebM file.
fn packets<'a>(mut file: &'a [u8], streams: &mut [Vec<&'a [u8]>; 2]) {
    fn number(file: &mut &[u8], has_marker: bool) -> usize {
        let count = file[0].leading_zeros() as usize + 1;
        let value = file[..count].iter().fold(0, |value, byte| value << 8 | *byte as usize);
        *file = &file[count..];
        if has_marker { value } else { value & !(1 << (7 * count)) }
    }
    while !file.is_empty() {
        let (id, size) = (number(&mut file, true), number(&mut file, false));
        let (element, rest) = file.split_at(size.min(file.len()));
        match id {
            0x1853_8067 | 0x1f43_b675 | 0xa0 | 0x75a1 | 0xa6 => packets(element, streams),
            0xa1 | 0xa3 => streams[0].extend(split(&element[4..])),
            0xa5 => streams[1].extend(split(element)),
            _ => {}
        }
        file = rest;
    }
}

fn damage(random: &mut Random, frames: &mut [Vec<u8>]) {
    let index = random.below(frames.len() as u64) as usize;
    let other = random.below(frames.len() as u64) as usize;
    let kind = random.below(6);
    if kind == 5 {
        return frames.swap(index, other);
    }
    let frame = &mut frames[if kind == 4 { 0 } else { index }];
    let at = random.below(frame.len() as u64) as usize;
    let count = 1 + random.below(40) as usize;
    let noise = random.bytes(count);
    match kind {
        0 => frame.truncate(at.max(9)),
        1 => frame[at % 24] ^= 1 << random.below(8),
        2 => frame.iter_mut().skip(at).zip(noise).for_each(|(byte, noise)| *byte = noise),
        3 => _ = frame.splice(at..at, noise),
        // The width and the height of a key frame begin at bit 36.
        _ => {
            let size = (random.below(200) << 16 | random.below(200)) as u32;
            for bit in 0..32 {
                let (byte, mask) = ((36 + bit) / 8, 0x80 >> ((36 + bit) % 8));
                frame[byte] = frame[byte] & !mask | if size >> (31 - bit) & 1 == 1 { mask } else { 0 };
            }
        }
    }
}

struct Summary {
    hash: u64,
    shown: usize,
    refused: usize,
}

impl Summary {
    fn add(&mut self, bytes: &[u8]) {
        self.hash = bytes.iter().fold(self.hash, |hash, byte| (hash ^ u64::from(*byte)).wrapping_mul(0x100_0000_01b3));
    }

    fn decode<Frame: AsRef<[u8]>>(&mut self, frames: &[Frame]) {
        let mut decoder = Decoder::new().unwrap();
        for frame in frames {
            let Ok(picture) = decoder.decode_frame(frame.as_ref()) else {
                self.refused += 1;
                self.add(b"refused");
                continue;
            };
            let Some(picture) = picture else { continue };
            self.shown += 1;
            let chroma = (picture.width.div_ceil(2), picture.height.div_ceil(2));
            for (index, (width, height)) in [(picture.width, picture.height), chroma, chroma].into_iter().enumerate() {
                self.add(&[width.to_le_bytes(), height.to_le_bytes()].concat());
                for row in picture.planes[index].chunks(picture.strides[index]).take(height) {
                    self.add(&row[..width]);
                }
            }
        }
    }
}

/// Decodes random clips from 1x1 to 200x200 that change their size, then two real files, then damaged copies of these files.
fn decode() -> String {
    let start = || Summary { hash: 0xcbf2_9ce4_8422_2325, shown: 0, refused: 0 };
    let (mut generated, mut whole, mut damaged) = (start(), start(), start());
    for clip in 0..60 {
        let mut random = Random(clip);
        let limit = [16, 70, 200][clip as usize % 3];
        let (width, height) = (1 + random.below(limit), 1 + random.below(limit));
        let frames: Vec<_> = (0..8)
            .map(|index| {
                let size = match index {
                    0 => Some((width, height)),
                    4 => Some((width.div_ceil(2) + random.below(width), height.div_ceil(2) + random.below(height))),
                    _ => None,
                };
                frame(&mut random, size, index == 0)
            })
            .collect();
        generated.decode(&frames);
    }
    let mut streams = [vec![], vec![]];
    packets(include_bytes!("media/sticker.webm"), &mut streams);
    let sticker = streams;
    let mut streams = [vec![], vec![]];
    packets(include_bytes!("media/emoji.webm"), &mut streams);
    for stream in sticker.iter().chain(&streams).filter(|stream| !stream.is_empty()) {
        whole.decode(stream);
        for clip in 0..100 {
            let mut random = Random(clip);
            let mut frames: Vec<_> = stream.iter().take(10).map(|frame| frame.to_vec()).collect();
            for _ in 0..1 + random.below(3) {
                damage(&mut random, &mut frames);
            }
            damaged.decode(&frames);
        }
    }
    [("generated", generated), ("whole", whole), ("damaged", damaged)].map(|(name, Summary { hash, shown, refused })| format!("{name} {hash:016x} {shown} shown {refused} refused")).join(", ")
}

#[test]
#[ignore = "every_level_decodes_the_same_pictures starts it once for each level"]
fn one_level() {
    let Ok(level) = env::var("VP9_LEVEL").map(|level| level.parse().unwrap()) else { return };
    // libvpx keeps the intra functions of the first call and Decoder::new selects the best level once, so this comes before and after it.
    unsafe { client_vp9_select(level) };
    drop(Decoder::new());
    unsafe { client_vp9_select(level) };
    #[cfg(target_arch = "x86_64")]
    if level < 3 {
        unsafe extern "C" {
            static vpx_convolve8_horiz: *const u8;
            static vpx_convolve8_horiz_ssse3: u8;
        }
        assert_eq!(unsafe { vpx_convolve8_horiz == &raw const vpx_convolve8_horiz_ssse3 }, level == 2);
    }
    println!("decoded {}.", decode());
}

#[test]
fn every_level_decodes_the_same_pictures() {
    #[cfg(target_arch = "x86_64")]
    let best = 1 + std::arch::is_x86_feature_detected!("ssse3") as c_int + std::arch::is_x86_feature_detected!("avx2") as c_int;
    #[cfg(not(target_arch = "x86_64"))]
    let best = 1;
    for level in 0..=best {
        let output = Command::new(env::current_exe().unwrap()).args(["--exact", "one_level", "--ignored", "--nocapture"]).env("VP9_LEVEL", level.to_string()).output().unwrap();
        assert!(output.status.success(), "level {level}: {output:?}");
        let text = String::from_utf8_lossy(&output.stdout);
        assert_eq!(text.split_once("decoded ").and_then(|(_, rest)| rest.split_once('.')).map(|(found, _)| found), Some(DECODED), "level {level}");
    }
    assert_eq!(decode(), DECODED);
}

#[test]
fn large_coefficients_at_the_end_of_a_block_give_the_same_pixels() {
    #[repr(align(32))]
    struct Aligned<T>(T);

    drop(Decoder::new());
    let mut random = Random(0);
    for round in 0..1000 {
        let mut input = Aligned([0; 256]);
        for value in &mut input.0[192..] {
            *value = random.below(1 << 16) as u16 as i16;
        }
        let [plain, selected] = [vp9_iht16x16_256_add_c as Transform, unsafe { vp9_iht16x16_256_add }].map(|transform| {
            let mut output = Aligned([128; 256]);
            unsafe { transform(input.0.as_ptr(), output.0.as_mut_ptr(), 16, round % 4) };
            output.0
        });
        assert_eq!(plain, selected, "round {round}");
    }
}
