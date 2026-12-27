use crate::block::{Block, Levels};
use crate::coefficients::{Coefficients, Kind, Record};
use crate::{ColorSpace, alpha, encode_with_workers};
use std::array;

fn digest(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325u64, |hash, &byte| (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3))
}

fn noise() -> impl FnMut() -> u32 {
    let mut state = 2_463_534_242u32;
    move || {
        state ^= state << 13;
        state ^= state >> 17;
        state ^= state << 5;
        state
    }
}

#[test]
fn repeats_outside_the_copy_window() {
    let width = 16383;
    let mut values = vec![255; width * 65];
    let pattern: [u8; 64] = array::from_fn(|i| (i * 37) as u8);
    values[..64].copy_from_slice(&pattern);
    let end = values.len();
    values[end - 64..].copy_from_slice(&pattern);
    let encoded = alpha::encode(&values, width, 2);
    assert!(encoded.len() < 1000);
    assert_eq!(digest(&encoded), 0x201f_55a1_5915_92e2);
}

#[test]
fn narrow_and_repeating_alpha() {
    let shapes = [(1, 200), (2, 100), (3, 70), (200, 1), (5, 2), (4, 1), (40, 40), (300, 9)];
    let expected: [[u64; 5]; 8] = [
        [
            0x62BD_8E18_C691_D4F7,
            0xC321_2498_E415_2A24,
            0xF586_830D_DE59_B17E,
            0xAA0D_C6BE_F255_7577,
            0xA75C_7293_A587_4DAF,
        ],
        [
            0x3EE4_01FB_E9B9_F831,
            0xC622_8172_9547_7448,
            0x7217_90A0_C993_ECA2,
            0xAA0D_C6BE_F255_7577,
            0xA75C_7293_A587_4DAF,
        ],
        [
            0xA03C_D7C2_90EC_58FE,
            0x06DB_35FD_0E5B_F93F,
            0x4CD4_A5B7_B9FB_9194,
            0x7C7C_CABF_345D_D350,
            0x1807_F875_87FA_FBEA,
        ],
        [
            0xC8E8_C3CF_31CC_845A,
            0x3F8B_F8A2_6D2A_3AD4,
            0x66FC_2F45_CD6E_82AA,
            0xAA0D_C6BE_F255_7577,
            0xA75C_7293_A587_4DAF,
        ],
        [
            0x120D_BB2D_71F2_6BE2,
            0xCF8B_A739_2CE2_9A08,
            0x3AA1_0C12_8912_D2EE,
            0x49B8_4312_90FC_5D9F,
            0x49B8_4312_90FC_5D9F,
        ],
        [
            0xEDDE_1288_BBC9_8EE3,
            0x02AD_A685_61C4_1727,
            0x0350_4785_624D_D70A,
            0x0350_4785_624D_D70A,
            0x0350_4785_624D_D70A,
        ],
        [
            0x62CE_E46A_E7A4_2576,
            0x2EB9_B22F_A010_D3E0,
            0x5594_E19F_1D8A_E1EF,
            0xA455_79DC_7BE4_C25C,
            0x1ABF_2148_90FC_5D8C,
        ],
        [
            0xBAC4_CB61_9B5C_5E77,
            0x11A7_119A_9F88_E68C,
            0x19CA_BD6E_A175_5450,
            0xD4AD_4119_9C43_3CDA,
            0x95A4_EF40_A518_6252,
        ],
    ];
    for ((w, h), hashes) in shapes.into_iter().zip(expected) {
        for (period, hash) in [1, 2, 7, 61, 300].into_iter().zip(hashes) {
            let mut next = noise();
            let mut values = Vec::new();
            for i in 0..w * h {
                let n = next();
                values.push(if i < period || n.is_multiple_of(97) { (n >> 24) as u8 } else { values[i - period] });
            }
            assert_eq!(digest(&alpha::encode(&values, w, 1)), hash, "{w}x{h}, period {period}");
        }
    }
}

#[test]
fn runs_of_every_length() {
    let mut next = noise();
    let mut written = Vec::new();
    for width in [1, 2, 3, 7, 40, 97, 256] {
        for longest in [3, 6, 12, 40, 700] {
            let mut values = Vec::new();
            while values.len() < width * 97 {
                let v = if next().is_multiple_of(3) { next() as u8 } else { (next() % 2) as u8 * 255 };
                values.extend(std::iter::repeat_n(v, 1 + (next() % longest) as usize));
            }
            let alone = alpha::encode(&values[..width * 97], width, 1);
            assert_eq!(alpha::encode(&values[..width * 97], width, 2), alone);
            written.extend(alone);
        }
    }
    assert_eq!(digest(&written), 0x1426_3482_3ad6_dead);
}

#[test]
fn zigzag_mask_matches_the_values() {
    let mut next = noise();
    for round in 0..2000 {
        let levels = Levels::new(Block(array::from_fn(|_| {
            array::from_fn(|_| {
                let n = next();
                if (n >> 8) % 16 < round % 17 { (n >> 20) as i32 - 2047 } else { 0 }
            })
        })));
        let mut used = levels.values.iter().enumerate().filter(|(_, v)| **v != 0);
        assert_eq!(levels.len(), used.clone().next_back().map_or(0, |(i, _)| i + 1));
        assert_eq!(levels.used != 0, used.clone().next().is_some());
        assert_eq!(levels.details() as usize, used.by_ref().filter(|(i, _)| *i > 0).count());
    }
    assert_eq!(Levels::default().used, 0);
}

#[test]
fn any_number_of_workers_writes_the_same_file() {
    for (width, height) in [(1, 1), (17, 300), (300, 17), (161, 97), (256, 256), (530, 510)] {
        for opaque in [true, false] {
            let mut next = noise();
            let mut pixels = Vec::new();
            for y in 0..height {
                for x in 0..width {
                    let a = if opaque { 255 } else { (x * 3 + y) % 256 };
                    let grain = if (x / 40 + y / 24) % 2 == 0 { next() as i64 % 64 } else { 0 };
                    let colors = [x + grain, y * 2 + grain, x + y].map(|v| (v % 256 * a / 255) as u8);
                    pixels.extend(colors.into_iter().chain([a as u8]));
                }
            }
            let encode = |workers| encode_with_workers(width, height, &pixels, ColorSpace::Srgb, 83.0, workers);
            let alone = encode(1);
            assert!(alone.is_some());
            for workers in [2, 3, 8] {
                assert!(encode(workers) == alone, "{width}x{height}, opaque {opaque}, {workers} workers");
            }
        }
    }
}

#[test]
fn full_counters_halve_at_the_same_block() {
    let mut next = noise();
    let blocks: [Levels; 7] =
        array::from_fn(|_| Levels::new(Block(array::from_fn(|_| array::from_fn(|_| (next() % 5) as i32 - 2)))));
    let write = |cut: usize| {
        let mut all = Coefficients::new();
        let mut record = Record::new();
        for i in 0..70_000 {
            if i % cut == 0 {
                all.append(std::mem::replace(&mut record, Record::new()));
            }
            record.add(&blocks[i % 7], Kind::Luma, i % 3);
        }
        all.append(record);
        all.adapt(true);
        all.tokens()
    };
    let one = write(1);
    for cut in [997, 33_000, 70_000] {
        assert!(write(cut) == one, "{cut} blocks in a record");
    }
}
