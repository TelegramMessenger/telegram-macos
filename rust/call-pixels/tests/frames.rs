use telegram_call_pixels::{Frame, Order, Plane, Size, Turn};

const PI: f32 = f32::from_bits(0x4049_0FDA);

fn size(width: usize, height: usize) -> Size {
    Size { width, height }
}

fn accepts(whole: Size, counts: [usize; 3], strides: [usize; 3]) -> bool {
    let bytes = vec![0; counts.into_iter().max().unwrap_or(0)];
    let [y, u, v] = std::array::from_fn(|at| Plane { bytes: &bytes[..counts[at]], stride: strides[at] });
    Frame::new(whole, y, u, v).is_some()
}

#[test]
fn planes_that_do_not_cover_the_frame_are_refused() {
    let (counts, strides) = ([11 * 4 + 9, 6 * 2 + 5, 7 * 2 + 5], [11, 6, 7]);
    assert!(accepts(size(9, 5), counts, strides));
    for at in 0..3 {
        let mut short = counts;
        short[at] -= 1;
        assert!(!accepts(size(9, 5), short, strides));
        short[at] = 0;
        assert!(!accepts(size(9, 5), short, strides));
        for stride in [0, 4, 1 << 31, 1 << 40, usize::MAX] {
            let mut wrong = strides;
            wrong[at] = stride;
            assert!(!accepts(size(9, 5), counts, wrong));
        }
    }
    assert!(accepts(size(9, 1), [9, 5, 5], [i32::MAX as usize; 3]));
}

#[test]
fn picture_bytes_are_bounded_before_allocating_the_output() {
    assert_eq!(size(4096, 4096).bytes(), 1 << 26);
    for invalid in [size(usize::MAX, 1), size(1, usize::MAX), size(4096, 4097), size(0, 3)] {
        assert_eq!(invalid.bytes(), 0);
    }
}

#[test]
fn frames_without_pixels_or_with_too_many_are_refused() {
    let many = [1 << 24, 1 << 23, 1 << 23];
    assert!(accepts(size(1 << 24, 1), many, many));
    assert!(accepts(size(1, 1 << 24), many, [1; 3]));
    assert!(accepts(size(4096, 4096), many, [4096, 2048, 2048]));
    for (width, height) in
        [(4097, 4096), (4096, 4097), (0, 4), (4, 0), (usize::MAX, 1), (1, usize::MAX), (1 << 33, 1 << 33)]
    {
        assert!(!accepts(size(width, height), [1 << 25; 3], [1 << 13; 3]));
    }
}

#[test]
fn only_the_four_angles_of_swift_are_turns() {
    for angle in [0.0, -0.0, PI / 2.0, PI, PI * 3.0 / 2.0] {
        assert!(Turn::new(angle, false, false).is_some());
    }
    for angle in [1.0, -PI, PI * 2.0, PI.next_up(), PI.next_down(), f32::NAN, f32::INFINITY, f32::NEG_INFINITY] {
        assert_eq!(Turn::new(angle, false, false), None);
    }
}

#[test]
fn pictures_of_another_size_are_refused_and_stay_as_they_are() {
    let bytes = [90; 60];
    let [y, u, v] = [10, 5, 5].map(|stride| Plane { bytes: &bytes, stride });
    let frame = Frame::new(size(10, 6), y, u, v).expect("a frame");
    let turn = Turn::new(0.0, false, false).expect("a turn");
    for (width, height) in
        [(0, 1), (1, 0), (11, 6), (10, 7), (usize::MAX, 1), (1, usize::MAX), (usize::MAX, usize::MAX)]
    {
        assert!(!frame.paint(size(width, height), turn, Order::Bgra, &mut []));
    }
    for count in [0, 239, 241] {
        let mut picture = vec![7; count];
        assert!(!frame.paint(size(10, 6), turn, Order::Bgra, &mut picture));
        assert!(picture.iter().all(|&byte| byte == 7));
    }
    assert!(frame.paint(size(10, 6), turn, Order::Bgra, &mut [0; 240]));
}

#[test]
fn large_boxes_of_the_luma_leave_nothing_for_the_small_ones_of_the_chroma() {
    let bytes = vec![255; 1053 * 30];
    let [y, u, v] = [1053, 527, 527].map(|stride| Plane { bytes: &bytes, stride });
    let frame = Frame::new(size(1053, 30), y, u, v).expect("a frame");
    let mut picture = [0; 65 * 4];
    assert!(frame.paint(size(65, 1), Turn::new(0.0, false, false).expect("a turn"), Order::Bgra, &mut picture));
    assert!(picture.as_chunks().0.iter().all(|pixel| *pixel == [255, 120, 255, 255]), "{picture:?}");
}

#[test]
fn padded_planes_turn_and_mirror_with_rgba_and_bgra_byte_order() {
    let luma = [80, 100, 120, 0, 255, 140, 160, 180, 77];
    let blue = [90, 160, 3];
    let red = [150, 110, 53, 8];
    let y = Plane { bytes: &luma, stride: 5 };
    let u = Plane { bytes: &blue, stride: 3 };
    let v = Plane { bytes: &red, stride: 4 };
    let frame = Frame::new(size(3, 2), y, u, v).expect("a frame");
    let colours: [[u8; 4]; 6] = [
        [112, 77, 14, 255],
        [132, 97, 34, 255],
        [95, 121, 178, 255],
        [172, 137, 74, 255],
        [192, 157, 94, 255],
        [155, 181, 238, 255],
    ];
    let cases = [
        (0, false, false, [0, 1, 2, 3, 4, 5]),
        (1, false, false, [3, 0, 4, 1, 5, 2]),
        (1, true, false, [5, 2, 4, 1, 3, 0]),
        (1, false, true, [0, 3, 1, 4, 2, 5]),
        (1, true, true, [2, 5, 1, 4, 0, 3]),
        (2, false, false, [5, 4, 3, 2, 1, 0]),
        (3, false, false, [2, 5, 1, 4, 0, 3]),
    ];
    for (quarter, horizontal, vertical, order) in cases {
        let turn = Turn::new(PI * quarter as f32 / 2.0, horizontal, vertical).expect("a turn");
        let dimensions = if quarter % 2 == 0 { size(3, 2) } else { size(2, 3) };
        assert_eq!(turn.turned(size(3, 2)), dimensions);
        let expected_rgba: Vec<u8> = order.into_iter().flat_map(|i| colours[i]).collect();
        let expected_bgra: Vec<u8> =
            order.into_iter().flat_map(|i| [colours[i][2], colours[i][1], colours[i][0], 255]).collect();
        let mut rgba = vec![0; 24];
        let mut bgra = vec![0; 24];
        assert!(frame.paint(size(3, 2), turn, Order::Rgba, &mut rgba));
        assert!(frame.paint(size(3, 2), turn, Order::Bgra, &mut bgra));
        assert_eq!(rgba, expected_rgba);
        assert_eq!(bgra, expected_bgra);
        if quarter == 1 && horizontal && vertical {
            let mut smaller = vec![0; 8];
            assert_eq!(turn.turned(size(2, 1)), size(1, 2));
            assert!(frame.paint(size(2, 1), turn, Order::Rgba, &mut smaller));
            assert_eq!(smaller, [144, 139, 136, 255, 114, 109, 106, 255]);
        }
    }
}

#[test]
fn a_flat_picture_stays_flat_at_every_size() {
    let whole = size(641, 359);
    let y_bytes = vec![200; 641 * 359];
    let u_bytes = vec![90; 321 * 180];
    let v_bytes = vec![170; 321 * 180];
    let frame = Frame::new(
        whole,
        Plane { bytes: &y_bytes, stride: 641 },
        Plane { bytes: &u_bytes, stride: 321 },
        Plane { bytes: &v_bytes, stride: 321 },
    )
    .expect("a frame");
    let turn = Turn::new(0.0, false, false).expect("a turn");
    let mut full = vec![0; whole.bytes()];
    assert!(frame.paint(whole, turn, Order::Bgra, &mut full));
    let first = full[0..4].to_vec();
    for (width, height) in [(641, 359), (640, 358), (320, 180), (161, 90), (7, 3), (1, 1), (3, 359), (641, 2)] {
        let target = size(width, height);
        let mut picture = vec![0; target.bytes()];
        assert!(frame.paint(target, turn, Order::Bgra, &mut picture));
        assert!(picture.chunks_exact(4).all(|pixel| pixel == first.as_slice()));
    }
}

#[test]
fn turns_and_mirrors_move_the_corners() {
    let luma = [10, 20, 30, 40, 50, 60];
    let grey = [127, 128];
    let [y, u, v] = [(&luma[..], 3), (&grey[..], 2), (&grey[..], 2)].map(|(bytes, stride)| Plane { bytes, stride });
    let frame = Frame::new(size(3, 2), y, u, v).expect("a frame");
    let greens = |angle, horizontal, vertical| {
        let mut picture = [0; 24];
        let turn = Turn::new(angle, horizontal, vertical).expect("a turn");
        assert!(frame.paint(size(3, 2), turn, Order::Rgba, &mut picture));
        let greens: [u8; 6] =
            std::array::from_fn(|at| picture[at * 4 + 1] / 10 * 10 + 10 * u8::from(picture[at * 4 + 1] % 10 > 5));
        (turn.turned(size(3, 2)), greens)
    };
    assert_eq!(greens(0.0, false, false), (size(3, 2), [10, 20, 30, 40, 50, 60]));
    assert_eq!(greens(PI / 2.0, false, false), (size(2, 3), [40, 10, 50, 20, 60, 30]));
    assert_eq!(greens(PI, false, false), (size(3, 2), [60, 50, 40, 30, 20, 10]));
    assert_eq!(greens(PI * 3.0 / 2.0, false, false), (size(2, 3), [30, 60, 20, 50, 10, 40]));
    assert_eq!(greens(0.0, true, false), (size(3, 2), [30, 20, 10, 60, 50, 40]));
    assert_eq!(greens(0.0, false, true), (size(3, 2), [40, 50, 60, 10, 20, 30]));
    assert_eq!(greens(PI / 2.0, true, false), (size(2, 3), [60, 30, 50, 20, 40, 10]));
    assert_eq!(greens(PI / 2.0, false, true), (size(2, 3), [10, 40, 20, 50, 30, 60]));
}

#[test]
fn a_large_turned_frame_keeps_the_short_band_and_the_chroma_phase() {
    let whole = size(1921, 1123);
    let bytes: Vec<_> = (0..whole.width * whole.height).map(|i| (i ^ (i >> 7)) as u8).collect();
    let [y, u, v] = [1921, 961, 961].map(|stride| Plane { bytes: &bytes, stride });
    let frame = Frame::new(whole, y, u, v).unwrap();
    let render = |angle, horizontal| {
        let mut pixels = vec![0; whole.bytes()];
        assert!(frame.paint(whole, Turn::new(angle, horizontal, false).unwrap(), Order::Rgba, &mut pixels));
        pixels
    };
    let upright = render(0.0, false);
    let turned = render(PI / 2.0, true);
    for (i, &pixel) in upright.as_chunks::<4>().0.iter().enumerate() {
        let x = whole.height - 1 - i / whole.width;
        let y = whole.width - 1 - i % whole.width;
        assert_eq!(turned.as_chunks::<4>().0[y * whole.height + x], pixel);
    }
}

#[test]
fn every_pixel_of_a_turned_frame_is_the_pixel_of_its_own_colors() {
    for (width, height) in [(1usize, 1usize), (33, 65), (64, 3), (97, 70), (129, 66), (160, 128)] {
        let half = width.div_ceil(2) + 3;
        let [luma, blueness, redness] = [31, 77, 101]
            .map(|step| -> Vec<u8> { (0..(width + 3) * (height + 1)).map(|at| (at * step + at / 7) as u8).collect() });
        let [y, u, v] =
            [(&luma, width + 1), (&blueness, half), (&redness, half)].map(|(bytes, stride)| Plane { bytes, stride });
        let frame = Frame::new(size(width, height), y, u, v).expect("a frame");
        let pixel = |x: usize, line: usize| {
            let chroma = line / 2 * half + x / 2;
            let [y, u, v] = [luma[line * (width + 1) + x], blueness[chroma], redness[chroma]].map(|byte| [byte]);
            let [y, u, v] = [&y, &u, &v].map(|bytes| Plane { bytes, stride: 1 });
            let turn = Turn::new(0.0, false, false).expect("a turn");
            let frame = Frame::new(size(1, 1), y, u, v).expect("a pixel");
            let mut pixel = [0; 4];
            assert!(frame.paint(size(1, 1), turn, Order::Bgra, &mut pixel));
            pixel
        };
        let pixels: Vec<[u8; 4]> = (0..width * height).map(|at| pixel(at % width, at / width)).collect();
        for quarters in 0..4 {
            for (horizontal, vertical) in [(false, false), (true, false), (false, true), (true, true)] {
                let turn = Turn::new([0.0, PI / 2.0, PI, PI * 3.0 / 2.0][quarters], horizontal, vertical);
                let across = horizontal != (quarters >= 2);
                let down = vertical != (quarters == 1 || quarters == 2);
                let turned = if quarters % 2 == 0 { size(width, height) } else { size(height, width) };
                let mut picture = vec![0; width * height * 4];
                assert!(frame.paint(size(width, height), turn.expect("a turn"), Order::Bgra, &mut picture));
                for (at, found) in picture.as_chunks::<4>().0.iter().enumerate() {
                    let (column, row) = (at % turned.width, at / turned.width);
                    let (x, line) = if quarters % 2 == 0 { (column, row) } else { (row, column) };
                    let x = if across { width - 1 - x } else { x };
                    let line = if down { height - 1 - line } else { line };
                    let expected = pixels[line * width + x];
                    assert_eq!(*found, expected, "{width}x{height} {quarters} {horizontal} {vertical} {at}");
                }
            }
        }
    }
}
