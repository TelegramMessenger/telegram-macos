use crate::writer::{self, Mab, Table, fixed, identity_curve, identity_curves, number};
use crate::{error, half_clear, photoshop_pixels, tetrahedron, tiff_pixels};

const PROBE: [[u8; 3]; 2] = [[64, 128, 192], [200, 40, 90]];

fn xyz(color: [f64; 3]) -> Vec<u8> {
    [b"XYZ \0\0\0\0".to_vec(), color.into_iter().flat_map(fixed).collect()].concat()
}

fn mft(bytes: usize, channels: u8, colors: Table) -> Vec<u8> {
    let scale = if bytes == 1 { 1 } else { 257 };
    let curve: Vec<u8> = (0..256).flat_map(|index| number(index * scale, bytes)).collect();
    let mut table = writer::table_header(bytes, channels, 2);
    table.extend(curve.repeat(channels.into()));
    for value in writer::grid(&vec![2; channels.into()]).iter().flat_map(|place| colors(place)) {
        table.extend(number(if bytes == 1 { (value + 128) / 257 } else { value }, bytes));
    }
    table.extend(curve.repeat(3));
    table
}

fn rgb(profile: &[u8], colors: &[[u8; 3]]) -> Vec<[u8; 3]> {
    let pixels = tiff_pixels(&writer::tiff(colors.len(), 8, 3, 2, 0, profile, &colors.concat()), None);
    pixels.as_chunks::<4>().0.iter().map(|[blue, green, red, _]| [*red, *green, *blue]).collect()
}

fn gray(profile: &[u8], levels: &[u8]) -> Vec<u8> {
    tiff_pixels(&writer::tiff(levels.len(), 8, 1, 1, 0, profile, levels), None)
}

fn srgb_curve() -> Vec<u8> {
    writer::parametric_curve(3, &[2.4, 1.0 / 1.055, 0.055 / 1.055, 1.0 / 12.92, 0.04045])
}

fn curves_profile(first: Option<Vec<u8>>, lights: [Vec<u8>; 3]) -> Vec<u8> {
    let tags = first.into_iter().map(|tag| ("A2B0", tag)).chain(["rXYZ", "gXYZ", "bXYZ"].into_iter().zip(lights));
    let tags: Vec<_> = tags.chain(["rTRC", "gTRC", "bTRC"].map(|name| (name, srgb_curve()))).collect();
    writer::profile(4, "RGB ", "XYZ ", 0, &tags)
}

fn p3_profile(first: Option<Vec<u8>>) -> Vec<u8> {
    let lights = [[0.515121, 0.241196, -0.001053], [0.291977, 0.692245, 0.041885], [0.157104, 0.066574, 0.784073]];
    curves_profile(first, lights.map(xyz))
}

fn matrix_profile(matrix: [f64; 9]) -> Vec<u8> {
    let matrix = std::array::from_fn(|index| matrix.get(index).map_or(0.0, |value| value * 32768.0 / 65535.0));
    let m_curves = vec![srgb_curve(); 3];
    let mab = Mab { m_curves, matrix: Some(matrix), ..Mab::of_curves(3, identity_curves(3)) };
    writer::profile(4, "RGB ", "XYZ ", 0, &[("A2B0", mab.bytes())])
}

fn assert_near(got: &[[u8; 3]], wanted: &[[u8; 3]]) {
    assert!(error(got.as_flattened(), wanted.as_flattened()) <= 1, "{got:?} != {wanted:?}");
}

#[test]
fn gray_mab_mft_and_tinted_lab_in_tiff_and_photoshop() {
    let samples = [0, 64, 128, 192, 255];
    let sepia = |place: &[i64]| {
        let part = place[0] as f64 / 2.0;
        [part * 65535.0, 32896.0 + part * 4000.0, 32896.0 + part * 8000.0].map(|value| value.round() as i64)
    };
    let mab = Mab {
        sides: &[3],
        a_curves: identity_curves(1),
        table: Some(&sepia),
        m_curves: identity_curves(3),
        matrix: Some([1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0]),
        ..Mab::of_curves(1, identity_curves(3))
    };
    let profile = writer::profile(4, "GRAY", "Lab ", 0, &[("A2B0", mab.bytes())]);
    let expected = samples.map(|sample| {
        let part = f64::from(sample) / 255.0;
        writer::bgra_from_lab([part * 65535.0, 32896.0 + part * 4000.0, 32896.0 + part * 8000.0])
    });
    let white_is_zero = writer::tiff(5, 8, 1, 0, 0, &profile, &samples.map(|sample| 255 - sample));
    let photoshop = writer::photoshop(5, 1, 8, &[samples.to_vec()], &[(1039, &profile)]);
    for got in [gray(&profile, &samples), tiff_pixels(&white_is_zero, None), photoshop_pixels(&photoshop)] {
        assert!(error(&got, expected.as_flattened()) <= 1, "{got:?} != {expected:?}");
    }
    assert_ne!(expected[4][2], expected[4][0]);
    let associated = writer::tiff(1, 8, 2, 1, 1, &profile, &[128, 128]);
    let wanted = half_clear(&writer::bgra_from_lab([65535.0, 32896.0 + 4000.0, 32896.0 + 8000.0]));
    assert_eq!(tiff_pixels(&associated, None), wanted);

    let white = [0.9642, 1.0, 0.8249].map(|value: f64| (value * 32768.0).round() as i64);
    for bytes in [1, 2] {
        let table = mft(bytes, 1, &|place| if place[0] == 0 { [0; 3] } else { white });
        let got = gray(&writer::profile(2, "GRAY", "XYZ ", 0, &[("A2B0", table)]), &[0, 255]);
        assert_eq!(got[..4], [0, 0, 0, 255]);
        assert!(got[4..].iter().all(|value| *value >= 253));
    }
    let table = mft(2, 1, &|place| [place[0] * 0xff00, 0x8000, 0x8000]);
    let lab = writer::profile(2, "GRAY", "Lab ", 0, &[("A2B0", table)]);
    assert_eq!(gray(&lab, &[0, 255]), [0, 0, 0, 255, 255, 255, 255, 255]);
}

const FULL_MATRIX: [f64; 12] = [0.9, 0.05, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.95, 0.02, -0.01, 0.0];

fn uneven_table(place: &[i64]) -> [i64; 3] {
    let [red, green, blue] = place[..] else { unreachable!() };
    [16000 + 25000 * red + 8000 * green, 0x8080 + 6000 * red - 4000 * green, 0x8080 + 5000 * blue - 3000 * red]
        .map(|value| value.clamp(0, 65535))
}

fn full_color([red, green, blue]: [u8; 3]) -> [u8; 3] {
    let place = [f64::from(red) / 255.0, f64::from(green) / 255.0 * 2.0, f64::from(blue) / 255.0 * 3.0];
    let cell = [(place[0] as i64).min(0), (place[1] as i64).min(1), (place[2] as i64).min(2)];
    let raw = tetrahedron(place, cell, |corner| uneven_table(&corner).map(|value| value as f64 / 65535.0));
    let [blue, green, red, _] = writer::bgra_from_lab(std::array::from_fn(|row| {
        let weights = &FULL_MATRIX[row * 3..][..3];
        let value = weights[0] * raw[0] + weights[1] * raw[1] + weights[2] * raw[2] + FULL_MATRIX[9 + row];
        value.clamp(0.0, 1.0) * 65535.0
    }));
    [red, green, blue]
}

#[test]
fn all_four_shapes_of_an_rgb_mab_match_the_reference() {
    let p3 = [0.515121, 0.291977, 0.157104, 0.241196, 0.692245, 0.066574, -0.001053, 0.041885, 0.784073];
    let cube: Vec<_> =
        writer::grid(&[6; 3]).iter().map(|place| std::array::from_fn(|channel| (place[channel] * 51) as u8)).collect();
    assert_near(&rgb(&matrix_profile(p3), &cube), &rgb(&p3_profile(None), &cube));

    let b_curves = vec![writer::gamma_curve(2.0), identity_curve(), writer::parametric_curve(0, &[0.5])];
    let b_only = writer::profile(4, "RGB ", "Lab ", 0, &[("A2B0", Mab::of_curves(3, b_curves).bytes())]);
    let middle: f64 = 128.0 / 255.0;
    let [blue, green, red, _] =
        writer::bgra_from_lab([middle.powf(2.0), middle, middle.powf(0.5)].map(|v| v * 65535.0));
    assert_near(&rgb(&b_only, &[[128; 3]]), &[[red, green, blue]]);

    let colors = [[0, 0, 0], [255, 0, 0], [128, 96, 170], [255, 255, 255], [64, 200, 32]];
    let mut mab = Mab {
        sides: &[2, 3, 4],
        a_curves: identity_curves(3),
        table: Some(&uneven_table),
        ..Mab::of_curves(3, identity_curves(3))
    };
    let a_only = writer::profile(4, "RGB ", "Lab ", 0, &[("A2B0", mab.bytes())]);
    mab.m_curves = identity_curves(3);
    mab.matrix = Some(FULL_MATRIX);
    let full = writer::profile(4, "RGB ", "Lab ", 0, &[("A2B0", mab.bytes())]);
    assert_near(&rgb(&full, &colors), &colors.map(full_color));

    let tiff = writer::tiff(5, 8, 3, 2, 0, &a_only, colors.as_flattened());
    let planes: Vec<Vec<u8>> = (0..3).map(|channel| colors.map(|color| color[channel]).to_vec()).collect();
    let photoshop = writer::photoshop(5, 3, 8, &planes, &[(1039, &a_only)]);
    assert_eq!(tiff_pixels(&tiff, None), photoshop_pixels(&photoshop));
}

#[test]
fn rgb_profiles_choose_a_table_by_intent_and_pass_over_an_mpet_table() {
    let perceptual = mft(2, 3, &|place| [0x4000 + place[0] * 0x8000, 0x8000, 0x8000]);
    let relative = Mab::of_curves(3, identity_curves(3)).bytes();
    let both = writer::profile(4, "RGB ", "Lab ", 1, &[("A2B0", perceptual), ("A2B1", relative.clone())]);
    assert!(rgb(&both, &[[255, 128, 128]])[0][0] > 200);
    let small = mft(1, 3, &|place| [place[0] * 32768, place[1] * 32768, place[2] * 27030]);
    assert_eq!(rgb(&writer::profile(2, "RGB ", "XYZ ", 0, &[("A2B0", small)]), &[[0; 3]]), [[0; 3]]);

    let untagged = rgb(&[], &PROBE);
    let srgb = [0.43607, 0.38506, 0.14307, 0.22250, 0.71687, 0.06062, 0.01393, 0.09710, 0.71417];
    assert_near(&rgb(&matrix_profile(srgb), &PROBE), &untagged);
    let mpet = [b"mpet".to_vec(), vec![0; 32]].concat();
    let p3 = rgb(&p3_profile(None), &PROBE);
    assert_eq!(rgb(&p3_profile(Some(mpet)), &PROBE), p3);
    assert_ne!(p3, untagged);
    let mut broken = relative;
    broken[12..16].fill(0);
    assert_eq!(rgb(&p3_profile(Some(broken)), &PROBE), untagged);
}

#[test]
fn invalid_and_damaged_profiles_are_read_safely() {
    let gray_mab = Mab {
        sides: &[2],
        a_curves: identity_curves(1),
        table: Some(&|_| [0x8000, 0x8080, 0x8080]),
        ..Mab::of_curves(1, identity_curves(3))
    };
    let gray_profile = writer::profile(4, "GRAY", "Lab ", 0, &[("A2B0", gray_mab.bytes())]);
    let rgb_mab = Mab {
        sides: &[2; 3],
        a_curves: identity_curves(3),
        table: Some(&|_| [0x4000; 3]),
        ..Mab::of_curves(3, identity_curves(3))
    };
    let rgb_profile = writer::profile(4, "RGB ", "XYZ ", 0, &[("A2B0", rgb_mab.bytes())]);
    let curves = p3_profile(None);
    let untagged = rgb(&[], &PROBE);
    let untagged_gray = gray(&[], &[64, 192]);
    assert_ne!(gray(&gray_profile, &[64, 192]), untagged_gray);
    assert_ne!(rgb(&rgb_profile, &PROBE), untagged);
    assert_ne!(rgb(&curves, &PROBE), untagged);

    let without_a_table = Mab::of_curves(1, identity_curves(3)).bytes();
    let without_a_table = writer::profile(4, "GRAY", "Lab ", 0, &[("A2B0", without_a_table)]);
    assert_eq!(gray(&without_a_table, &[64, 192]), untagged_gray);
    let short_light =
        curves_profile(None, [xyz([0.5, 0.2, 0.0])[..16].to_vec(), xyz([0.3, 0.7, 0.0]), xyz([0.1, 0.0, 0.8])]);
    let mut wrong_size = curves.clone();
    wrong_size[..4].copy_from_slice(&number(curves.len() as i64 + 4, 4));
    let mut unaligned = curves.clone();
    unaligned[136..140].copy_from_slice(&number(206, 4));
    let mut large_side = mft(1, 3, &|_| [0; 3]);
    large_side[10] = 66;
    let large_side = writer::profile(2, "RGB ", "XYZ ", 0, &[("A2B0", large_side)]);
    let four_channels = Mab {
        sides: &[2; 4],
        a_curves: identity_curves(4),
        table: Some(&|_| [0; 3]),
        ..Mab::of_curves(4, identity_curves(3))
    };
    let four_channels = writer::profile(4, "RGB ", "Lab ", 0, &[("A2B0", four_channels.bytes())]);
    for (index, broken) in [short_light, wrong_size, unaligned, large_side, four_channels].iter().enumerate() {
        assert_eq!(rgb(broken, &PROBE), untagged, "profile {index}");
    }

    let mut state = 0x51e7_a4d1_9b32_0077_u64;
    let mut next = |limit: usize| {
        state = state.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        (state >> 33) as usize % limit
    };
    for (seed, is_gray) in [(gray_profile, true), (rgb_profile, false), (curves, false)] {
        for _ in 0..200 {
            let mut damaged = seed.clone();
            for _ in 0..=next(4) {
                let place = next(damaged.len());
                damaged[place] = next(256) as u8;
            }
            if is_gray {
                gray(&damaged, &[128]);
            } else {
                rgb(&damaged, &[[128, 64, 192]]);
            }
        }
    }
}
