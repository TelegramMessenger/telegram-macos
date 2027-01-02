use crate::profile::{P3, linear_gray, rgb};
use crate::{Codecs, random};
use telegram_tiff_pictures::{Size, WindowsBitmap};

const ROW: [u8; 8] = [10, 20, 30, 40, 50, 60, 0, 0];
const PRIMARIES: [[u8; 4]; 4] = [[255, 0, 0, 255], [0, 255, 0, 255], [0, 0, 255, 255], [255; 4]];
const EMBEDDED: u32 = 0x4d42_4544;
const LINKED: u32 = 0x4c49_4e4b;

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|value| value.to_le_bytes()).collect()
}

fn halves(values: &[u16]) -> Vec<u8> {
    values.iter().flat_map(|value| value.to_le_bytes()).collect()
}

fn with_start(info: &[u8], palette: &[u8], rows: &[u8]) -> Vec<u8> {
    let start = (14 + info.len() + palette.len()) as u32;
    [b"BM", &words(&[start + rows.len() as u32, 0, start])[..], info, palette, rows].concat()
}

fn first_os2(width: u16, height: u16, bits: u16, palette: &[u8], rows: &[u8]) -> Vec<u8> {
    with_start(&[words(&[12]), halves(&[width, height, 1, bits])].concat(), palette, rows)
}

fn second_os2(bits: u16, rows: &[u8]) -> Vec<u8> {
    let mut info = [words(&[64, 2, 1]), halves(&[1, bits]), words(&[0, rows.len() as u32])].concat();
    info.resize(64, 0);
    with_start(&info, &[], rows)
}

struct Writer<'a> {
    info: u32,
    width: i32,
    height: i32,
    bits: u16,
    compression: u32,
    masks: &'a [u32],
    color_space: u32,
    palette: &'a [u8],
    used: u32,
    rows: &'a [u8],
    file_size: Option<u32>,
    image_size: Option<u32>,
}

impl<'a> Writer<'a> {
    fn new(info: u32, bits: u16, compression: u32, masks: &'a [u32], rows: &'a [u8]) -> Self {
        Self {
            info,
            width: 2,
            height: 1,
            bits,
            compression,
            masks,
            color_space: 0x7352_4742,
            palette: &[],
            used: 0,
            rows,
            file_size: None,
            image_size: None,
        }
    }

    fn file(&self) -> Vec<u8> {
        let image_size = self.image_size.unwrap_or(self.rows.len() as u32);
        let mut info = words(&[self.info, self.width as u32, self.height as u32]);
        info.extend(halves(&[1, self.bits]));
        info.extend(words(&[self.compression, image_size, 0, 0, self.used, 0]));
        info.extend(words(self.masks));
        if self.info > 40 {
            info.resize(56.min(self.info as usize), 0);
        }
        if self.info >= 108 {
            info.extend(words(&[self.color_space]));
            info.resize(self.info as usize, 0);
        }
        let masks = if self.info == 40 { self.masks.len() * 4 } else { 0 };
        let start = 14 + self.info + (masks + self.palette.len()) as u32;
        let size = self.file_size.unwrap_or(start + self.rows.len() as u32);
        [b"BM", &words(&[size, 0, start])[..], &info, self.palette, self.rows].concat()
    }
}

fn drawn(file: &[u8], size: Option<(usize, usize)>) -> Option<(Vec<[u8; 4]>, bool)> {
    let bitmap = WindowsBitmap::new(file)?;
    let (width, height) = size.unwrap_or((bitmap.width, bitmap.height));
    let (pixels, is_opaque) = bitmap.premultiplied_bgra(Size { width, height }, &Codecs::stopping_at(usize::MAX))?;
    let pixels = pixels.as_chunks().0.iter().map(|[blue, green, red, alpha]| [*red, *green, *blue, *alpha]);
    Some((pixels.collect(), is_opaque))
}

fn with_profile(writer: Writer, color_space: u32, profile: &[i64]) -> Vec<u8> {
    let mut file = Writer { color_space, ..writer }.file();
    let place = file.len() as u32 - 14;
    file[126..134].copy_from_slice(&words(&[place, profile.len() as u32]));
    file.extend(profile.iter().map(|byte| *byte as u8));
    file
}

#[test]
fn an_embedded_profile_gives_the_colors_it_describes() {
    let colors = Some((vec![[215, 93, 31, 255], [83, 152, 205, 255]], true));
    let rows = [50, 100, 200, 200, 150, 100, 0, 0];
    let palette = [50, 100, 200, 0, 200, 150, 100, 0];
    let tones =
        |compression, rows| Writer { palette: &palette, used: 2, ..Writer::new(124, 8, compression, &[], rows) };
    for writer in [Writer::new(124, 24, 0, &[], &rows), tones(0, &[0, 1, 0, 0]), tones(1, &[1, 0, 1, 1, 0, 1])] {
        assert_eq!(drawn(&with_profile(writer, EMBEDDED, &rgb(P3)), None), colors);
    }
    let masks = [0x00ff_0000, 0x0000_ff00, 0x0000_00ff, 0xff00_0000];
    for (compression, masks) in [(3, &masks[..]), (0, &[])] {
        let writer = Writer::new(124, 32, compression, masks, &[50, 100, 200, 128, 200, 150, 100, 255]);
        let pixels = vec![[108, 47, 16, 128], [83, 152, 205, 255]];
        assert_eq!(drawn(&with_profile(writer, EMBEDDED, &rgb(P3)), None), Some((pixels, false)));
    }
}

#[test]
fn a_linked_or_unreadable_profile_keeps_the_colors() {
    let colors = Some((vec![[30, 20, 10, 255], [60, 50, 40, 255]], true));
    let writer = || Writer::new(124, 24, 0, &[], &ROW);
    for (color_space, profile) in [(LINKED, &[67, 58, 92][..]), (EMBEDDED, &linear_gray()), (EMBEDDED, &[0; 200])] {
        assert_eq!(drawn(&with_profile(writer(), color_space, profile), None), colors, "{color_space:x}");
    }
    let mut file = with_profile(writer(), EMBEDDED, &rgb(P3));
    file.pop();
    assert!(WindowsBitmap::new(&file).is_none());
}

#[test]
fn every_rgb565_value_is_rounded_to_the_nearest_level() {
    let rows = halves(&(0..=u16::MAX).collect::<Vec<_>>());
    let writer = Writer::new(40, 16, 3, &[0xf800, 0x07e0, 0x001f], &rows);
    let (pixels, is_opaque) = drawn(&Writer { width: 256, height: -256, ..writer }.file(), None).expect("pixels");
    assert_eq!(pixels.len(), 65536);
    assert!(is_opaque);
    for (value, pixel) in pixels.iter().enumerate() {
        let red = (((value >> 11) & 31) * 255 + 15) / 31;
        let green = (((value >> 5) & 63) * 255 + 31) / 63;
        let blue = ((value & 31) * 255 + 15) / 31;
        assert_eq!(*pixel, [red as u8, green as u8, blue as u8, 255], "RGB565 {value}");
    }
}

#[test]
fn a_short_palette_gives_the_colors_it_has() {
    let palette = [0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255];
    let file = first_os2(4, 1, 8, &palette, &[0, 1, 2, 3]);
    assert_eq!(drawn(&file, None).map(|drawn| drawn.0), Some(PRIMARIES.to_vec()));
    let writer = Writer::new(40, 8, 0, &[], &[0, 1, 0, 0]);
    let file = Writer { palette: &[0, 0, 255, 0, 0, 255, 0, 0], ..writer }.file();
    assert_eq!(drawn(&file, None).map(|drawn| drawn.0), Some(PRIMARIES[..2].to_vec()));
}

#[test]
fn a_run_past_the_end_of_a_row_stops_there() {
    let palette = [0, 0, 255, 0, 0, 255, 0, 0, 255, 0, 0, 0];
    let [red, green, blue, _] = PRIMARIES;
    for (bits, compression, rows) in [
        (8, 1, &[1, 0, 1, 1, 2, 0, 0, 0, 1, 2, 3, 0, 0, 0, 0, 1][..]),
        (8, 1, &[0, 4, 0, 1, 0, 0, 0, 0, 0, 4, 2, 0, 0, 0, 0, 0, 0, 1]),
        (4, 2, &[4, 0x01, 0, 0, 0, 4, 0x20, 0, 0, 0, 0, 1]),
    ] {
        let writer = Writer::new(40, bits, compression, &[], rows);
        let file = Writer { height: 2, palette: &palette, used: 3, ..writer }.file();
        assert_eq!(drawn(&file, None).map(|drawn| drawn.0), Some(vec![blue, red, red, green]), "{rows:?}");
    }
}

#[test]
fn a_smaller_bitmap_takes_the_mean_of_its_pixels() {
    let rows: Vec<u8> =
        [0, 100, 50, 250, 200, 100, 50, 50].into_iter().flat_map(|gray| [gray, gray, gray, 0]).collect();
    let writer = Writer::new(40, 32, 3, &[0x00ff_0000, 0x0000_ff00, 0x0000_00ff], &rows);
    let file = Writer { width: 4, height: 2, ..writer }.file();
    assert_eq!(drawn(&file, Some((2, 1))).map(|drawn| drawn.0), Some(vec![[100, 100, 100, 255]; 2]));
    assert!(drawn(&file, Some((5, 2))).is_none());
    let bitmap = WindowsBitmap::new(&file).expect("a bitmap");
    assert!(bitmap.premultiplied_bgra(Size { width: 4, height: 2 }, &Codecs::stopping_at(1)).is_none());
}

#[test]
fn a_bitmap_cut_anywhere_is_refused() {
    for file in [first_os2(2, 1, 24, &[], &ROW), second_os2(24, &ROW), Writer::new(124, 24, 0, &[], &ROW).file()] {
        assert!(WindowsBitmap::new(&file).is_some());
        for length in 0..file.len() {
            assert!(WindowsBitmap::new(&file[..length]).is_none(), "{length} of {}", file.len());
        }
    }
}

#[test]
fn invalid_masks_sizes_and_color_spaces_are_refused() {
    let rgb = [0x00ff_0000, 0x0000_ff00, 0x0000_00ff];
    let bitmap = |info, bits, compression, masks| Writer::new(info, bits, compression, masks, &[0; 8]);
    let invalid = [
        Writer::new(40, 16, 3, &[0x0001_0000, 0x07e0, 0x001f], &[0; 4]).file(),
        bitmap(40, 32, 3, &[0x00f0_00f0, 0x0000_ff00, 0x0000_000f]).file(),
        bitmap(40, 32, 3, &[0x00ff_0000, 0x00ff_0000, 0x0000_00ff]).file(),
        bitmap(40, 32, 3, &[0; 3]).file(),
        bitmap(52, 32, 6, &rgb).file(),
        bitmap(40, 24, 3, &rgb).file(),
        bitmap(64, 32, 3, &[]).file(),
        Writer { color_space: EMBEDDED, ..bitmap(108, 24, 0, &[]) }.file(),
        Writer { color_space: LINKED, ..bitmap(124, 24, 0, &[]) }.file(),
        Writer { color_space: EMBEDDED, ..bitmap(124, 24, 0, &[]) }.file(),
        Writer { color_space: EMBEDDED, ..Writer::new(124, 24, 0, &[], &[50, 100, 200, 10, 20, 30, 0, 0]) }.file(),
        Writer { height: i32::MIN, ..bitmap(40, 24, 0, &[]) }.file(),
        Writer { width: -2, ..bitmap(40, 24, 0, &[]) }.file(),
        first_os2(2, 1, 8, &[], &[0; 4]),
        first_os2(0, 1, 24, &[], &[]),
        Writer { image_size: Some(4), ..bitmap(40, 24, 0, &[]) }.file(),
        Writer { file_size: Some(60), ..bitmap(40, 24, 0, &[]) }.file(),
    ];
    for (index, file) in invalid.iter().enumerate() {
        assert!(WindowsBitmap::new(file).is_none(), "file {index}");
    }
}

#[test]
fn masks_in_a_second_os2_header_are_refused() {
    let masks = [0x00ff_0000, 0x0000_ff00, 0x0000_00ff];
    assert!(WindowsBitmap::new(&Writer::new(56, 32, 3, &masks, &ROW).file()).is_some());
    let mut file = Writer::new(56, 32, 3, &masks, &ROW).file();
    file.splice(70..70, [0; 8]);
    for (place, value) in [(2, file.len()), (10, 78), (14, 64)] {
        file[place..place + 4].copy_from_slice(&(value as u32).to_le_bytes());
    }
    assert!(WindowsBitmap::new(&file).is_none());
    file[30] = 0;
    assert!(WindowsBitmap::new(&file).is_some());
}

#[test]
fn damaged_bitmaps_are_refused_or_drawn_without_harm() {
    let mut next = random(109);
    for file in [first_os2(2, 1, 24, &[], &ROW), second_os2(24, &ROW), Writer::new(124, 24, 0, &[], &ROW).file()] {
        for _ in 0..400 {
            let mut damaged = file.clone();
            for _ in 0..=next(4) {
                let place = next(damaged.len());
                damaged[place] = next(256) as u8;
            }
            if let Some(bitmap) = WindowsBitmap::new(&damaged)
                && bitmap.width * bitmap.height <= 4096
                && let Some((pixels, _)) = drawn(&damaged, None)
            {
                assert_eq!(pixels.len(), bitmap.width * bitmap.height);
            }
        }
    }
}

#[test]
fn size_cancellation_and_damage_match_swift() {
    let file = first_os2(2, 1, 24, &[], &ROW);
    assert_eq!(drawn(&file, Some((1, 1))).map(|result| result.0), Some(vec![[45, 35, 25, 255]]));
    assert!(drawn(&file, Some((3, 1))).is_none());
    let bitmap = WindowsBitmap::new(&file).unwrap();
    assert!(bitmap.premultiplied_bgra(Size { width: 2, height: 1 }, &Codecs::stopping_at(1)).is_none());
    assert!(WindowsBitmap::new(&file[..file.len() - 1]).is_none());
    let mut damaged = file.clone();
    damaged[18..22].fill(0xff);
    assert!(WindowsBitmap::new(&damaged).is_none());
}
