use crate::writer::{self, Mab, Table, identity_curve, identity_curves, number};
use crate::{error, half_clear, photoshop_pixels, tetrahedron, tiff_pixels};

const INKS: [[u8; 4]; 6] =
    [[0, 0, 0, 0], [255, 0, 0, 0], [0, 255, 0, 0], [0, 0, 255, 0], [0, 0, 0, 255], [85, 85, 170, 85]];
const LAB: [u8; 18] = [210, 128, 128, 150, 113, 128, 210, 158, 113, 210, 128, 173, 120, 128, 128, 140, 128, 163];

fn own_table(bytes: usize) -> Vec<u8> {
    let scale = if bytes == 1 { 1 } else { 257 };
    let mut table = writer::table_header(bytes, 4, 2);
    for channel in 0..4 {
        let level = |index: i64| if channel == 0 { (index * 2).min(255) } else { index };
        table.extend((0..256).flat_map(|index| number(level(index) * scale, bytes)));
    }
    for place in writer::grid(&[2; 4]) {
        let [cyan, magenta, yellow, black] = place[..] else { unreachable!() };
        let color = [
            210 - 60 * cyan - 90 * black,
            128 + 30 * magenta - 15 * cyan,
            140 + 45 * yellow - 15 * magenta + 30 * magenta * black,
        ];
        table.extend(color.into_iter().flat_map(|value| number(value * scale, bytes)));
    }
    for channel in 0..3 {
        let level = |index: i64| (index - if channel == 2 { 12 } else { 0 }).max(0);
        table.extend((0..256).flat_map(|index| number(level(index) * if bytes == 1 { 1 } else { 256 }, bytes)));
    }
    table
}

fn straight_table(bytes: usize, colors: Table) -> Vec<u8> {
    let scale = if bytes == 1 { 1 } else { 257 };
    let curve: Vec<u8> = (0..256).flat_map(|index| number(index * scale, bytes)).collect();
    let mut table = writer::table_header(bytes, 4, 2);
    table.extend(curve.repeat(4));
    for value in writer::grid(&[2; 4]).iter().flat_map(|place| colors(place)) {
        table.extend(number(if bytes == 1 { (value + 128) / 257 } else { value }, bytes));
    }
    table.extend(curve.repeat(3));
    table
}

fn ink_profile(version: u8, connection: &str, intent: u8, tags: &[(&str, Vec<u8>)]) -> Vec<u8> {
    writer::profile(version, "CMYK", connection, intent, tags)
}

fn profile(bytes: usize) -> Vec<u8> {
    ink_profile(2, "Lab ", 0, &[("A2B0", own_table(bytes))])
}

fn plain_mab(precision: u8, table: Table) -> Mab {
    Mab {
        precision,
        sides: &[2; 4],
        a_curves: identity_curves(4),
        table: Some(table),
        ..Mab::of_curves(4, identity_curves(3))
    }
}

fn samples(values: impl Iterator<Item = u8>, depth: usize) -> Vec<u8> {
    values.flat_map(|value| vec![value; depth / 8]).collect()
}

fn pictures(profile: &[u8], depth: usize, inks: &[[u8; 4]]) -> [Vec<u8>; 2] {
    let strip = samples(inks.iter().flatten().copied(), depth);
    let tiff = writer::tiff(inks.len(), depth as u32, 4, 5, 0, profile, &strip);
    let planes: Vec<_> = (0..4).map(|channel| samples(inks.iter().map(|ink| 255 - ink[channel]), depth)).collect();
    let resources = [(1039, profile)];
    let resources = if profile.is_empty() { &[][..] } else { &resources };
    let photoshop = writer::photoshop(inks.len(), 4, depth as i64, &planes, resources);
    [tiff_pixels(&tiff, None), photoshop_pixels(&photoshop)]
}

fn lab_pixels(colors: &[u8]) -> Vec<u8> {
    tiff_pixels(&writer::tiff(colors.len() / 3, 8, 3, 9, 0, &[], colors), None)
}

#[test]
fn both_table_widths_match_icc_lab_in_tiff_and_photoshop() {
    let expected = lab_pixels(&LAB);
    for bytes in [1, 2] {
        for depth in [8, 16] {
            for (kind, row) in ["TIFF", "PSD"].into_iter().zip(pictures(&profile(bytes), depth, &INKS)) {
                assert!(error(&row, &expected) <= 1, "{kind} {depth} mft{bytes} {row:?}");
            }
        }
    }
}

#[test]
fn tiff_converts_ink_before_premultiplication_and_scaling() {
    let profile = profile(2);
    let tiff = |alpha, strip: &[u8]| writer::tiff(2, 8, 5, 5, alpha, &profile, strip);
    let black = lab_pixels(&LAB[12..15]);
    let expected = half_clear(&black);
    let with_clear = [&expected[..], &[0; 4]].concat();
    let unassociated = tiff(2, &[&INKS[4][..], &[128], &INKS[2], &[0]].concat());
    assert_eq!(tiff_pixels(&unassociated, None), with_clear);
    let halves: Vec<_> = expected.iter().map(|value| value / 2).collect();
    assert_eq!(tiff_pixels(&unassociated, Some(1)), halves);
    let associated = tiff(1, &[0, 0, 0, 128, 128, 0, 0, 0, 0, 0]);
    assert_eq!(tiff_pixels(&associated, None), with_clear);
}

#[test]
fn photoshop_removes_the_white_matte_before_applying_the_ink_table() {
    let white = vec![255; 3];
    let planes = [white.clone(), white.clone(), white, vec![255, 127, 255], vec![128, 128, 0]];
    let file = writer::photoshop(3, 4, 8, &planes, &[(1039, &profile(2)), (1053, &[0; 4])]);
    let opaque = lab_pixels(&[&LAB[..3], &LAB[12..15]].concat());
    assert_eq!(photoshop_pixels(&file), [half_clear(&opaque), vec![0; 4]].concat());
}

#[test]
fn relative_intent_uses_its_own_table_or_falls_back_to_perceptual() {
    let mut icc = profile(1);
    let expected = pictures(&icc, 8, &INKS);
    icc[67] = 1;
    assert_eq!(pictures(&icc, 8, &INKS), expected);
    icc[132..136].copy_from_slice(b"A2B1");
    assert_eq!(pictures(&icc, 8, &INKS), expected);
    icc[67] = 0;
    assert_eq!(pictures(&icc, 8, &INKS), pictures(&[], 8, &INKS));
}

#[test]
fn unreadable_or_unsupported_tables_keep_the_untagged_ink_mix() {
    let expected = pictures(&[], 8, &INKS);
    let valid = profile(2);
    for (index, value) in [
        (16, 0),
        (20, 0),
        (36, 0),
        (132, 0),
        (136, 255),
        (143, 0),
        (147, 0),
        (152, 3),
        (153, 4),
        (154, 1),
        (154, 255),
        (192, 0),
        (194, 0),
    ] {
        let mut damaged = valid.clone();
        damaged[index] = value;
        assert_eq!(pictures(&damaged, 8, &INKS), expected, "offset {index}");
    }
    assert_eq!(pictures(&valid[..valid.len() - 1], 8, &INKS), expected);
}

const MATRIX: [f64; 12] = [0.8, 0.1, 0.0, 0.0, 0.9, 0.1, 0.0, 0.0, 1.0, 0.05, -0.02, 0.0];

fn uneven_table(place: &[i64]) -> [i64; 3] {
    let [c, m, y, k] = place[..] else { unreachable!() };
    [65535 - 12000 * c - 8000 * m - 10000 * k, 0x8080 + 5000 * m - 6000 * c, 0x8080 + 7000 * y - 3000 * m + 1500 * k]
        .map(|value| value.clamp(0, 65535))
}

fn uneven_color(ink: [u8; 4]) -> [u8; 4] {
    let [c, m, y, k] = ink.map(|value| f64::from(value) / 255.0);
    let m = m.powf(2.0) * 2.0;
    let y = if y <= 0.5 { y * 0.5 } else { 0.25 + (y - 0.5) * 1.5 };
    let k = (if k >= 0.2 { k } else { 0.5 * k }) * 3.0;
    let cell = [(m as i64).min(1), (y as i64).min(0), (k as i64).min(2)];
    let at = |cyan: i64| {
        tetrahedron([m, y, k], cell, |[magenta, yellow, black]| {
            uneven_table(&[cyan, magenta, yellow, black]).map(|value| value as f64 / 65535.0)
        })
    };
    let (none, full) = (at(0), at(1));
    let raw: [f64; 3] = std::array::from_fn(|index| none[index] + (full[index] - none[index]) * c);
    let first = if raw[0] >= 0.7 { raw[0].powf(2.0) + 0.05 } else { 0.5 * raw[0] + 0.02 };
    let v = [first, raw[1].powf(1.25), raw[2]].map(|value| value.clamp(0.0, 1.0));
    let mixed: [f64; 3] = std::array::from_fn(|row| {
        let weights = &MATRIX[row * 3..][..3];
        (weights[0] * v[0] + weights[1] * v[1] + weights[2] * v[2] + MATRIX[9 + row]).clamp(0.0, 1.0)
    });
    let lightness = mixed[0].powf(0.9);
    let a = if mixed[1] >= -0.05 / 0.9 { (0.9 * mixed[1] + 0.05).max(0.0).powf(1.2) } else { 0.0 };
    let b = if mixed[2] >= -0.1 / 0.8 { (0.8 * mixed[2] + 0.1).max(0.0) + 0.02 } else { 0.02 };
    writer::bgra_from_lab([lightness, a, b].map(|value| value.clamp(0.0, 1.0) * 65535.0))
}

#[test]
fn mab_of_both_precisions_and_an_uneven_grid_matches_icc_v4_lab_in_tiff_and_photoshop() {
    let inks = [[0, 0, 0, 0], [255, 0, 0, 0], [0, 128, 0, 0], [0, 255, 128, 0], [0, 0, 0, 255], [128, 128, 128, 170]];
    let expected = inks.map(uneven_color).concat();
    for (precision, tolerance) in [(1, 2), (2, 1)] {
        let mab = Mab {
            channels: 4,
            precision,
            sides: &[2, 3, 2, 4],
            a_curves: vec![
                identity_curve(),
                writer::gamma_curve(2.0),
                writer::table_curve(&[0, 16384, 65535]),
                writer::parametric_curve(3, &[1.0, 1.0, 0.0, 0.5, 0.2]),
            ],
            table: Some(&uneven_table),
            m_curves: vec![
                writer::parametric_curve(4, &[2.0, 1.0, 0.0, 0.5, 0.7, 0.05, 0.02]),
                writer::gamma_curve(1.25),
                identity_curve(),
            ],
            matrix: Some(MATRIX),
            b_curves: vec![
                writer::parametric_curve(0, &[0.9]),
                writer::parametric_curve(1, &[1.2, 0.9, 0.05]),
                writer::parametric_curve(2, &[1.0, 0.8, 0.1, 0.02]),
            ],
        };
        let icc = ink_profile(4, "Lab ", 0, &[("A2B0", mab.bytes())]);
        for depth in [8, 16] {
            for (kind, row) in ["TIFF", "PSD"].into_iter().zip(pictures(&icc, depth, &inks)) {
                assert!(error(&row, &expected) <= tolerance, "{kind} {depth} p{precision} {row:?} != {expected:?}");
            }
        }
    }
}

#[test]
fn mab_uses_the_neutral_and_white_of_v4_lab_without_m_curves_or_a_matrix() {
    let table = |place: &[i64]| match place {
        [1, ..] => [0x8080; 3],
        [.., 1] => [0, 0x8080, 0x8080],
        _ => [0xffff, 0x8080, 0x8080],
    };
    let icc = ink_profile(4, "Lab ", 0, &[("A2B0", plain_mab(1, &table).bytes())]);
    let expected = [65535.0, 32896.0, 0.0].map(|lightness| writer::bgra_from_lab([lightness, 32896.0, 32896.0]));
    for row in pictures(&icc, 8, &[[0; 4], [255, 0, 0, 0], [0, 0, 0, 255]]) {
        assert_eq!(row, expected.concat());
        assert_eq!(row[4], row[5]);
        assert_eq!(row[5], row[6]);
    }
}

#[test]
fn the_intent_chooses_between_a_v2_perceptual_and_a_v4_relative_table() {
    let inks = [[0; 4], [255, 0, 0, 0]];
    let table = |place: &[i64]| [0xffff - 0x4000 * place[0], 0x8080, 0x8080];
    let mab = plain_mab(2, &table).bytes();
    let mft = own_table(2);
    let shown = |intent, tags: &[(&str, Vec<u8>)]| pictures(&ink_profile(4, "Lab ", intent, tags), 8, &inks);
    let expected = shown(1, &[("A2B1", mab.clone())]);
    let both = [("A2B0", mft), ("A2B1", mab.clone())];
    assert_eq!(shown(1, &both), expected);
    assert_ne!(shown(0, &both), expected);
    assert_eq!(shown(1, &[("A2B0", mab)]), expected);
}

fn encoded(xyz: [f64; 3]) -> [i64; 3] {
    xyz.map(|value| ((value * 32768.0).round() as i64).clamp(0, 65535))
}

#[test]
fn xyz_tables_in_mft_and_mab_match_linear_srgb_under_d50() {
    let targets = [
        [0.9642, 1.0, 0.8249],
        [0.43607, 0.22250, 0.01393],
        [0.38506, 0.71687, 0.09710],
        [0.14307, 0.06062, 0.71417],
        [0.0, 0.0, 0.0],
    ];
    let table = |place: &[i64]| encoded(targets[place.iter().position(|side| *side == 1).map_or(0, |index| index + 1)]);
    let inks = [[0; 4], [255, 0, 0, 0], [0, 255, 0, 0], [0, 0, 255, 0], [0, 0, 0, 255]];
    let expected = targets.map(writer::bgra_from_d50).concat();
    let coarse = targets
        .map(|xyz| writer::bgra_from_d50(encoded(xyz).map(|value| ((value + 128) / 257 * 257) as f64 / 32768.0)));
    for (version, tag, wanted) in [
        (2, straight_table(1, &table), &coarse.concat()),
        (2, straight_table(2, &table), &expected),
        (4, plain_mab(2, &table).bytes(), &expected),
    ] {
        for row in pictures(&ink_profile(version, "XYZ ", 0, &[("A2B0", tag)]), 8, &inks) {
            assert!(error(&row, wanted) <= 1, "{row:?} != {wanted:?}");
        }
    }
    let over_white = ink_profile(4, "XYZ ", 0, &[("A2B0", plain_mab(2, &|_| encoded([1.9; 3])).bytes())]);
    for row in pictures(&over_white, 8, &[[0; 4]]) {
        assert_eq!(row, [255; 4]);
    }
}

#[test]
fn mab_colors_are_premultiplied_and_lose_the_white_matte() {
    let table = |place: &[i64]| [if place[3] == 1 { 0x6000 } else { 0xffff }, 0x8080, 0x8080];
    let icc = ink_profile(4, "Lab ", 0, &[("A2B0", plain_mab(2, &table).bytes())]);
    let expected = half_clear(&writer::bgra_from_lab([24576.0, 32896.0, 32896.0]));
    let with_clear = [&expected[..], &[0; 4]].concat();
    let tiff = writer::tiff(2, 8, 5, 5, 2, &icc, &[0, 0, 0, 255, 128, 0, 255, 0, 0, 0]);
    assert_eq!(tiff_pixels(&tiff, None), with_clear);
    let halves: Vec<_> = expected.iter().map(|value| value / 2).collect();
    assert_eq!(tiff_pixels(&tiff, Some(1)), halves);
    let white = vec![255; 2];
    let planes = [white.clone(), white.clone(), white, vec![127, 255], vec![128, 0]];
    let photoshop = writer::photoshop(2, 4, 8, &planes, &[(1039, &icc), (1053, &[0; 4])]);
    assert_eq!(photoshop_pixels(&photoshop), with_clear);
}

fn with(tag: &[u8], start: usize, bytes: &[u8]) -> Vec<u8> {
    let mut changed = tag.to_vec();
    changed[start..start + bytes.len()].copy_from_slice(bytes);
    changed
}

#[test]
fn malformed_mab_tables_keep_the_untagged_ink_mix() {
    let expected = pictures(&[], 8, &INKS);
    let valid = Mab {
        m_curves: identity_curves(3),
        matrix: Some([1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0]),
        ..plain_mab(2, &|_| [0x8000, 0x8080, 0x8080])
    }
    .bytes();
    let size = valid.len();
    let end = number(size as i64, 4);
    let table = u32::from_be_bytes(*valid[24..].first_chunk().unwrap()) as usize;
    let flat_curve = with(&valid, 32, &writer::parametric_curve(1, &[1.0, 0.0, 0.0]));

    let mut tags: Vec<_> = [12, 16, 20, 24, 28].map(|field| with(&valid, field, &[0; 4])).into();
    tags.extend([28, 34, size].map(|offset| with(&valid, 12, &number(offset as i64, 4))));
    tags.extend(
        [(8, 3), (9, 4), (table, 1), (table, 34), (table + 16, 0), (table + 16, 3)]
            .map(|(place, value)| with(&valid, place, &[value])),
    );
    tags.push(valid[..size - 1].to_vec());
    tags.push(with(&valid, 16, &number(size as i64 - 44, 4)));
    tags.push(with(&valid, 32, b"nope"));
    tags.push(with(&valid, 32, b"para\0\0\0\0\0\x05\0\0"));
    tags.push(flat_curve.clone());
    let mut variants: Vec<_> = tags.into_iter().map(|tag| vec![("A2B0", tag)]).collect();

    variants.push(vec![("A2B0", with(&valid, 12, &end)), ("A2B2", identity_curves(3).concat())]);
    let escaping = [&with(&valid, 12, &end)[..], b"curv\0\0\0\0\0\0\0\x01"].concat();
    variants.push(vec![("A2B0", escaping), ("A2B2", [vec![0; 4], identity_curves(2).concat()].concat())]);
    let flat_after_the_end = [with(&valid, 12, &end), flat_curve, identity_curves(2).concat()].concat();
    variants.push(vec![("A2B0", flat_after_the_end)]);
    variants.push(vec![("A2B0", with(&valid, 32, b"curv\0\0\0\0\0\0\0\x64"))]);

    assert_eq!(variants.len(), 23);
    for (index, tags) in variants.iter().enumerate() {
        assert_eq!(pictures(&ink_profile(4, "Lab ", 0, tags), 8, &INKS), expected, "variant {index}");
    }
}
