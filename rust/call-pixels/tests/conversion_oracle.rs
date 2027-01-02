use telegram_call_pixels::{Frame, Order, Plane, Size, Turn};

const PI: f32 = f32::from_bits(0x4049_0FDA);
type Picture = [(Vec<u8>, usize); 3];

fn size(width: usize, height: usize) -> Size {
    Size { width, height }
}

fn chroma(s: Size) -> Size {
    size(s.width.div_ceil(2), s.height.div_ceil(2))
}

fn planes(s: Size) -> [Size; 3] {
    [s, chroma(s), chroma(s)]
}

fn random_picture(s: Size, padding: [usize; 3], tail: usize, state: &mut u64) -> Picture {
    let dimensions = planes(s);
    std::array::from_fn(|i| {
        let p = dimensions[i];
        let stride = p.width + padding[i];
        let bytes = (0..stride * (p.height - 1) + p.width + tail)
            .map(|_| {
                *state ^= *state << 13;
                *state ^= *state >> 7;
                *state ^= *state << 17;
                (*state >> 24) as u8
            })
            .collect();
        (bytes, stride)
    })
}

fn frame(s: Size, picture: &Picture) -> Frame<'_> {
    let [y, u, v] = picture.each_ref().map(|(bytes, stride)| Plane { bytes, stride: *stride });
    Frame::new(s, y, u, v).expect("a frame")
}

fn old_rgba(s: Size, picture: &Picture, quarter: usize, horizontal: bool, vertical: bool) -> (Size, Vec<u8>) {
    let [y, u, v] = picture.each_ref();
    let w = s.width as isize;
    let h = s.height as isize;
    let (turned, mut dx, mut dy) = match quarter {
        0 => (s, 1, w),
        1 => (size(s.height, s.width), h, -1),
        2 => (s, -1, -w),
        3 => (size(s.height, s.width), -h, 1),
        _ => unreachable!(),
    };
    if horizontal {
        dx = -dx;
    }
    if vertical {
        dy = -dy;
    }
    let start = (if dx < 0 { (1 - w) * dx } else { 0 }) + (if dy < 0 { (1 - h) * dy } else { 0 });
    let mut rgba = vec![255; s.width * s.height * 4];
    let byte = |value: f32| value.round().clamp(0.0, 255.0) as u8;
    for row in 0..s.height {
        for column in 0..s.width {
            let luma = f32::from(y.0[row * y.1 + column]);
            let u = f32::from(u.0[row / 2 * u.1 + column / 2]) - 127.5;
            let v = f32::from(v.0[row / 2 * v.1 + column / 2]) - 127.5;
            let at = (start + row as isize * dy + column as isize * dx) as usize * 4;
            rgba[at..at + 3].copy_from_slice(&[
                byte(luma + 1.403 * v),
                byte(luma - 0.344 * u - 0.714 * v),
                byte(luma + 1.770 * u),
            ]);
        }
    }
    (turned, rgba)
}

fn paint(
    frame: &Frame<'_>,
    s: Size,
    quarter: usize,
    horizontal: bool,
    vertical: bool,
    order: Order,
    turned: Size,
) -> Vec<u8> {
    let angle = PI * quarter as f32 / 2.0;
    let turn = Turn::new(angle, horizontal, vertical).expect("a turn");
    assert_eq!(turn.turned(s), turned);
    let mut picture = vec![0; turned.width * turned.height * 4];
    assert!(frame.paint(s, turn, order, &mut picture));
    picture
}

fn equal_bytes(actual: &[u8], expected: &[u8], context: impl std::fmt::Debug) {
    assert_eq!(actual.len(), expected.len(), "{context:?}");
    if let Some(at) = actual.iter().zip(expected).position(|(a, b)| a != b) {
        panic!("{context:?}: at byte {at}, got {}, expected {}", actual[at], expected[at]);
    }
}

#[test]
fn every_luma_and_chroma_triple_gives_the_bytes_of_the_old_converter() {
    let side = 4096;
    let half = side / 2;
    let (mut y, mut u, mut v) = (vec![0; side * side], vec![0; half * half], vec![0; half * half]);
    for block in 0..half * half {
        let (row, column) = (block / half, block % half);
        u[block] = (block & 255) as u8;
        v[block] = (block >> 8 & 255) as u8;
        let luma_start = ((block >> 16) * 4) as u8;
        for quad in 0..4 {
            y[(row * 2 + quad / 2) * side + column * 2 + quad % 2] = luma_start + quad as u8;
        }
    }
    let mut hit = vec![false; 1 << 24];
    for (index, &luma) in y.iter().enumerate() {
        let chroma = index / 2 / side * half + index % side / 2;
        hit[usize::from(luma) * 65536 + usize::from(u[chroma]) * 256 + usize::from(v[chroma])] = true;
    }
    assert_eq!(hit.into_iter().filter(|&seen| seen).count(), 1 << 24);
    let s = size(side, side);
    let picture = [(y, side), (u, half), (v, half)];
    let (turned, expected) = old_rgba(s, &picture, 0, false, false);
    assert_eq!(turned, s);
    let actual = paint(&frame(s, &picture), s, 0, false, false, Order::Rgba, turned);
    equal_bytes(&actual, &expected, "all 16,777,216 triples");
}

#[test]
fn sizes_strides_turns_and_mirrors_give_the_bytes_of_the_old_converter() {
    let mut state = 0x9E37_79B9_7F4A_7C15;
    let sizes = [
        (1, 1),
        (1, 2),
        (2, 1),
        (2, 2),
        (3, 1),
        (1, 3),
        (3, 3),
        (5, 7),
        (8, 8),
        (17, 9),
        (33, 31),
        (64, 48),
        (127, 65),
        (160, 90),
        (641, 3),
        (3, 481),
    ];
    let mut count = 0;
    for (width, height) in sizes {
        let s = size(width, height);
        for padding in [[0, 0, 0], [1, 0, 0], [0, 3, 1], [16, 5, 9]] {
            for quarter in 0..4 {
                for (horizontal, vertical) in [(false, false), (true, false), (false, true), (true, true)] {
                    let picture = random_picture(s, padding, if quarter == 1 { 7 } else { 0 }, &mut state);
                    let frame = frame(s, &picture);
                    let (turned, mut expected) = old_rgba(s, &picture, quarter, horizontal, vertical);
                    let context = (s, padding, quarter, horizontal, vertical);
                    let rgba = paint(&frame, s, quarter, horizontal, vertical, Order::Rgba, turned);
                    equal_bytes(&rgba, &expected, context);
                    for pixel in expected.chunks_exact_mut(4) {
                        pixel.swap(0, 2);
                    }
                    let bgra = paint(&frame, s, quarter, horizontal, vertical, Order::Bgra, turned);
                    equal_bytes(&bgra, &expected, context);
                    count += 1;
                }
            }
        }
    }
    assert_eq!(count, 1024);
}

fn boxed(plane: &(Vec<u8>, usize), from: Size, to: Size) -> (Vec<u8>, usize) {
    let mut reduced = Vec::with_capacity(to.width * to.height);
    for row in 0..to.height {
        for column in 0..to.width {
            let rows = row * from.height / to.height..(row + 1) * from.height / to.height;
            let columns = column * from.width / to.width..(column + 1) * from.width / to.width;
            let n = rows.len() * columns.len();
            let sum: usize =
                rows.flat_map(|r| columns.clone().map(move |c| usize::from(plane.0[r * plane.1 + c]))).sum();
            reduced.push(((sum + n / 2) / n) as u8);
        }
    }
    (reduced, to.width)
}

#[test]
fn reduced_pictures_are_the_box_average_of_the_planes_converted_at_the_new_size() {
    let mut state = 0xC0FFEE;
    let mut count = 0;
    for (width, height) in [(1, 1), (2, 2), (5, 7), (17, 9), (33, 31), (64, 48), (65, 49), (160, 90)] {
        let s = size(width, height);
        let picture = random_picture(s, [3, 1, 2], 0, &mut state);
        let frame = frame(s, &picture);
        let targets = [
            (1, 1),
            (1, height),
            (width, 1),
            (width - width / 3, height - height / 4),
            ((width / 2).max(1), (height / 2).max(1)),
            (width, height),
            ((width - 1).max(1), height),
        ];
        for (w, h) in targets {
            let target = size(w, h);
            let from = planes(s);
            let to = planes(target);
            let reduced = std::array::from_fn(|i| boxed(&picture[i], from[i], to[i]));
            let (turned, expected) = old_rgba(target, &reduced, 0, false, false);
            let actual = paint(&frame, target, 0, false, false, Order::Rgba, turned);
            equal_bytes(&actual, &expected, (s, target));
            count += 1;
        }
    }
    assert_eq!(count, 56);
}
