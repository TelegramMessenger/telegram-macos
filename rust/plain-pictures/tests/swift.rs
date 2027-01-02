use std::sync::atomic::{AtomicUsize, Ordering};
use telegram_plain_pictures::{IsCancelled, NetpbmPicture, RadiancePicture, Size};
use telegram_tiff_pictures::Plan;

fn previous_swift_resize(input: &[u8], from: Size, output: &mut [u8], to: Size) -> bool {
    let pixels = Plan::rows(from, to).render(
        || (),
        |_, part| {
            part.start_band(part.rows());
            for y in part.rows() {
                let at = y * from.width * 4;
                part.paint(0..from.width, y, |row| row.copy_from_slice(&input[at..at + row.len()]));
            }
            part.finish_band();
            Some(())
        },
    );
    output.copy_from_slice(&pixels.unwrap());
    true
}

const RECORDED: &[u8] = include_bytes!("swift.bin");
const RADIANCE: &[u8] = b"#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n";
const MOST_OUTPUT_SIDE: usize = 8192;

#[test]
fn radiance_header_values_outside_ascii_do_not_hide_the_image() {
    let picture = |value: &[u8]| {
        let size = b"\nFORMAT=32-bit_rle_rgbe\n\n-Y 1 +X 2\n\x80\0\0\x81\0\x80\0\x81";
        [b"#?RADIANCE\n", value, size].concat()
    };
    let size = Size { width: 2, height: 1 };
    for value in ["CREATOR=Ana".as_bytes(), "CREATOR=Zoé".as_bytes(), b"CREATOR=Zo\xe9"] {
        let bytes = picture(value);
        let picture = RadiancePicture::new(&bytes).unwrap_or_else(|| panic!("{value:?}"));
        let pixels = picture.premultiplied_bgra(size, &|| false, &previous_swift_resize).expect("pixels");
        assert_eq!(pixels, [0, 0, 255, 255, 0, 255, 0, 255], "{value:?}");
    }
    for value in ["EXPOSURE=1é".as_bytes(), b"EXPOSURE=1\xe9", "FORMAT=32-bit_rle_rgbeé".as_bytes()] {
        assert!(RadiancePicture::new(&picture(value)).is_none(), "{value:?}");
    }
}

#[test]
fn radiance_header_values_can_stand_between_spaces() {
    let draw = |lines: &str| {
        let bytes = [b"#?RADIANCE\n", lines.as_bytes(), b"\n\n-Y 1 +X 2\n\x80\0\0\x80\0\x80\0\x80"].concat();
        let picture = RadiancePicture::new(&bytes)?;
        picture.premultiplied_bgra(Size { width: 2, height: 1 }, &|| false, &previous_swift_resize)
    };
    for (lines, level) in [
        ("FORMAT=32-bit_rle_rgbe\nEXPOSURE=          1.0000000000000", 188),
        ("EXPOSURE=          2.0000000000000\nFORMAT=32-bit_rle_rgbe", 137),
        ("EXPOSURE=\t2 \r\nFORMAT= 32-bit_rle_rgbe \r", 137),
    ] {
        assert_eq!(draw(lines).as_deref(), Some(&[0, 0, level, 255, 0, level, 0, 255][..]), "{lines:?}");
    }
    for value in ["EXPOSURE=          ", "EXPOSURE=1 0", "FORMAT= 32-bit_rle_xyze"] {
        assert!(draw(&format!("FORMAT=32-bit_rle_rgbe\n{value}")).is_none(), "{value:?}");
    }
}

#[test]
fn radiance_comments_do_not_hide_the_image() {
    let ascii = include_bytes!("radiance-ascii.hdr").as_slice();
    let unicode = include_bytes!("radiance-unicode.hdr").as_slice();
    let size = Size { width: 2, height: 3 };
    let expected = [
        [0, 0, 255, 255],
        [0, 255, 0, 255],
        [255, 255, 255, 255],
        [255, 0, 255, 255],
        [255, 0, 0, 255],
        [0, 188, 255, 255],
    ];
    for (comment, bytes) in [("ASCII", ascii), ("Unicode", unicode)] {
        let picture = RadiancePicture::new(bytes).unwrap_or_else(|| panic!("{comment} comment"));
        assert_eq!((picture.width, picture.height), (size.width, size.height), "{comment} comment");
        let pixels = picture.premultiplied_bgra(size, &|| false, &previous_swift_resize).expect("pixels");
        assert_eq!(pixels.as_chunks::<4>().0, expected, "{comment} comment");
    }

    let mut unsupported = unicode.to_vec();
    let format = unsupported.windows(4).position(|bytes| bytes == b"rgbe").unwrap();
    unsupported[format..format + 4].copy_from_slice(b"xyze");
    assert!(RadiancePicture::new(&unsupported).is_none());
}

enum Picture<'a> {
    Netpbm(NetpbmPicture<'a>),
    Radiance(RadiancePicture<'a>),
}

impl<'a> Picture<'a> {
    fn new(bytes: &'a [u8]) -> Option<Self> {
        if RadiancePicture::matches(bytes) {
            RadiancePicture::new(bytes).map(Self::Radiance)
        } else {
            NetpbmPicture::new(bytes).map(Self::Netpbm)
        }
    }

    fn size(&self) -> Size {
        match self {
            Self::Netpbm(picture) => Size { width: picture.width, height: picture.height },
            Self::Radiance(picture) => Size { width: picture.width, height: picture.height },
        }
    }

    fn needed_bytes(&self, target: Size) -> usize {
        match self {
            Self::Netpbm(picture) => picture.needed_bytes(target),
            Self::Radiance(picture) => picture.needed_bytes(target),
        }
    }

    fn pixels(&self, target: Size, is_cancelled: IsCancelled) -> Option<Vec<u8>> {
        match self {
            Self::Netpbm(picture) => picture.premultiplied_bgra(target, is_cancelled, &previous_swift_resize),
            Self::Radiance(picture) => picture.premultiplied_bgra(target, is_cancelled, &previous_swift_resize),
        }
    }
}

fn hash(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |hash, byte| (hash ^ u64::from(*byte)).wrapping_mul(0x100_0000_01b3))
}

fn take<const COUNT: usize>(bytes: &mut &[u8]) -> [u8; COUNT] {
    let (first, rest) = bytes.split_first_chunk().expect("a whole record");
    *bytes = rest;
    *first
}

fn numbers(values: &[usize]) -> Vec<u8> {
    [1].into_iter().chain(values.iter().flat_map(|value| (*value as u64).to_le_bytes())).collect()
}

fn answer(kind: u8, target: Size, bytes: &[u8]) -> Vec<u8> {
    let is_shown = if kind == b'N' { NetpbmPicture::matches(bytes) } else { RadiancePicture::matches(bytes) };
    if !is_shown {
        return vec![0];
    }
    let Some(picture) = Picture::new(bytes) else {
        return vec![1];
    };
    let Size { width, height } = picture.size();
    let mut answer = vec![2];
    answer.extend(numbers(&[width, height, picture.needed_bytes(target)]));
    match picture.pixels(target, &|| false) {
        Some(pixels) => answer.extend(numbers(&[pixels.len()]).into_iter().chain(pixels)),
        None => answer.push(0),
    }
    answer
}

#[test]
fn recorded_answers_of_swift_except_three_cases_where_the_old_readers_were_wrong() {
    let mut rest = RECORDED;
    let mut different = Vec::new();
    let mut count = 0;
    while !rest.is_empty() {
        let [kind, parts] = take(&mut rest);
        let [width, height] = [(); 2].map(|()| u32::from_le_bytes(take(&mut rest)) as usize);
        let wanted = u64::from_le_bytes(take(&mut rest));
        let mut bytes = Vec::new();
        for _ in 0..parts {
            let [repeats, size] = [(); 2].map(|()| u32::from_le_bytes(take(&mut rest)) as usize);
            let (part, tail) = rest.split_at(size);
            bytes.extend(part.repeat(repeats));
            rest = tail;
        }
        if count == 164 {
            assert_eq!((kind, width, height), (b'N', 1, 1));
            assert_eq!(bytes, b"P6 1 1 255#\n000");
            assert_eq!(wanted, hash(&[1]));
            let picture = NetpbmPicture::new(&bytes).unwrap();
            assert_eq!((picture.width, picture.height), (width, height));
            let pixels = picture.premultiplied_bgra(Size { width, height }, &|| false, &previous_swift_resize).unwrap();
            assert_eq!(pixels, [48, 48, 48, 255]);
        } else if count == 254 || count == 255 {
            assert_eq!((kind, wanted), (b'R', hash(&[1])));
            let pixels = |bytes: &[u8]| Picture::new(bytes)?.pixels(Size { width, height }, &|| false);
            let mut plain = bytes.clone();
            plain.remove(bytes.windows(2).position(|pair| pair == b"= " || pair == b"1 ").unwrap() + 1);
            assert!(plain.starts_with(b"#?RADIANCE\nFORMAT=32-bit_rle_rgbe\nEXPOSURE=1\n"));
            assert_eq!(pixels(&bytes), Some(pixels(&plain).expect("pixels")));
        } else if hash(&answer(kind, Size { width, height }, &bytes)) != wanted {
            different.push(count);
        }
        count += 1;
    }
    assert!(count > 1000 && different.is_empty(), "{count} cases, different: {different:?}");
}

#[test]
fn only_smaller_pictures_of_at_most_8192_a_side_are_drawn() {
    let side = MOST_OUTPUT_SIDE + 1;
    let wide = [format!("P4 {side} 2\n").as_bytes(), &vec![0; side.div_ceil(8) * 2]].concat();
    let high = [RADIANCE, format!("-Y {side} +X 2\n").as_bytes(), &vec![9; side * 8]].concat();
    for (bytes, is_wide) in [(wide, true), (high, false)] {
        let picture = Picture::new(&bytes).expect("a picture");
        let is_drawn = |long, short| {
            let (width, height) = if is_wide { (long, short) } else { (short, long) };
            picture.pixels(Size { width, height }, &|| false).is_some()
        };
        assert!(is_drawn(1, 1) && is_drawn(side - 1, 2));
        assert!(!is_drawn(side, 2) && !is_drawn(1, 3) && !is_drawn(0, 1) && !is_drawn(1, 0));
    }
}

#[test]
fn text_rows_can_start_inside_one_long_line() {
    let (width, height) = (1025, 1024);
    let mut bytes = format!("P3 {width} {height} 255\n").into_bytes();
    for y in 0..height {
        let pixel = format!("{} 1 207 ", y % 256);
        bytes.extend(pixel.as_bytes().repeat(width));
    }
    let paint = |bytes| {
        let picture = Picture::new(bytes)?;
        picture.pixels(picture.size(), &|| false)
    };
    let pixels = paint(&bytes).unwrap();
    for (y, row) in pixels.chunks_exact(width * 4).enumerate() {
        assert!(row.as_chunks::<4>().0.iter().all(|p| *p == [207, 1, y as u8, 255]));
    }
    assert!(paint(&bytes[..bytes.len() - 4]).is_none());
}

#[test]
fn every_check_for_a_stop_ends_the_work() {
    let files = [
        [b"P2 9 40 255\n".as_slice(), &b"7 ".repeat(360)].concat(),
        [b"P6 9 40 255\n".as_slice(), &[7; 1080]].concat(),
        [RADIANCE, b"-Y 40 +X 9\n", &[7; 1440]].concat(),
    ];
    for bytes in files {
        let picture = Picture::new(&bytes).expect("a picture");
        let draw = |stop| {
            let calls = AtomicUsize::new(0);
            let pixels = picture.pixels(picture.size(), &|| calls.fetch_add(1, Ordering::Relaxed) + 1 == stop);
            (pixels.is_some(), calls.into_inner())
        };
        let (is_drawn, checks) = draw(0);
        assert!(is_drawn && checks > 40);
        for stop in 1..=checks {
            assert_eq!(draw(stop), (false, stop));
        }
    }
}

#[test]
fn a_stop_ends_the_work_of_every_thread() {
    let bytes = [b"P5 1300 1700 255\n".as_slice(), &vec![7; 1300 * 1700]].concat();
    let picture = Picture::new(&bytes).expect("a picture");
    for stop in [1, 2, 5, 100, 900, 1600] {
        let calls = AtomicUsize::new(0);
        let pixels = picture.pixels(picture.size(), &|| calls.fetch_add(1, Ordering::Relaxed) + 1 >= stop);
        assert!(pixels.is_none());
        let calls = calls.into_inner();
        assert!(calls < stop + 4, "{calls} checks after a stop at {stop}");
    }
}

#[test]
fn thumbnails_use_the_helpers_filter() {
    let picture = NetpbmPicture::new(b"P6 3 1 255\n\xff\0\0\0\xff\0\0\0\xff").unwrap();
    let one = Size { width: 1, height: 1 };
    assert!(picture.premultiplied_bgra(one, &|| false, &|_, _, _, _| false).is_none());
    let target = Size { width: 2, height: 1 };
    let shrink = |input: &[u8], from: Size, output: &mut [u8], to: Size| {
        assert_eq!((from.width, from.height, to.width, to.height), (3, 1, 2, 1));
        assert_eq!(input, [0, 0, 255, 255, 0, 255, 0, 255, 255, 0, 0, 255]);
        output.copy_from_slice(&[0, 90, 180, 255, 180, 90, 0, 255]);
        true
    };
    assert_eq!(picture.premultiplied_bgra(target, &|| false, &shrink).unwrap(), [0, 90, 180, 255, 180, 90, 0, 255]);
    assert!(picture.premultiplied_bgra(target, &|| false, &|_, _, _, _| false).is_none());
}

#[test]
fn flat_radiance_rows_are_turned_inside_the_output_band() {
    let size = Size { width: 1024, height: 1024 };
    let mut bytes = [RADIANCE, b"+Y 1024 -X 1024\n"].concat();
    for y in 0..size.height {
        for x in 0..size.width {
            bytes.extend_from_slice(&[if x == 0 { 255 } else { 0 }, 0, if y == 0 { 255 } else { 0 }, 130]);
        }
    }
    let picture = RadiancePicture::new(&bytes).unwrap();
    let output = picture.premultiplied_bgra(size, &|| false, &|_, _, _, _| false).unwrap();
    for (i, &pixel) in output.as_chunks::<4>().0.iter().enumerate() {
        let red = if i % size.width == size.width - 1 { 255 } else { 0 };
        let blue = if i / size.width == size.height - 1 { 255 } else { 0 };
        assert_eq!(pixel, [blue, 0, red, 255]);
    }
}

#[test]
fn packed_radiance_bands_keep_row_order_and_reject_bad_packets() {
    let size = Size { width: 1024, height: 1024 };
    let mut bytes = [RADIANCE, b"+Y 1024 -X 1024\n"].concat();
    let mut last = 0;
    for y in 0..size.height {
        last = bytes.len();
        bytes.extend([2, 2, 4, 0]);
        for value in [if y == 0 { 255 } else { 0 }, 0, 0, 130] {
            bytes.extend([255, value].repeat(8));
            bytes.extend([136, value]);
        }
    }
    let draw = |data: &[u8]| {
        let picture = RadiancePicture::new(data)?;
        picture.premultiplied_bgra(size, &|| false, &|_, _, _, _| false)
    };
    let output = draw(&bytes).unwrap();
    let (black, red) = output.split_at(output.len() - size.width * 4);
    assert!(black.as_chunks::<4>().0.iter().all(|p| *p == [0, 0, 0, 255]));
    assert!(red.as_chunks::<4>().0.iter().all(|p| *p == [0, 0, 255, 255]));
    assert!(draw(&bytes[..bytes.len() - 1]).is_none());
    for (offset, bad) in [(3, 1), (4, 0), (20, 137)] {
        let old = std::mem::replace(&mut bytes[last + offset], bad);
        assert!(draw(&bytes).is_none());
        bytes[last + offset] = old;
    }
    bytes.truncate(last);
    bytes.extend([0, 0, 0, 130].repeat(size.width));
    assert_eq!(draw(&bytes).unwrap(), output);
}

#[test]
fn binary_netpbm_comments_end_at_the_raster_separator() {
    let size = Size { width: 1, height: 1 };
    for (bytes, expected) in [
        (&b"P4\n1 1#mask\n\x80"[..], [0, 0, 0, 255]),
        (&b"P5\n1 1\n255#gray\r#"[..], [35, 35, 35, 255]),
        (&b"P6\n1 1\n255#pixel\n\n #"[..], [35, 32, 10, 255]),
        (&b"P5\n1 1\n255\n#"[..], [35, 35, 35, 255]),
    ] {
        let picture = NetpbmPicture::new(bytes).unwrap();
        let pixels = picture.premultiplied_bgra(size, &|| false, &previous_swift_resize).unwrap();
        assert_eq!(pixels, expected);
    }
    let mut overlong = b"P6 1 1 255#".to_vec();
    overlong.resize(65536, b'a');
    overlong.extend_from_slice(b"\n000");
    assert!(NetpbmPicture::new(&overlong).is_none());
    assert!(NetpbmPicture::new(b"P6 1 1 255#\n00").is_none());
}

#[test]
fn full_range_netpbm_rounds_every_level_and_keeps_channel_order() {
    let size = Size { width: 256, height: 256 };
    let mut gray = b"P5 256 256 65535\n".to_vec();
    let mut rgb = b"P6 256 256 65535\n".to_vec();
    let mut expected = Vec::new();
    for sample in 0..=u16::MAX {
        gray.extend(sample.to_be_bytes());
        rgb.extend(sample.to_be_bytes());
        rgb.extend([0, 0, 255, 255]);
        expected.push(((u32::from(sample) * 255 + 32767) / 65535) as u8);
    }
    for (bytes, is_gray) in [(gray, true), (rgb, false)] {
        let picture = NetpbmPicture::new(&bytes).unwrap();
        let pixels = picture.premultiplied_bgra(size, &|| false, &|_, _, _, _| false).unwrap();
        assert_eq!(pixels.len(), expected.len() * 4);
        for (pixel, &v) in pixels.as_chunks::<4>().0.iter().zip(&expected) {
            assert_eq!(*pixel, if is_gray { [v, v, v, 255] } else { [255, 0, v, 255] });
        }
        assert!(NetpbmPicture::new(&bytes[..bytes.len() - 1]).is_none());
    }
}
