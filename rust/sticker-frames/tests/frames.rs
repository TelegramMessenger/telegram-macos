use telegram_sticker_frames::{FORMAT, Frame, Reuse, decode, decode_stream, encode, encode_stream};

fn bytes(pixels: &[u32]) -> Vec<u8> {
    pixels.iter().flat_map(|pixel| pixel.to_le_bytes()).collect()
}

fn decoded(stored: &[u8], size: usize) -> Option<Vec<u8>> {
    let mut frame = vec![7; size];
    decode(stored, &mut frame).then_some(frame)
}

fn round_trip(frame: &[u8]) {
    let stored = encode(frame, frame.len()).expect("a stored frame");
    assert!(stored.len() <= frame.len());
    assert_eq!(decoded(&stored, frame.len()).as_deref(), Some(frame));
}

fn picture(width: usize, height: usize) -> Vec<u8> {
    let row = (width * 4 + 63) & !63;
    let mut frame = vec![0; row * height];
    for y in 0..height {
        for x in 0..width {
            let (dx, dy) = (x as i64 - width as i64 / 2, y as i64 - height as i64 / 2);
            let alpha = (((width * width / 5) as i64 - dx * dx - dy * dy) * 4).clamp(0, 255) as usize;
            let color = if y < height / 3 { [40, 200, 90] } else { [(x * 3) & 255, (y * 5) & 255, (x ^ y) & 63] };
            for (channel, value) in color.iter().enumerate() {
                frame[y * row + x * 4 + channel] = ((value * alpha + 127) / 255) as u8;
            }
            frame[y * row + x * 4 + 3] = alpha as u8;
        }
    }
    frame
}

fn noise(count: usize) -> Vec<u8> {
    let mut state = 12345u32;
    (0..count)
        .map(|_| {
            state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (state >> 24) as u8
        })
        .collect()
}

#[test]
fn pixel_stream_rejects_an_incomplete_pixel_and_round_trips_a_frame() {
    assert!(encode_stream(&[1, 2, 3]).is_none());
    let frame = [0; 256];
    let stream = encode_stream(&frame).expect("a pixel stream");
    let mut pixels = [1; 256];
    assert!(decode_stream(&stream, &mut pixels));
    assert_eq!(pixels, frame);
}

#[test]
fn pictures_keep_their_pixels_and_the_size_that_swift_stores() {
    assert_eq!(FORMAT, "pixels");
    for (width, height) in [(1, 1), (16, 4), (37, 23), (64, 64)] {
        round_trip(&picture(width, height));
    }
    round_trip(&picture(100, 100));
    assert_eq!(encode(&picture(100, 100), 41600).map(|stored| stored.len()), Some(11714));
    round_trip(&[0; 4096]);
    round_trip(&[255; 4096]);
    let source = picture(64, 64);
    for count in 1..=70 {
        round_trip(&source[5160..5160 + count * 4]);
        round_trip(&vec![0; count * 4]);
    }
}

#[test]
fn frames_that_do_not_shrink_or_have_partial_pixels_are_stored_raw() {
    for count in [2, 4, 4095, 4096] {
        let frame = noise(count);
        assert_eq!(encode(&frame, count).as_ref(), Some(&frame));
        assert_eq!(decoded(&frame, count), Some(frame));
    }
}

#[test]
fn only_the_frame_is_stored_and_short_frames_are_refused() {
    let frame = picture(16, 4);
    let longer = [&frame[..], &noise(64)].concat();
    assert_eq!(encode(&longer, frame.len()), encode(&frame, frame.len()));
    for size in [0, 1, frame.len() + 1] {
        assert_eq!(encode(&frame, size), None);
    }
}

#[test]
fn wrong_sizes_and_every_cut_are_refused() {
    let frame = picture(37, 23);
    let stored = encode(&frame, frame.len()).expect("a stored frame");
    for count in 0..stored.len() {
        assert_eq!(decoded(&stored[..count], frame.len()), None);
        if count < stored.len() - 3 {
            assert_eq!(decoded(&[&stored[..count], &[0; 3]].concat(), frame.len()), None);
        }
    }
    assert_eq!(decoded(&[&stored[..], &[0]].concat(), frame.len()), None);
    for size in [0, 1, 4, frame.len() - 4, frame.len() - 1, frame.len() + 4] {
        assert_eq!(decoded(&stored, size), None);
    }
    assert_eq!(decoded(&vec![0; frame.len() + 1], frame.len()), None);
}

const COLORS: [u32; 9] = {
    let mut colors = [0; 9];
    let mut index = 0;
    while index < 9 {
        colors[index] = 0x8000_0000 | ((index as u32 + 1) * 0x0013_5721);
        index += 1;
    }
    colors
};

fn stream(tail: &[u8], padding: [u8; 3]) -> Vec<u8> {
    let literals = [&[0x30 | tail[0], 5, 255][..], &bytes(&COLORS[1..5]), &[255], &bytes(&COLORS[5..])].concat();
    [&bytes(&COLORS[..1])[..], &literals, &tail[1..], &padding].concat()
}

fn pixels(stream: &[u8], count: usize) -> Option<Vec<u8>> {
    let mut size = count * 4;
    let mut stream = stream.to_vec();
    if stream.len() >= size {
        let blanks = stream.len() / 4 + 16;
        let end = stream.len() - 3;
        stream.splice(end..end, blank(blanks));
        size += blanks * 4;
    }
    decoded(&stream, size).map(|mut frame| {
        frame.truncate(count * 4);
        frame
    })
}

fn blank(count: usize) -> Vec<u8> {
    let mut token = vec![0x8F, 0];
    let mut rest = count - 16;
    while rest >= 255 {
        token.push(255);
        rest -= 255;
    }
    token.push(rest as u8);
    token
}

#[test]
fn copies_and_runs_match_a_pixel_by_pixel_model_at_every_ending() {
    for distance in 1..=9 {
        for length in 1..=70 {
            for rest in [0, 1, 7, 8, 9] {
                let mut expected = COLORS.to_vec();
                for _ in 0..length {
                    expected.push(expected[expected.len() - distance]);
                }
                expected.resize(expected.len() + rest, 0);
                let mut tail = vec![0xC0 | (length - 1).min(15) as u8, distance as u8, 0];
                if length > 15 {
                    tail.push(length as u8 - 16);
                }
                if rest > 0 {
                    tail.extend([0x80 | (rest as u8 - 1), 0]);
                }
                let stored = stream(&tail, [0; 3]);
                if stored.len() < expected.len() * 4 {
                    assert_eq!(
                        decoded(&stored, expected.len() * 4),
                        Some(bytes(&expected)),
                        "{distance} {length} {rest}"
                    );
                } else {
                    assert_eq!(pixels(&stored, expected.len()), Some(bytes(&expected)), "{distance} {length} {rest}");
                }
            }
        }
    }
}

#[test]
fn a_frame_is_packed_only_if_that_saves_a_byte() {
    let mut colors = COLORS;
    let packed = encode(&bytes(&colors), 36).expect("a stored frame");
    assert_eq!(packed.len(), 35);
    assert_eq!(decoded(&packed, 36), Some(bytes(&colors)));
    for low in [0x01, 0x0F, 0x40, 0x80, 0xC0] {
        let mut changed = packed.clone();
        changed[4] |= low;
        assert_eq!(decoded(&changed, 36), None, "copy after the last pixel");
    }
    colors[8] ^= 0x0100_0000;
    assert_eq!(encode(&bytes(&colors), 36), Some(bytes(&colors)));
}

#[test]
fn literal_counts_around_the_length_byte_survive() {
    let frame: Vec<u8> = noise(780).chunks(3).flat_map(|color| [color[0], color[1], color[2], 128]).collect();
    for (literals, length) in [(3, [0x30, 0]), (257, [0x30, 254]), (258, [0x30, 255]), (259, [0x30, 255])] {
        let frame = &frame[..literals * 4 + 4];
        let stored = encode(frame, frame.len()).expect("a stored frame");
        if literals > 3 {
            assert_eq!(stored[4..6], length);
            assert_eq!(stored.len(), literals * 3 + literals.div_ceil(4) + 9 + literals / 258);
        }
        assert_eq!(decoded(&stored, frame.len()).as_deref(), Some(frame));
    }
}

#[test]
fn malformed_tokens_are_refused() {
    let tail = |tail: &[u8]| pixels(&stream(tail, [0; 3]), 64);
    assert!(tail(&[0x80, 130, 0x8F, 0, 38]).is_some());
    assert!(tail(&[0x80, 127, 0x8F, 0, 38]).is_none(), "relative distance zero");
    assert!(tail(&[0x80, 1, 0x8F, 0, 38]).is_none(), "negative distance");
    assert!(tail(&[0xC0, 0, 0, 0x8F, 0, 38]).is_none(), "distance zero");
    assert!(tail(&[0xC0, 10, 0, 0x8F, 0, 38]).is_none(), "distance before the frame");
    assert!(tail(&[0x8F, 0, 40]).is_none(), "run after the end");
    assert!(tail(&[0x8F, 0, 38]).is_none(), "run before the end");
    assert!(tail(&[0x8F, 0, 39]).is_some());
    assert!(tail(&[0x8F, 0, 39, 0]).is_none(), "trailing byte");
    assert!(tail(&[0x8F]).is_none(), "missing distance");
    assert!(pixels(&stream(&[0x8F, 0, 39], [0, 1, 0]), 64).is_none(), "padding");
    let endless = [&[0x0F][..], &[255; 4000]].concat();
    assert!(decoded(&stream(&endless, [0; 3]), 2048 * 4).is_none(), "endless length");
    let endless = [&[1, 0, 0, 0, 0x30][..], &[255; 4000], &[0; 3]].concat();
    assert!(decoded(&endless, 2048 * 4).is_none(), "endless literal count");
}

#[test]
fn an_equal_frame_is_reused_only_after_the_frame_that_was_read_last() {
    let mut reuse = Reuse::new(true);
    let mut read =
        |frame, previous, stored: &[u8]| reuse.read(frame, previous, Some(stored), |stored| Some(stored.to_vec()));
    let decoded = |stored: &[u8]| Some(Frame::Decoded(stored.to_vec()));
    assert_eq!(read(3, None, &[1, 2]), decoded(&[1, 2]));
    assert_eq!(read(8, Some(3), &[1, 2]), Some(Frame::SameAsPrevious));
    assert_eq!(read(1, Some(8), &[1, 2]), Some(Frame::SameAsPrevious));
    assert_eq!(read(2, Some(8), &[1, 2]), decoded(&[1, 2]));
    assert_eq!(read(3, None, &[1, 2]), decoded(&[1, 2]));
    assert_eq!(read(4, Some(3), &[1, 3]), decoded(&[1, 3]));
    assert_eq!(read(5, Some(4), &[1]), decoded(&[1]));
    assert_eq!(read(6, Some(5), &[1, 3]), decoded(&[1, 3]));
}

#[test]
fn missing_and_undecodable_frames_end_the_reuse() {
    let mut reuse = Reuse::new(true);
    let decoded = Some(Frame::Decoded(8));
    assert_eq!(reuse.read(1, None, Some(&[1]), |_| Some(8)), decoded);
    assert_eq!(reuse.read(2, Some(1), None, |_| Some(8)), None);
    assert_eq!(reuse.read(3, Some(1), Some(&[1]), |_| Some(8)), decoded);
    assert_eq!(reuse.read(4, Some(3), Some(&[2]), |_| None::<i32>), None);
    assert_eq!(reuse.read(5, Some(3), Some(&[1]), |_| Some(8)), decoded);
    let mut disabled = Reuse::new(false);
    for frame in 1..=3 {
        assert_eq!(disabled.read(frame, Some(frame - 1), Some(&[1]), |_| Some(8)), decoded);
    }
}
