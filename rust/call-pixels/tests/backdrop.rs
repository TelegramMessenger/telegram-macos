use telegram_call_pixels::{Backdrop, Frame, Order, Plane, Size, Turn};

const BYTES: usize = Backdrop::SIDE * Backdrop::SIDE * 4;

fn hash(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |h, &b| (h ^ u64::from(b)).wrapping_mul(0x100_0000_01b3))
}

#[test]
fn the_backdrop_of_a_flat_frame_is_flat_and_small() {
    let size = Size { width: 640, height: 360 };
    let y = vec![235; 640 * 360];
    let u = vec![128; 320 * 180];
    let v = vec![128; 320 * 180];
    let frame = Frame::new(
        size,
        Plane { bytes: &y, stride: 640 },
        Plane { bytes: &u, stride: 320 },
        Plane { bytes: &v, stride: 320 },
    )
    .expect("a frame");
    let mut backdrop = Backdrop::default();
    let mut pixels = vec![0; BYTES];
    assert!(backdrop.frame(&frame, &mut pixels));
    assert_eq!(&pixels[..4], &[120, 120, 120, 255]);
    assert_eq!(&pixels[BYTES - 4..], &[120, 120, 120, 255]);
    let mut full = vec![0; size.bytes()];
    assert!(frame.paint(size, Turn::new(0.0, false, false).expect("a turn"), Order::Bgra, &mut full));
    let mut from_bitmap = vec![0; BYTES];
    assert!(backdrop.bitmap(size, &full, &mut from_bitmap));
    assert_eq!(from_bitmap, pixels);
}

#[test]
fn the_two_backdrops_match_swift() {
    let thread = std::thread::Builder::new();
    let thread = if cfg!(debug_assertions) { thread } else { thread.stack_size(64 * 1024) };
    thread.spawn(check_backdrops).unwrap().join().unwrap();
}

fn check_backdrops() {
    let mut backdrop = Backdrop::default();
    let mut output = vec![0; BYTES];
    for line in include_str!("backdrops.txt").lines() {
        let mut fields = line.split_whitespace();
        let [seed, width, height] = std::array::from_fn(|_| fields.next().unwrap().parse::<usize>().unwrap());
        let size = Size { width, height };
        let mut state = (seed as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1;
        let mut bytes = |count: usize| -> Vec<u8> {
            (0..count)
                .map(|_| {
                    state ^= state << 13;
                    state ^= state >> 7;
                    state ^= state << 17;
                    let b = (state >> 24) as u8;
                    if seed % 4 == 0 { 255 * (b >> 7) } else { b }
                })
                .collect()
        };
        let mut expected = || u64::from_str_radix(fields.next().unwrap(), 16).unwrap();
        assert!(backdrop.bitmap(size, &bytes(size.bytes()), &mut output));
        assert_eq!(hash(&output), expected(), "bitmap {line}");
        let stride = width.div_ceil(2) + 3;
        let count = stride * height.div_ceil(2);
        let (y, u, v) = (bytes((width + 5) * height), bytes(count), bytes(count));
        let plane = |bytes| Plane { bytes, stride };
        let frame = Frame::new(size, Plane { bytes: &y, stride: width + 5 }, plane(&u), plane(&v)).unwrap();
        assert!(backdrop.frame(&frame, &mut output));
        assert_eq!(hash(&output), expected(), "frame {line}");
    }
}

#[test]
fn bad_sizes_do_not_write_a_backdrop() {
    let mut backdrop = Backdrop::default();
    let mut output = vec![7; BYTES + 1];
    let size = Size { width: 1, height: 1 };
    let plane = Plane { bytes: &[0], stride: 1 };
    let frame = Frame::new(size, plane, plane, plane).unwrap();
    for length in [0, BYTES - 1, BYTES + 1] {
        assert!(!backdrop.bitmap(size, &[0; 4], &mut output[..length]));
        assert!(!backdrop.frame(&frame, &mut output[..length]));
    }
    for length in [0, 3, 5] {
        assert!(!backdrop.bitmap(size, &[0; 5][..length], &mut output[..BYTES]));
    }
    for width in [0, (1 << 24) + 1, usize::MAX] {
        assert!(!backdrop.bitmap(Size { width, height: 1 }, &[], &mut output[..BYTES]));
    }
    assert!(output.iter().all(|&b| b == 7));
}
