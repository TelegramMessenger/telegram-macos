use super::*;

fn edit(op: u8, fields: &[f64]) -> Vec<f64> {
    let mut message = vec![op];
    message.extend(fields.iter().flat_map(|v| v.to_le_bytes()));
    answer(&message)
        .unwrap()
        .chunks_exact(8)
        .map(|w| f64::from_le_bytes(w.try_into().unwrap()))
        .collect()
}

fn close(got: &[f64], expected: &[f64]) {
    assert_eq!(got.len(), expected.len());
    for (a, b) in got.iter().zip(expected) {
        assert!((a - b).abs() < 1e-9, "{got:?} != {expected:?}");
    }
}

#[test]
fn a_video_is_cut_to_a_minute_and_never_empty() {
    for (input, expected) in [
        ([90., 5., 80.], [5., 65.]),
        ([10., 0., 10.], [0., 10.]),
        ([f64::INFINITY, 3., 4.], [0., 0.]),
        ([10., 20., 30.], [9.99, 10.]),
    ] {
        close(&edit(1, &input), &expected);
    }
}

#[test]
fn the_crop_stays_inside_the_photo() {
    let [zoom, x, y] = reframe([1600., 900., 1., 0., 0., 0., 50., 50., 9., 0., 0.]);
    assert_eq!(zoom, 4.);
    let [left, top, w, h] = crop(1600., 900., zoom, x, y, false);
    assert_eq!([left, top, w / h], [0., 0., 9. / 16.]);
    let [_, top, w, _] = crop(1600., 900., 1., 0., 0., true);
    assert!(top < 0. && w == 1600.);
}

#[test]
fn the_colour_cube_stores_red_fastest_as_native_floats() {
    let mut data = Vec::new();
    cube([[0., 0.5], [0.25, 1.], [0.75, 0.125]], &mut data);
    let expected: Vec<_> = (0..8)
        .flat_map(|i| {
            [
                [0f32, 0.5][i & 1],
                [0.25, 1.][(i >> 1) & 1],
                [0.75, 0.125][i >> 2],
                1.,
            ]
        })
        .flat_map(f32::to_le_bytes)
        .collect();
    assert_eq!(data, expected);
}

#[test]
fn curves_and_tints_are_independent() {
    let mut values = [0., 0.25, 0.5, 0.75, 1.].repeat(3);
    values.extend([-1., 0.5, -1., 0.5]);
    assert_eq!(cubes(&values).unwrap(), [0, 0]);
    values[15] = 16711680.;
    let tint = cubes(&values).unwrap();
    assert_eq!(tint.len(), 65538);
    assert_eq!(&tint[..2], &[0, 1]);
    assert_eq!(&tint[2..6], &0.2515f32.to_le_bytes());
    values[0] = 0.5;
    let pair = cubes(&values).unwrap();
    assert_eq!(&pair[..2], &[1, 1]);
    assert_eq!(&pair[2..6], &0.5f32.to_le_bytes());
    assert_eq!(&pair[65538..], &tint[2..]);
    values[16] = 0.;
    values[17] = 0.;
    let light = cubes(&values).unwrap();
    assert_eq!(
        &light[light.len() - 8..light.len() - 4],
        &0.7485f32.to_le_bytes()
    );
}

fn changes(flags: &[u8; 14], gate: usize) -> Vec<usize> {
    let base = gates(flags).unwrap();
    (0..flags.len())
        .filter(|&index| {
            let mut changed = *flags;
            changed[index] ^= 1;
            gates(&changed).unwrap()[gate] != base[gate]
        })
        .collect()
}

#[test]
fn what_stops_an_edit() {
    let mut editor = [0; 14];
    editor[8] = 1;
    assert_eq!(gates(&editor).unwrap(), [1, 1, 1, 1, 0]);
    assert_eq!(changes(&editor, 0), [0, 1]);
    assert_eq!(changes(&editor, 1), (0..8).collect::<Vec<_>>());
    assert_eq!(changes(&editor, 2), (0..12).collect::<Vec<_>>());
    assert_eq!(changes(&editor, 3), [0, 2, 3, 4, 6, 9, 10, 11]);
}

#[test]
fn mentions_are_offered_while_the_caption_is_edited() {
    let mut caption = [0; 14];
    caption[8] = 1;
    assert_eq!(gates(&caption).unwrap()[4], 0);
    caption[12] = 1;
    assert_eq!(gates(&caption).unwrap()[4], 1);
    assert_eq!(changes(&caption, 4), [2, 3, 4, 6, 8, 12, 13]);
}

#[test]
fn a_pinch_keeps_the_point_under_the_fingers() {
    let pinch = |s, x, y| {
        edit(
            3,
            &[1600., 900., 90., 160., 1.5, 0.1, 0.05, 0., 0., s, x, y],
        )
    };
    close(
        &pinch(2., 0.25, -0.25),
        &[3., 0.25 + (0.1 - 0.25) * 2., -0.25 + (0.05 + 0.25) * 2.],
    );
    close(&pinch(100., 0., 0.), &[4., 0.1 * 4. / 1.5, 0.05 * 4. / 1.5]);
    close(&pinch(0.01, 0., 0.), &[1., 0.1 / 1.5, 0.]);
}

#[test]
fn a_moved_note_stays_in_the_story() {
    for (end, cases) in [
        (
            12.,
            &[(1.5, 5.5), (-1., 3.), (-9., 2.), (5., 9.), (9., 9.)][..],
        ),
        (5., &[(-9., 3.), (0., 3.), (9., 3.)][..]),
    ] {
        for &(delta, expected) in cases {
            assert_eq!(
                edit(
                    4,
                    &[4., 10., 13., delta, if end == 12. { 2. } else { 3. }, end]
                ),
                [expected]
            );
        }
    }
}

#[test]
fn the_video_is_split_around_the_note() {
    assert_eq!(
        edit(6, &[3., 7., 0., 10.]),
        [0., 3., 0., 3., 7., 1., 7., 10., 0.]
    );
    for (lo, hi, expected) in [
        (0., 20., vec![2., 6.]),
        (3., 5., vec![3., 5.]),
        (4., 20., vec![4., 6.]),
        (6., 20., vec![]),
        (0., 2., vec![]),
    ] {
        assert_eq!(edit(5, &[2., 6., lo, hi]), expected);
    }
}

#[test]
fn empty_segments_are_left_out() {
    assert_eq!(edit(6, &[0., 10., 0., 10.]), [0., 10., 1.]);
    assert_eq!(edit(6, &[0., 0., 0., 10.]), [0., 10., 0.]);
}

#[test]
fn a_stored_timing_is_cut_to_the_file() {
    assert_eq!(edit(7, &[3., 2., 20., 10.]), [2., 10.]);
}

#[test]
fn a_stored_timing_that_cannot_play_is_refused() {
    for input in [
        [-1., 2., 5., 10.],
        [f64::INFINITY, 2., 5., 10.],
        [0., 12., 15., 10.],
    ] {
        assert!(edit(7, &input).is_empty());
    }
}

#[test]
fn clips_use_only_the_overlap_with_the_story() {
    for (lo, hi, offset, expected) in [
        (0., 20., 0.5, vec![1.5, 4., 2.]),
        (3., 5., 0., vec![2., 2., 0.]),
        (0., 2., 0., vec![]),
        (6., 9., 0., vec![]),
    ] {
        assert_eq!(edit(8, &[2., 1., 5., lo, hi, offset]), expected);
    }
}

#[test]
fn an_inset_is_hit_inside_its_circle() {
    for (x, y, hit) in [
        (0.5, 0.5, true),
        (0.69, 0.5, true),
        (0.71, 0.5, false),
        (0.5, 0.5 + 0.19 * 9. / 16., true),
        (0.5, 0.5 + 0.21 * 9. / 16., false),
        (0.67, 0.5 + 0.17 * 9. / 16., false),
    ] {
        assert_eq!(edit(9, &[0.5, 0.5, 0.4, x, y]), [f64::from(hit)]);
    }
}

#[test]
fn note_frames_on_canvas_and_image() {
    for (input, expected) in [
        (
            [1000., 2000., 0.805, 0.204375, 0.3, 1.],
            [655., 258.75, 300.],
        ),
        ([1000., 2000., 2., -1., 0.3, 1.], [700., 0., 300.]),
        ([1000., 2000., 0.5, 0.5, 0.01, 1.], [425., 925., 150.]),
        ([1000., 2000., 0.5, 0.5, 3., 1.], [175., 675., 650.]),
        ([1000., 200., 0.5, 0.5, 0.5, 1.], [400., 0., 200.]),
        ([1000., 2000., 1., 0., 0.8, 0.], [600., -400., 800.]),
        (
            [1000., 2000., f64::NAN, f64::INFINITY, f64::NAN, 1.],
            [655., 258.75, 300.],
        ),
        ([0., 100., 0.805, 0.204375, 0.3, 1.], [0.; 3]),
    ] {
        close(&edit(11, &input), &expected);
    }
}

#[test]
fn damaged_edits_are_rejected() {
    for (op, size) in [14, 24, 88, 96, 48, 32, 32, 32, 48, 40, 152, 48]
        .into_iter()
        .enumerate()
    {
        let mut bytes = vec![op as u8];
        bytes.resize(size + 1, 0);
        assert!(answer(&bytes).is_some());
        for end in 0..bytes.len() {
            assert!(answer(&bytes[..end]).is_none());
        }
        bytes.push(0);
        assert!(answer(&bytes).is_none());
    }
    assert!(answer(&[255]).is_none());
    assert!(gates(&[2; 14]).is_none());
}
