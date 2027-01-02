#![forbid(unsafe_code)]

use telegram_lottie_request::row::answer;
use telegram_lottie_request::*;

const AUTOMATIC: u8 = 3;

fn run(operation: u8, message: &[u8]) -> Option<Vec<u8>> {
    answer(operation, message, AUTOMATIC)
}

fn counted(bytes: &[u8]) -> Vec<u8> {
    [&(bytes.len() as u32).to_be_bytes()[..], bytes].concat()
}

fn request(operation: u8, size: usize, head: &[u8]) -> Option<Vec<u8>> {
    run(32, &[&[operation][..], &(size as i64).to_be_bytes(), &counted(head)].concat())
}

fn body(operation: u8, body: &[u8]) -> Option<Vec<u8>> {
    request(operation, body.len(), body)
}

fn open(options: usize, animation: usize, size: usize) -> Option<Vec<u8>> {
    request(1, size, &[(options as u32).to_be_bytes(), (animation as u32).to_be_bytes()].concat())
}

fn reply(operation: u8, size: usize, frame_bytes: usize, tail: &[u8]) -> Option<Vec<u8>> {
    run(
        33,
        &[&[operation][..], &(size as i64).to_be_bytes(), &(frame_bytes as i64).to_be_bytes(), &counted(tail)].concat(),
    )
}

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|value| value.to_le_bytes()).collect()
}

fn ints(values: &[i32]) -> Vec<u8> {
    values.iter().flat_map(|value| value.to_be_bytes()).collect()
}

fn render(colors: &[(&[u8], [f64; 3])], batch: [i32; 6]) -> Vec<u8> {
    let mut out = [&7_i64.to_be_bytes()[..], &ints(&batch), &(colors.len() as u32).to_be_bytes()].concat();
    for (path, channels) in colors {
        out.extend(counted(path));
        channels.iter().for_each(|value| out.extend(value.to_be_bytes()));
    }
    out
}

const BATCH: [i32; 6] = [2, 2, 1, 3, 2, 16];

#[test]
fn open_rows_follow_the_two_lengths_without_the_animation() {
    let size = |options: usize, animation: usize| 8 + options + animation;
    assert_eq!(open(2, 3, size(2, 3)), Some(words(&[2, 3])));
    for (options, animation, fits) in [
        (0, 1, true),
        (MAXIMUM_OPTIONS_SIZE, MAXIMUM_JSON_SIZE, true),
        (MAXIMUM_OPTIONS_SIZE + 1, 1, false),
        (0, MAXIMUM_JSON_SIZE + 1, false),
        (0, 0, false),
    ] {
        assert_eq!(open(options, animation, size(options, animation)).is_some(), fits, "{options} {animation}");
        assert_eq!(open(options, animation, size(options, animation) + 1), None);
        assert_eq!(open(options, animation, size(options, animation) - 1), None);
    }
    assert_eq!(request(1, 10, &[0; 7]), None);
    assert_eq!(request(1, 10, &[0, 0, 0, 1, 0, 0, 0, 1, 0]), None);
}

#[test]
fn request_rows_hold_numbers_and_places_of_their_own_body() {
    let path = "\u{feff}a".as_bytes();
    let message = render(&[(path, [-1.0, 0.5, 7.0])], BATCH);
    let mut expected = words(&[7, 0, 2, 2, 1, 3, 2, 16, 1, 40, 4]);
    [0.0_f64, 0.5, 1.0].iter().for_each(|value| expected.extend(value.to_bits().to_le_bytes()));
    assert_eq!(body(3, &message), Some(expected));
    assert_eq!(body(4, &7_i64.to_be_bytes()), Some(words(&[7, 0])));
    assert_eq!(body(9, &counted(b"{}")), Some(words(&[4, 2])));
    assert_eq!(body(7, &[]), Some(Vec::new()));
    assert_eq!(body(8, &[]), Some(Vec::new()));
    for (operation, message) in [(3, message.clone()), (4, 7_i64.to_be_bytes().to_vec()), (9, counted(b"{}"))] {
        for cut in 0..message.len() {
            assert_eq!(body(operation, &message[..cut]), None, "{operation} {cut}");
        }
        assert_eq!(body(operation, &[&message[..], &[0]].concat()), None);
        assert_eq!(request(operation, message.len() + 1, &message), None);
    }
    for operation in [0, 2, 5, 6, 10, 255] {
        assert_eq!(body(operation, &[]), None, "{operation}");
    }
}

#[test]
fn request_rows_keep_every_limit_at_its_value_and_one_past() {
    let path = vec![b'a'; MAXIMUM_KEY_PATH_LENGTH + 1];
    let full = [(&path[..MAXIMUM_KEY_PATH_LENGTH], [0.0; 3])].repeat(MAXIMUM_COLORS);
    assert!(body(3, &render(&full, BATCH)).is_some());
    let over = [(&path[..1], [0.0; 3])].repeat(MAXIMUM_COLORS + 1);
    assert_eq!(body(3, &render(&over, BATCH)), None);
    for refused in [&path[..], &path[..0], &[0xff]] {
        assert_eq!(body(3, &render(&[(refused, [0.0; 3])], BATCH)), None);
    }
    for value in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
        assert_eq!(body(3, &render(&[(b"a", [0.0, value, 0.0])], BATCH)), None);
    }
    assert!(body(9, &counted(&[1; MAXIMUM_PROBE])).is_some());
    assert_eq!(body(9, &counted(&[1; MAXIMUM_PROBE + 1])), None);
    assert_eq!(body(9, &counted(&[])), None);
    assert_eq!(body(4, &0_i64.to_be_bytes()), None);
    assert!(body(3, &render(&[], [0, 1, 1, 4096, 4095, 16384])).is_some());
    assert_eq!(body(3, &render(&[], [0, 1, 1, 4096, 4096, 16384])), None);
}

#[test]
fn reply_rows_need_only_the_size_and_the_tail() {
    let opened = OpenReply { id: 5, start: 0, end: 2, fps: 30, width: 64, height: 32 }.encode().unwrap();
    assert_eq!(reply(1, 28, 0, &opened), Some(words(&[5, 0, 0, 2, 30, 64, 32])));
    assert_eq!(reply(1, 29, 0, &opened), None);
    assert_eq!(reply(1, 27, 0, &opened[1..]), None);
    assert_eq!(reply(1, 28, 0, &[0; 28]), None);
    let timing = |nanoseconds: u64| nanoseconds.to_be_bytes();
    assert_eq!(
        reply(3, 72, 64, &[[0; 20].as_slice(), &timing(1_500_000_000)].concat()),
        Some(1.5_f64.to_bits().to_le_bytes().to_vec())
    );
    assert!(reply(3, 8, 0, &timing(16_000_000_000)).is_some());
    assert_eq!(reply(3, 8, 0, &timing(16_000_000_001)), None);
    assert_eq!(reply(3, 9, 0, &[0; 9]), None);
    assert_eq!(reply(3, 7, 0, &[0; 7]), None);
    assert_eq!(reply(3, 72, 64, &[0; 8]), None);
    for operation in [4, 7] {
        assert_eq!(reply(operation, 0, 0, &[]), Some(Vec::new()));
        assert_eq!(reply(operation, 1, 0, &[0]), None);
    }
    assert_eq!(reply(9, 1, 0, &[AUTOMATIC - 1]), Some(Vec::new()));
    assert_eq!(reply(9, 1, 0, &[AUTOMATIC]), None);
    assert_eq!(reply(9, 2, 0, &[0, 0]), None);
    assert_eq!(reply(8, 100, 0, &[0; 28]), Some(Vec::new()));
    assert_eq!(reply(2, 0, 0, &[]), None);
}

#[test]
fn timing_at_the_published_limits() {
    for (start, end, fps, valid) in [
        (0, 30, 1, true),
        (0, 30, 240, true),
        (0, 30, 0, false),
        (0, 30, 241, false),
        (0, 30, -30, false),
        (5, 5, 30, true),
        (0, 100_000, 30, true),
        (0, 100_001, 30, false),
        (100_000, 100_000, 30, true),
        (10, 9, 30, false),
        (-1, 30, 30, false),
        (i32::MIN, i32::MAX, i32::MAX, false),
    ] {
        assert_eq!(is_valid_timing(start, end, fps), valid, "{start} {end} {fps}");
    }
}

#[test]
fn render_rows_refuse_oversized_replies_and_invalid_fields() {
    let message = |colors: &[(&[u8], [f64; 3])], batch| {
        let mut bytes = render(colors, batch);
        bytes[..8].copy_from_slice(&1_i64.to_be_bytes());
        bytes
    };
    let large = FrameBatch::new(0, 1, 1, 4096, 4097, 16384).unwrap();
    assert_eq!(body(3, &message(&[], large.fields())), None);
    let mut invalid = message(&[], BATCH);
    invalid[..8].fill(0);
    assert_eq!(body(3, &invalid), None);
    let color = ("звезда.**".as_bytes(), [0.1, 0.2, 1.]);
    assert_eq!(body(3, &message(&vec![color; MAXIMUM_COLORS + 1], BATCH)), None);
    let colored = message(&[(b"*", [0.; 3])], BATCH);
    assert!(body(3, &colored).is_some());
    for (index, value) in [(40, 255), (39, 0), (41, 0x7f), (35, 2)] {
        let mut bytes = colored.clone();
        bytes[index] = value;
        if index == 41 {
            bytes[42] = 0xff;
        }
        assert_eq!(body(3, &bytes), None, "{index}");
    }
    let mut bytes = message(&[], BATCH);
    bytes[15] = 5;
    assert_eq!(body(3, &bytes), None);
}

#[test]
fn request_rows_refuse_cuts_and_extra_bytes() {
    let mut colored = render(&[("звезда.**".as_bytes(), [0.1, 0.2, 1.])], BATCH);
    colored[..8].copy_from_slice(&1_i64.to_be_bytes());
    for (operation, mut bytes) in [(3, colored), (9, counted(&[1])), (4, 1_i64.to_be_bytes().to_vec())] {
        assert!(body(operation, &bytes).is_some());
        for end in 0..bytes.len() {
            assert_eq!(body(operation, &bytes[..end]), None, "{operation} {end}");
        }
        bytes.push(0);
        assert_eq!(body(operation, &bytes), None);
    }
    assert_eq!(body(7, &[0]), None);
    assert_eq!(body(4, &[255; 8]), None);
    assert_eq!(body(9, &counted(&[0; 17])), None);
}
