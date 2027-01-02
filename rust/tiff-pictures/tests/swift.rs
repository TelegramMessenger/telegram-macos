use std::ops::Range;
use std::sync::atomic::{AtomicUsize, Ordering};
use telegram_tiff_pictures::{Host, PhotoshopPicture, Profile, Size, TiffPicture, WindowsBitmap};

const RECORDED: &[u8] = include_bytes!("swift.bin");
const STORED_BLOCK: usize = 5;
const WANTED: [(usize, usize, u64); 4] = [
    (1300, 1700, 0x7912_4d62_5663_7063),
    (333, 277, 0x94a5_2b1b_32ce_02ac),
    (1299, 900, 0x9e22_1dde_1c6c_a5b9),
    (1700, 1700, 0xe393_0a68_8131_f94c),
];

struct Fake {
    calls: AtomicUsize,
    stops: Range<usize>,
}

impl Fake {
    fn new(stops: Range<usize>) -> Self {
        Self { calls: AtomicUsize::new(0), stops }
    }
}

impl Host for Fake {
    fn is_cancelled(&self) -> bool {
        self.stops.contains(&(self.calls.fetch_add(1, Ordering::Relaxed) + 1))
    }

    fn decoded_jpeg(&self, picture: &[u8], width: usize, height: usize) -> Option<Vec<u8>> {
        let mut state = hash(picture);
        if state.is_multiple_of(11) {
            return None;
        }
        let whole = width * height * 4;
        let count = if state.is_multiple_of(5) { (state >> 8) as usize % (whole + 9) } else { whole };
        Some((0..count).map(|_| random(&mut state) as u8).collect())
    }

    fn inflated_start(&self, bytes: &[u8], limit: usize) -> Vec<u8> {
        let mut output = Vec::new();
        let mut rest = bytes;
        while let Some(([kind, low, high, _, _], tail)) = rest.split_first_chunk::<STORED_BLOCK>()
            && kind >> 1 == 0
        {
            let count = usize::from(u16::from_le_bytes([*low, *high]));
            let Some((block, tail)) = tail.split_at_checked(count).filter(|_| output.len() + count <= limit) else {
                break;
            };
            output.extend_from_slice(block);
            rest = tail;
            if kind & 1 == 1 {
                break;
            }
        }
        output
    }

    fn inflated_zlib(&self, bytes: &[u8], size: usize) -> Option<Vec<u8>> {
        let output = self.inflated_start(&bytes[2..], size);
        let (a, b) = output.iter().fold((1, 0), |(a, b), byte| {
            let a = (a + u32::from(*byte)) % 65521;
            (a, (a + b) % 65521)
        });
        let check = bytes.get(2 + output.len() + STORED_BLOCK..)?;
        (output.len() == size && check == (b << 16 | a).to_be_bytes()).then_some(output)
    }
}

fn hash(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |hash, byte| (hash ^ u64::from(*byte)).wrapping_mul(0x100_0000_01b3))
}

fn random(state: &mut u64) -> usize {
    *state = state.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
    (*state >> 33) as usize
}

fn take<const COUNT: usize>(bytes: &mut &[u8]) -> [u8; COUNT] {
    let (first, rest) = bytes.split_first_chunk().expect("a whole record");
    *bytes = rest;
    *first
}

fn numbers(values: &[usize]) -> Vec<u8> {
    [1].into_iter().chain(values.iter().flat_map(|value| (*value as u64).to_le_bytes())).collect()
}

fn pixels(pixels: Option<Vec<u8>>) -> Vec<u8> {
    match pixels {
        Some(pixels) => numbers(&[pixels.len()]).into_iter().chain(pixels).collect(),
        None => vec![0],
    }
}

struct Case<'a> {
    kind: u8,
    page: i32,
    target: Size,
    is_turned: bool,
    bytes: &'a [u8],
}

impl Case<'_> {
    fn answer(&self) -> Option<Vec<u8>> {
        let host = Fake::new(0..0);
        let size = |width, height| {
            let side = |wanted, whole| if wanted == 0 { whole } else { wanted };
            Size { width: side(self.target.width, width), height: side(self.target.height, height) }
        };
        match self.kind {
            b'T' => {
                let picture = TiffPicture::new(self.bytes, usize::try_from(self.page).ok()?)?;
                let mut answer = numbers(&[
                    picture.width,
                    picture.height,
                    picture.orientation,
                    picture.page_count,
                    usize::from(picture.has_alpha),
                    picture.buffer_bytes(),
                ]);
                match picture.corrected_size() {
                    Some((width, height)) => {
                        answer.extend(numbers(&[width.to_bits() as usize, height.to_bits() as usize]))
                    }
                    None => answer.push(0),
                }
                let size = size(picture.width, picture.height);
                answer.extend(pixels(picture.premultiplied_bgra(size, self.is_turned, &host)));
                Some(answer)
            }
            b'P' => {
                let picture = PhotoshopPicture::new(self.bytes)?;
                let mut answer = numbers(&[
                    picture.width,
                    picture.height,
                    picture.orientation,
                    usize::from(picture.has_alpha),
                    picture.buffer_bytes(),
                ]);
                answer.push(0);
                let size = size(picture.width, picture.height);
                answer.extend(pixels(picture.premultiplied_bgra(size, self.is_turned, &host)));
                Some(answer)
            }
            b'B' => {
                let picture = WindowsBitmap::new(self.bytes)?;
                let mut answer =
                    numbers(&[picture.width, picture.height, usize::from(picture.has_alpha), picture.buffer_bytes()]);
                let drawn = picture.premultiplied_bgra(size(picture.width, picture.height), &host);
                let is_opaque = drawn.as_ref().map(|(_, is_opaque)| u8::from(*is_opaque));
                answer.extend(pixels(drawn.map(|(pixels, _)| pixels)));
                answer.extend(is_opaque);
                Some(answer)
            }
            _ => self.colors(),
        }
    }

    fn colors(&self) -> Option<Vec<u8>> {
        let levels = self.target.width;
        let profile = if self.page == 1 { Profile::display_p3() } else { Profile::new(self.bytes, levels)? };
        let mut answer = vec![1, profile.channels as u8];
        let mut state = 7;
        for _ in 0..512 {
            let mut level = || random(&mut state) % levels;
            answer.extend(if profile.channels == 1 {
                profile.color(level(), 0, 0)
            } else {
                let (red, green, blue) = (level(), level(), level());
                profile.color(red, green, blue)
            });
        }
        Some(answer)
    }
}

#[test]
fn recorded_answers_of_swift() {
    let mut rest = RECORDED;
    let mut different = Vec::new();
    let mut count = 0;
    while !rest.is_empty() {
        let [kind, turn] = take(&mut rest);
        let page = i32::from_le_bytes(take(&mut rest));
        let [width, height, size] = [(); 3].map(|()| u32::from_le_bytes(take(&mut rest)) as usize);
        let recorded = u64::from_le_bytes(take(&mut rest));
        let wanted = match count {
            157 => 0x3cc7_3e18_eb72_354f,
            158 | 160 | 161 => 0xa06b_5a19_8bcc_018f,
            162 => 0x590b_b2b6_c2c6_2993,
            163 => 0x0227_644d_84eb_f49b,
            272 => 0x7c75_8705_ea9b_df0e,
            456 => 0x0288_c7ae_f53e_ef8a,
            587 => 0x0dfd_4e02_226d_29f3,
            588 => 0xe225_2bd3_2039_eb91,
            682 => 0xf039_890d_4c05_0d3a,
            684 => 0x4f22_aeee_f0eb_3826,
            762 => 0x8980_51b3_24a9_11e1,
            765 => 0x4a37_62be_c10a_f5ca,
            769 | 772 => 0xd16e_4485_57f8_f401,
            738 | 739 | 741 => 0x7591_b03f_f209_7db5,
            781 => 0xc33c_ead3_e056_fda4,
            784 => 0x8bbe_96f8_e97c_cc04,
            _ => recorded,
        };
        let (bytes, tail) = rest.split_at(size);
        rest = tail;
        let case = Case { kind, page, target: Size { width, height }, is_turned: turn == 1, bytes };
        if hash(&case.answer().unwrap_or(vec![0])) != wanted {
            different.push(count);
        }
        count += 1;
    }
    assert!(count > 800 && different.is_empty(), "{count} cases, different: {different:?}");
}

struct Entry(u16, u16, Vec<u32>);

fn tiff(entries: Vec<Entry>, cells: &[Vec<u8>], pages: usize) -> Vec<u8> {
    let mut file = b"II\x2a\0\0\0\0\0".to_vec();
    let mut starts = Vec::new();
    for cell in cells {
        starts.push(file.len() as u32);
        file.extend_from_slice(cell);
    }
    let counts = cells.iter().map(|cell| cell.len() as u32).collect();
    let mut entries: Vec<Entry> = entries.into_iter().chain([Entry(273, 4, starts), Entry(279, 4, counts)]).collect();
    entries.sort_by_key(|entry| entry.0);
    let mut link = 4;
    for page in 0..pages {
        let mut directory = (entries.len() as u16).to_le_bytes().to_vec();
        for Entry(tag, kind, values) in &entries {
            directory.extend(tag.to_le_bytes());
            directory.extend(kind.to_le_bytes());
            directory.extend((values.len() as u32 * if *kind == 7 { 4 } else { 1 }).to_le_bytes());
            let bytes: Vec<u8> = values.iter().flat_map(|value| value.to_le_bytes()).collect();
            if bytes.len() > 4 && page == 0 {
                directory.extend((file.len() as u32).to_le_bytes());
                file.extend(bytes);
            } else {
                directory.extend(&bytes[..4]);
            }
        }
        let start = (file.len() as u32).to_le_bytes();
        file[link..link + 4].copy_from_slice(&start);
        file.extend(directory);
        link = file.len();
        file.extend([0; 4]);
    }
    file
}

fn preview(side: usize, bits: usize, samples: usize, bytes: Vec<u8>) -> Vec<u8> {
    let model = if samples == 1 { 1 } else { 2 };
    let entries = [(256, side), (257, side), (258, bits), (259, 32773), (262, model), (277, samples)];
    let mut strip = vec![bytes.len() as u8 - 1];
    strip.extend(bytes);
    let file = tiff(entries.map(|(tag, value)| Entry(tag, 4, vec![value as u32])).into(), &[strip], 1);
    TiffPicture::new(&file, 0)
        .unwrap()
        .premultiplied_bgra(Size { width: 1, height: 1 }, false, &Fake::new(0..0))
        .unwrap()
}

#[test]
fn half_size_rgb_includes_a_short_last_row() {
    assert_eq!(preview(2, 8, 3, vec![8, 4, 12, 4, 8, 16, 16]), [7, 3, 7, 255]);
}

#[test]
fn third_size_gray_averages_before_repeating_the_channel() {
    assert_eq!(preview(3, 8, 1, vec![0, 0, 255, 0, 0, 255, 0, 0, 254]), [84, 84, 84, 255]);
}

#[test]
fn quarter_size_rgba_premultiplies_before_averaging() {
    let bytes = [200, 0, 0, 128, 0, 255, 255, 0].repeat(8);
    assert_eq!(preview(4, 8, 4, bytes), [0, 0, 50, 64]);
}

#[test]
fn rgb_words_are_rounded_before_averaging() {
    let bytes = [128u16, 129, 65535, 128, 129, 65535, 128, 129, 65535, 132, 129, 65535]
        .into_iter()
        .flat_map(u16::to_le_bytes)
        .collect();
    assert_eq!(preview(2, 16, 3, bytes), [255, 1, 0, 255]);
}

fn picture(width: usize, height: usize, rows: usize, run: usize) -> Vec<u8> {
    let mut state = 11;
    let cells: Vec<Vec<u8>> = (0..height.div_ceil(rows))
        .map(|strip| {
            let count = width * 3 * rows.min(height - strip * rows);
            let bytes: Vec<u8> = (0..count).map(|index| (index / 5 + random(&mut state) % 9) as u8).collect();
            bytes.chunks(run).flat_map(|run| [&[run.len() as u8 - 1], run].concat()).collect()
        })
        .collect();
    let entries = [(256, width), (257, height), (258, 8), (259, 32773), (262, 2), (277, 3), (278, rows)];
    tiff(entries.map(|(tag, value)| Entry(tag, 4, vec![value as u32])).into(), &cells, 1)
}

#[test]
fn several_threads_draw_the_pixels_of_swift() {
    let file = picture(1300, 1700, 7, 128);
    let picture = TiffPicture::new(&file, 0).expect("a picture");
    for (width, height, wanted) in WANTED {
        let pixels = picture.premultiplied_bgra(Size { width, height }, true, &Fake::new(0..0)).expect("pixels");
        assert_eq!(hash(&pixels), wanted, "{width} x {height}");
    }
}

#[test]
fn more_than_4096_pages_are_refused() {
    let entries = || [(256, 1), (257, 1), (258, 8), (262, 1)].map(|(tag, value)| Entry(tag, 4, vec![value])).into();
    let count = |pages| TiffPicture::new(&tiff(entries(), &[vec![7]], pages), 0).map(|picture| picture.page_count);
    assert_eq!(count(4096), Some(4096));
    assert_eq!(count(4097), None);
}

#[test]
fn every_check_for_a_stop_ends_the_work() {
    for (width, height, rows, run, minimum) in [(90, 200, 40, 128, 11), (300, 100, 100, 1, 6)] {
        let file = picture(width, height, rows, run);
        let picture = TiffPicture::new(&file, 0).expect("a picture");
        let size = Size { width, height };
        let host = Fake::new(0..0);
        assert!(picture.premultiplied_bgra(size, false, &host).is_some());
        let checks = host.calls.into_inner();
        assert!(checks >= minimum);
        for stop in 1..=checks {
            let host = Fake::new(stop..stop + 1);
            assert!(picture.premultiplied_bgra(size, false, &host).is_none(), "check {stop} of {checks}");
        }
    }
}

#[test]
fn a_stop_ends_the_work_of_every_thread() {
    let file = picture(1300, 1700, 7, 128);
    let picture = TiffPicture::new(&file, 0).expect("a picture");
    let size = Size { width: 1300, height: 1700 };
    let host = Fake::new(0..0);
    assert!(picture.premultiplied_bgra(size, false, &host).is_some());
    let checks = host.calls.into_inner();
    for stop in (1..=checks).step_by(checks / 9) {
        let host = Fake::new(stop..stop + 1);
        assert!(picture.premultiplied_bgra(size, false, &host).is_none(), "check {stop} of {checks}");
        let calls = host.calls.into_inner();
        assert!(calls < stop + 4, "{calls} checks after a stop at {stop}");
    }
}

#[test]
fn turned_pictures_include_the_partial_tiles_on_both_edges() {
    let size = Size { width: 1031, height: 1019 };
    let file = picture(size.width, size.height, 7, 128);
    let mut image = TiffPicture::new(&file, 0).unwrap();
    let host = Fake::new(0..0);
    let original = image.premultiplied_bgra(size, false, &host).unwrap();
    for orientation in 5..=8 {
        image.orientation = orientation;
        let turned = image.premultiplied_bgra(size, true, &host).unwrap();
        assert_eq!(turned.len(), original.len());
        for (i, pixel) in original.as_chunks::<4>().0.iter().enumerate() {
            let (x, y) = (i % size.width, i / size.width);
            let (column, row) = match orientation {
                5 => (y, x),
                6 => (size.height - 1 - y, x),
                7 => (size.height - 1 - y, size.width - 1 - x),
                _ => (y, size.width - 1 - x),
            };
            assert_eq!(turned.as_chunks::<4>().0[row * size.height + column], *pixel);
        }
    }
}

#[test]
fn gray_and_alpha_match_swift_at_rounding_boundaries() {
    let words: [u16; 18] = [
        65535, 0, 65535, 128, 129, 65535, 65535, 129, 32767, 32768, 32768, 32768, 65535, 32767, 12345, 45678, 65535,
        65535,
    ];
    let bytes = vec![255, 0, 255, 0, 1, 255, 255, 1, 127, 128, 128, 128, 255, 127, 48, 178, 255, 255];
    let alpha = [0, 0, 255, 1, 128, 128, 127, 178, 255];
    let size = Size { width: 9, height: 1 };
    for (bits, strip) in [(8, bytes), (16, words.into_iter().flat_map(u16::to_le_bytes).collect())] {
        for (extra, gray) in [(1, [0, 0, 1, 1, 127, 128, 127, 48, 255]), (2, [0, 0, 1, 1, 64, 64, 127, 34, 255])] {
            let entries = [(256, 9), (257, 1), (258, bits), (262, 1), (277, 2), (278, 1), (338, extra)];
            let entries = entries.map(|(tag, value)| Entry(tag, 4, vec![value])).into();
            let file = tiff(entries, std::slice::from_ref(&strip), 1);
            let image = TiffPicture::new(&file, 0).unwrap();
            let pixels = image.premultiplied_bgra(size, false, &Fake::new(0..0)).unwrap();
            let expected: Vec<_> = gray.into_iter().zip(alpha).flat_map(|(g, a)| [g, g, g, a]).collect();
            assert_eq!(pixels, expected, "{bits} bits, extra sample {extra}");
        }
    }
}

#[test]
fn alpha_after_an_unspecified_sample_keeps_transparency() {
    let size = Size { width: 3, height: 1 };
    let files: [&[u8]; 2] = [include_bytes!("extra-alpha.tiff"), include_bytes!("planar-extra-alpha.tiff")];
    for file in files {
        let picture = TiffPicture::new(file, 0).unwrap();
        let pixels = picture.premultiplied_bgra(size, false, &Fake::new(0..0)).unwrap();
        assert_eq!(pixels.as_chunks::<4>().0, [[0, 0, 128, 128], [0; 4], [255, 0, 0, 255]]);
        assert!(picture.has_alpha);
    }
}

#[test]
fn separate_alpha_planes_keep_transparency() {
    let size = Size { width: 2, height: 3 };
    for (name, file, blue) in [
        ("unassociated", include_bytes!("planar-unassociated.tiff"), 64),
        ("associated", include_bytes!("planar-associated.tiff"), 4),
    ] {
        let expected = [[0, 0, 128, 128], [0, 255, 0, 255], [0; 4], [0; 4], [blue, 0, 0, 64], [0, 128, 255, 255]];
        let picture = TiffPicture::new(file, 0).expect("a picture");
        assert!(picture.has_alpha, "{name}");
        let pixels = picture.premultiplied_bgra(size, false, &Fake::new(0..0)).expect("pixels");
        assert_eq!(pixels.as_chunks::<4>().0, expected, "{name}");
    }
}

#[test]
fn clear_rows_still_count_in_a_vertical_average() {
    let entries = [(256, 64), (257, 3), (258, 16), (262, 1), (277, 2), (278, 3), (338, 2)];
    let mut strip = vec![0; 3 * 256];
    strip[256..512].fill(255);
    let file = tiff(entries.map(|(tag, value)| Entry(tag, 4, vec![value])).into(), &[strip], 1);
    let picture = TiffPicture::new(&file, 0).unwrap();
    let size = Size { width: 32, height: 2 };
    let pixels = picture.premultiplied_bgra(size, false, &Fake::new(0..0)).unwrap();
    assert_eq!(&pixels[..128], &[0; 128]);
    assert_eq!(&pixels[128..], &[127; 128]);
}

fn adobe_rgb(intent: [u8; 4]) -> Vec<u8> {
    let lights = [[0x9c18, 0x4fa5, 0x04fc], [0x348d, 0xa02c, 0x0f95], [0x2631, 0x102f, 0xbe9c]];
    let tags = [(b"rXYZ", 204, 20), (b"gXYZ", 224, 20), (b"bXYZ", 244, 20)];
    let curves = [b"rTRC", b"gTRC", b"bTRC"].map(|name| (name, 264, 14));
    let mut profile = Vec::new();
    for word in [[0, 0, 1, 24], [0; 4], [2, 16, 0, 0], *b"mntr", *b"RGB ", *b"XYZ "] {
        profile.extend(word);
    }
    profile.extend([[0; 4], [0; 4], [0; 4], *b"acsp"].concat());
    profile.extend([0; 24]);
    profile.extend([intent, [0, 0, 0xf6, 0xd6], [0, 1, 0, 0], [0, 0, 0xd3, 0x2d]].concat());
    profile.resize(128, 0);
    profile.extend(6u32.to_be_bytes());
    for (name, start, length) in tags.into_iter().chain(curves) {
        profile.extend(name);
        profile.extend([start, length].into_iter().flat_map(u32::to_be_bytes));
    }
    for light in lights {
        profile.extend(b"XYZ \0\0\0\0");
        profile.extend(light.into_iter().flat_map(u32::to_be_bytes));
    }
    profile.extend(b"curv\0\0\0\0\0\0\0\x01\x02\x33\0\0");
    profile
}

#[test]
fn a_profile_of_an_older_photoshop_keeps_its_colors() {
    let color = [200, 100, 50];
    let size = Size { width: 1, height: 1 };
    let host = Fake::new(0..0);
    for intent in [[0; 4], [0, 0, 0, 1], [1, 0, 0, 0]] {
        let profile = adobe_rgb(intent);
        let words = profile.as_chunks().0.iter().map(|word| u32::from_le_bytes(*word)).collect();
        let entries = [(256, 1), (257, 1), (258, 8), (262, 2), (277, 3)];
        let mut entries: Vec<Entry> = entries.map(|(tag, value)| Entry(tag, 4, vec![value])).into();
        entries.push(Entry(34675, 7, words));
        let file = tiff(entries, &[color.to_vec()], 1);
        let pixels = TiffPicture::new(&file, 0).unwrap().premultiplied_bgra(size, false, &host);
        assert_eq!(pixels.as_deref(), Some(&[42, 100, 227, 255][..]), "TIFF, {intent:?}");

        let mut file = b"8BPS\0\x01\0\0\0\0\0\0\0\x03\0\0\0\x01\0\0\0\x01\0\x08\0\x03\0\0\0\0".to_vec();
        file.extend((profile.len() as u32 + 12).to_be_bytes());
        file.extend(b"8BIM\x04\x0f\0\0");
        file.extend((profile.len() as u32).to_be_bytes());
        file.extend(profile);
        file.extend([0; 6]);
        file.extend(color);
        let pixels = PhotoshopPicture::new(&file).unwrap().premultiplied_bgra(size, false, &host);
        assert_eq!(pixels.as_deref(), Some(&[42, 100, 227, 255][..]), "PSD, {intent:?}");
    }
}

fn bitmap(info: u32, compression: u32, space: u32, alpha: u32) -> Option<(Vec<u8>, bool)> {
    let masks = if compression == 3 { [0xff_0000, 0xff00, 0xff, alpha] } else { [0; 4] };
    let words = [info, 1, 1, 32 << 16 | 1, compression, 4, 0, 0, 0, 0].into_iter().chain(masks).chain([space]);
    let mut file = b"BM".to_vec();
    file.extend([18 + info, 0, 14 + info].into_iter().flat_map(u32::to_le_bytes));
    file.extend(words.chain([0; 16]).take(info as usize / 4).flat_map(u32::to_le_bytes));
    file.extend([20, 40, 200, 128]);
    WindowsBitmap::new(&file)?.premultiplied_bgra(Size { width: 1, height: 1 }, &Fake::new(0..0))
}

fn os2_bitmap(info: u32, palette: &[u8]) -> Vec<u8> {
    let offset = 14 + info + palette.len() as u32;
    let mut file = b"BM".to_vec();
    file.extend([offset + 4, 0, offset, info].into_iter().flat_map(u32::to_le_bytes));
    if info == 12 {
        file.extend([2, 1, 1, 1].into_iter().flat_map(u16::to_le_bytes));
    } else {
        file.extend([2, 1, 1 << 16 | 1].into_iter().flat_map(u32::to_le_bytes));
    }
    file.resize(14 + info as usize, 0);
    file.extend(palette);
    file.extend([0x40, 0, 0, 0]);
    file
}

#[test]
fn short_os2_v2_header_keeps_the_palette_stride() {
    let size = Size { width: 2, height: 1 };
    for palette in [&[0, 0, 0, 0, 0, 0, 51, 0][..], &[0, 0, 0, 0, 0, 51]] {
        let file = os2_bitmap(16, palette);
        let picture = WindowsBitmap::new(&file).unwrap();
        let (pixels, _) = picture.premultiplied_bgra(size, &Fake::new(0..0)).unwrap();
        assert_eq!(pixels, [0, 0, 0, 255, 0, 0, 51, 255]);
    }
}

#[test]
fn os2_file_size_can_name_just_the_headers() {
    for info in [12u32, 16, 64] {
        let palette = if info == 12 { &[0, 0, 0, 0, 0, 51][..] } else { &[0, 0, 0, 0, 0, 0, 51, 0] };
        let mut file = os2_bitmap(info, palette);
        file[2..6].copy_from_slice(&(14 + info).to_le_bytes());
        let picture = WindowsBitmap::new(&file).unwrap();
        let size = Size { width: 2, height: 1 };
        let (pixels, _) = picture.premultiplied_bgra(size, &Fake::new(0..0)).unwrap();
        assert_eq!(pixels, [0, 0, 0, 255, 0, 0, 51, 255]);
        assert!(WindowsBitmap::new(&file[..file.len() - 1]).is_none());
        file[2..6].copy_from_slice(&(15 + info).to_le_bytes());
        assert!(WindowsBitmap::new(&file).is_none());
    }
    let mut windows = os2_bitmap(40, &[0, 0, 0, 0, 0, 0, 51, 0]);
    windows[2..6].copy_from_slice(&54u32.to_le_bytes());
    assert!(WindowsBitmap::new(&windows).is_none());
}

#[test]
fn a_packed_bitmap_stored_from_top_to_bottom_opens() {
    let data = [2, 1, 0, 0, 2, 0, 0, 1];
    let mut file = b"BM".to_vec();
    file.extend([70, 0, 62, 40, 2].into_iter().flat_map(u32::to_le_bytes));
    file.extend((-2_i32).to_le_bytes());
    file.extend([1, 8].into_iter().flat_map(u16::to_le_bytes));
    file.extend([1, 8, 0, 0, 2, 0, 0, 0x00_c8_28_14].into_iter().flat_map(u32::to_le_bytes));
    file.extend(data);
    let picture = WindowsBitmap::new(&file).expect("a picture");
    let size = Size { width: 2, height: 2 };
    let (pixels, _) = picture.premultiplied_bgra(size, &Fake::new(0..0)).unwrap();
    let (top, bottom) = ([20, 40, 200, 255], [0, 0, 0, 255]);
    assert_eq!(pixels, [top, top, bottom, bottom].concat());
}

#[test]
fn bitmaps_with_a_device_color_space_or_a_photoshop_header_open() {
    let opaque = Some((vec![20, 40, 200, 255], true));
    let clear = Some((vec![10, 20, 100, 128], false));
    for info in [108, 124] {
        for space in [0, 1, 0x7352_4742, 0x5769_6e20] {
            assert_eq!(bitmap(info, 3, space, 0xff00_0000), clear, "{info}, {space:x}");
            assert_eq!(bitmap(info, 3, space, 0), opaque, "{info}, {space:x}");
        }
        assert_eq!(bitmap(info, 3, 2, 0), None);
    }
    for info in [52, 56] {
        assert_eq!(bitmap(info, 3, 0, 0), opaque);
        assert_eq!(bitmap(info, 0, 0, 0), clear);
    }
    assert_eq!(bitmap(56, 3, 0, 0xff00_0000), clear);
    assert_eq!(bitmap(40, 0, 0, 0), opaque);
}

#[test]
fn a_windows_color_space_written_in_reverse_byte_order_opens() {
    for info in [108, 124] {
        assert_eq!(bitmap(info, 3, 0x206e_6957, 0xff00_0000), Some((vec![10, 20, 100, 128], false)), "{info}");
        assert_eq!(bitmap(info, 3, 0x206e_6957, 0), Some((vec![20, 40, 200, 255], true)), "{info}");
    }
}

#[test]
fn a_packed_bitmap_keeps_what_it_drew_before_leaving_the_picture() {
    let past_the_rows: &[u8] = &[2, 1, 0, 2, 0, 5, 2, 1, 0, 1];
    let after_the_last_row: &[u8] = &[2, 1, 0, 0, 2, 1, 0, 0, 2, 1, 0, 1];
    let past_the_row_end: &[u8] = &[0, 2, 9, 0, 2, 1, 0, 0, 2, 1, 0, 1];
    for (data, bottom, top) in [(past_the_rows, 1, 0), (after_the_last_row, 1, 1), (past_the_row_end, 0, 1)] {
        let mut file = b"BM".to_vec();
        file.extend([0, 0, 62, 40, 2, 2].into_iter().flat_map(u32::to_le_bytes));
        file.extend([1, 8].into_iter().flat_map(u16::to_le_bytes));
        file.extend([1, data.len() as u32, 0, 0, 2, 0, 0, 0x00_c8_28_14].into_iter().flat_map(u32::to_le_bytes));
        file.extend(data);
        let picture = WindowsBitmap::new(&file).unwrap();
        let size = Size { width: 2, height: 2 };
        let (pixels, _) = picture.premultiplied_bgra(size, &Fake::new(0..0)).expect("pixels");
        let color = |index| if index == 1 { [20, 40, 200, 255] } else { [0, 0, 0, 255] };
        assert_eq!(pixels, [color(top), color(top), color(bottom), color(bottom)].concat(), "{data:?}");
    }
}

#[test]
fn a_list_of_bit_depths_longer_than_the_channels_opens() {
    let entries = [(256, 2), (257, 1), (259, 1), (262, 2), (277, 3)];
    let mut entries: Vec<Entry> = entries.map(|(tag, value)| Entry(tag, 4, vec![value])).into();
    entries.push(Entry(258, 4, vec![8, 8, 8, 1]));
    let file = tiff(entries, &[vec![10, 20, 30, 40, 50, 60]], 1);
    let picture = TiffPicture::new(&file, 0).expect("a picture");
    let pixels = picture.premultiplied_bgra(Size { width: 2, height: 1 }, false, &Fake::new(0..0)).unwrap();
    assert_eq!(pixels, [30, 20, 10, 255, 60, 50, 40, 255]);
}

#[test]
fn a_color_missing_in_the_palette_is_black() {
    for (bits, compression, data) in [(8, 0, [0, 5, 0, 0]), (8, 1, [1, 5, 0, 1]), (4, 0, [5, 0, 0, 0])] {
        let mut file = b"BM".to_vec();
        file.extend([62, 0, 58, 40, 2, 1].into_iter().flat_map(u32::to_le_bytes));
        file.extend([1, bits].into_iter().flat_map(u16::to_le_bytes));
        file.extend([compression, 4, 0, 0, 1, 0, 0x00_c8_28_14].into_iter().flat_map(u32::to_le_bytes));
        file.extend(data);
        let picture = WindowsBitmap::new(&file).unwrap();
        let size = Size { width: 2, height: 1 };
        let (pixels, _) = picture.premultiplied_bgra(size, &Fake::new(0..0)).expect("pixels");
        let (known, missing) = ([20, 40, 200, 255], [0, 0, 0, 255]);
        assert_eq!(
            pixels,
            if compression == 0 { [known, missing] } else { [missing, known] }.concat(),
            "{bits}, {compression}"
        );
    }
}

#[test]
fn white_is_white_in_16_bit_bitmaps_without_masks() {
    let mut file = b"BM".to_vec();
    file.extend([58, 0, 54, 40, 2, 1].into_iter().flat_map(u32::to_le_bytes));
    file.extend([1, 16].into_iter().flat_map(u16::to_le_bytes));
    file.resize(54, 0);
    file.extend([0x7fff_u16, 0x4210].into_iter().flat_map(u16::to_le_bytes));
    let size = Size { width: 2, height: 1 };
    let (pixels, _) = WindowsBitmap::new(&file).unwrap().premultiplied_bgra(size, &Fake::new(0..0)).unwrap();
    assert_eq!(pixels, [255, 255, 255, 255, 132, 132, 132, 255]);
}

#[test]
fn tiles_named_by_the_tags_for_strips_open() {
    let entries = [(256, 32), (257, 16), (258, 8), (259, 1), (262, 1), (277, 1), (322, 16), (323, 16)];
    let tiles = [vec![40; 256], vec![200; 256]];
    let file = tiff(entries.map(|(tag, value)| Entry(tag, 4, vec![value])).into(), &tiles, 1);
    let picture = TiffPicture::new(&file, 0).expect("a picture");
    let pixels = picture.premultiplied_bgra(Size { width: 32, height: 16 }, false, &Fake::new(0..0)).unwrap();
    for (i, pixel) in pixels.as_chunks::<4>().0.iter().enumerate() {
        let gray = if i % 32 < 16 { 40 } else { 200 };
        assert_eq!(*pixel, [gray, gray, gray, 255], "{i}");
    }
}
