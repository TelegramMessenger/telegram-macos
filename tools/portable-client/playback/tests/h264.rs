use client_h264::{Decoder, Picture};
use re_mp4::{Mp4, StsdBoxContent};

const CLIPS: [(&[u8], usize, u64); 3] = [
    (include_bytes!("media/tone.mp4"), 120, 0x50ebb8b3241b4f01),
    (include_bytes!("media/weighted.mp4"), 35, 0xbccd9d7a90b82dc4),
    (include_bytes!("../../../tests/video-playback/fixtures/h264.mp4"), 30, 0xe9da891709cdf4c4),
];

struct Random(u64);

impl Random {
    fn below(&mut self, limit: usize) -> usize {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mixed = (self.0 ^ self.0 >> 30).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        let mixed = (mixed ^ mixed >> 27).wrapping_mul(0x94d0_49bb_1331_11eb);
        ((mixed ^ mixed >> 31) % limit as u64) as usize
    }
}

fn packets(file: &[u8]) -> Vec<Vec<u8>> {
    let mp4 = Mp4::read_bytes(file).unwrap();
    let (id, config) = mp4.moov.traks.iter().find_map(|trak| if let StsdBoxContent::Avc1(avc) = &trak.mdia.minf.stbl.stsd.contents { Some((trak.tkhd.track_id, &avc.avcc.contents)) } else { None }).unwrap();
    let mut packets = vec![Vec::new()];
    for unit in config.sequence_parameter_sets.iter().chain(&config.picture_parameter_sets) {
        packets[0].extend([0, 0, 0, 1]);
        packets[0].extend_from_slice(&unit.bytes);
    }
    for sample in &mp4.tracks()[&id].samples {
        let mut packet = file[sample.offset as usize..][..sample.size as usize].to_vec();
        let mut at = 0;
        while at < packet.len() {
            let size = u32::from_be_bytes(packet[at..at + 4].try_into().unwrap()) as usize;
            packet[at..at + 4].copy_from_slice(&[0, 0, 0, 1]);
            at += 4 + size;
        }
        packets.push(packet);
    }
    packets
}

fn damage(random: &mut Random, packets: &mut Vec<Vec<u8>>) {
    let (index, other) = (random.below(packets.len()), random.below(packets.len()));
    let packet = &mut packets[index];
    let at = random.below(packet.len());
    match random.below(6) {
        0 => packet.truncate(at.max(1)),
        1 => packet[at] ^= 1 << random.below(8),
        2 => (0..1 + random.below(40)).zip(at..packet.len()).for_each(|(_, place)| packet[place] = random.below(256) as u8),
        3 => _ = packet.splice(at..at, (0..1 + random.below(40)).map(|_| random.below(256) as u8)),
        4 => _ = packets.remove(index),
        _ => packets.swap(index, other),
    }
}

#[derive(Default, PartialEq, Debug)]
struct Decoded {
    pictures: Vec<((usize, usize), u64)>,
    refused: Vec<usize>,
}

impl Decoded {
    fn add(&mut self, picture: &Picture<'_>) {
        let (width, height) = picture.size;
        let sizes = [(width, height), (width / 2, height / 2), (width / 2, height / 2)];
        let rows = picture.planes.into_iter().zip(picture.strides).zip(sizes).flat_map(|((plane, stride), (width, height))| plane.chunks(stride).take(height).flat_map(move |row| &row[..width]));
        self.pictures.push(((width, height), rows.fold(0xcbf2_9ce4_8422_2325, |hash, byte| (hash ^ u64::from(*byte)).wrapping_mul(0x100_0000_01b3))));
    }

    fn new(packets: &[Vec<u8>], mut decoder: Decoder) -> Self {
        let mut decoded = Self::default();
        for (index, packet) in packets.iter().enumerate() {
            match decoder.decode(packet) {
                Ok(picture) => picture.iter().for_each(|picture| decoded.add(picture)),
                Err(_) => decoded.refused.push(index),
            }
        }
        decoder.flush_remaining().unwrap().iter().for_each(|picture| decoded.add(picture));
        decoded
    }
}

#[test]
fn pictures_are_the_ones_of_the_published_decoder() {
    for (index, (file, count, expected)) in CLIPS.into_iter().enumerate() {
        let decoded = Decoded::new(&packets(file), Decoder::new().unwrap());
        let hash = decoded.pictures.iter().fold(0u64, |hash, (_, picture)| (hash.rotate_left(1) ^ picture).wrapping_mul(0x100_0000_01b3));
        assert_eq!((decoded.pictures.len(), decoded.refused.len(), format!("{hash:016x}")), (count, 0, format!("{expected:016x}")), "clip {index}");
    }
}

#[test]
fn fast_and_plain_code_give_the_same_pictures() {
    let (mut shown, mut refused) = (0, 0);
    for (clip, (file, ..)) in CLIPS.into_iter().enumerate() {
        let whole = packets(file);
        for round in 0..150 {
            let mut random = Random(round);
            let mut packets = whole.clone();
            for _ in 0..random.below(4).min(round as usize) {
                damage(&mut random, &mut packets);
            }
            let fast = Decoded::new(&packets, Decoder::new().unwrap());
            assert_eq!(fast, Decoded::new(&packets, Decoder::with_plain_code().unwrap()), "clip {clip}, round {round}");
            shown += fast.pictures.len();
            refused += fast.refused.len();
        }
    }
    println!("{shown} pictures, {refused} refused packets");
    assert!(shown > 10_000 && refused > 1_000);
}

#[test]
#[cfg(target_arch = "x86_64")]
fn the_library_has_the_assembly_of_the_decoder() {
    unsafe extern "C" {
        static McHorVer20_avx2: u8;
        static IdctResAddPred_sse2: u8;
    }
    for function in [&raw const McHorVer20_avx2, &raw const IdctResAddPred_sse2] {
        assert!(!std::hint::black_box(function).is_null());
    }
}
