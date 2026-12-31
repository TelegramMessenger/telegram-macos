#![forbid(unsafe_code)]

use telegram_frame_pixels::{Color, Format, Frame};

const FORMATS: [Format; 3] = [Format::VideoRange, Format::FullRange, Format::VideoRangeAlpha];

fn noise(format: Format, width: usize, height: usize) -> Vec<u8> {
    let count = Frame::byte_count(format, width, height).unwrap();
    (0..count).map(|index| (index.wrapping_mul(2_654_435_761) >> 13) as u8).collect()
}

fn wide(transfer: i64) -> Color {
    Color { matrix: 3, primaries: 3, transfer }
}

fn bgra(format: Format, (width, height): (usize, usize), bytes: &[u8], color: Color, premultiplied: bool) -> Vec<u8> {
    Frame::new(format, width, height, bytes, color).unwrap().bgra(premultiplied, 1).into_owned()
}

#[test]
fn known_colors_look_like_on_the_mac_screen() {
    let films: [(i64, i32, &[[i32; 6]]); 3] = [
        (
            1,
            1,
            &[
                [38, 128, 128, 26, 26, 26],
                [104, 128, 128, 102, 102, 102],
                [169, 128, 128, 178, 178, 178],
                [235, 128, 128, 255, 255, 255],
                [67, 112, 184, 192, 0, 13],
                [119, 96, 87, 0, 161, 16],
                [63, 186, 118, 0, 49, 188],
                [144, 112, 146, 201, 135, 110],
                [177, 76, 138, 217, 190, 36],
                [100, 154, 153, 163, 62, 159],
            ],
        ),
        (
            3,
            16,
            &[
                [30, 128, 128, 9, 9, 9],
                [73, 128, 128, 53, 53, 53],
                [116, 128, 128, 128, 128, 128],
                [152, 128, 128, 198, 198, 198],
                [235, 128, 128, 255, 255, 255],
                [49, 118, 164, 126, 0, 1],
                [83, 107, 101, 0, 107, 0],
                [47, 165, 121, 0, 14, 139],
                [99, 118, 140, 153, 68, 50],
                [121, 94, 134, 169, 133, 0],
                [71, 145, 144, 103, 13, 109],
                [82, 170, 193, 255, 0, 185],
            ],
        ),
        (
            4,
            16,
            &[
                [38, 128, 128, 21, 21, 21],
                [104, 128, 128, 89, 89, 89],
                [169, 128, 128, 159, 159, 159],
                [235, 128, 128, 255, 255, 255],
                [67, 112, 184, 163, 0, 17],
                [119, 96, 87, 0, 139, 23],
                [63, 186, 118, 0, 43, 164],
                [144, 112, 146, 189, 112, 94],
                [177, 76, 138, 212, 169, 18],
                [100, 154, 153, 138, 57, 138],
            ],
        ),
    ];
    for (transfer, limit, patches) in films {
        let mut total = 0;
        for patch in patches {
            let samples: Vec<u8> = patch[..3].iter().map(|&sample| sample as u8).collect();
            let pixel = bgra(Format::VideoRange, (1, 1), &samples, wide(transfer), true);
            assert_eq!(pixel[3], 255);
            for (&shown, value) in pixel[..3].iter().rev().zip(&patch[3..]) {
                let difference = (i32::from(shown) - value).abs();
                assert!(difference <= limit, "transfer {transfer}, {patch:?}, {pixel:?}");
                total += difference;
            }
        }
        assert!(f64::from(total) / ((patches.len() * 3) as f64) < 5.0, "transfer {transfer}");
    }
}

#[test]
fn other_films_keep_their_bytes() {
    let size = (33, 17);
    for format in FORMATS {
        let bytes = noise(format, size.0, size.1);
        for matrix in 0..=3 {
            let plain = Color { matrix, ..Color::default() };
            for premultiplied in [true, false] {
                let expected = bgra(format, size, &bytes, plain, premultiplied);
                for primaries in [-1, 0, 1, 2, 3, 4, i64::MIN, i64::MAX] {
                    if primaries == 3 && format != Format::VideoRangeAlpha {
                        continue;
                    }
                    for transfer in [-1, 0, 1, 2, 3, 4, 5, i64::MIN, i64::MAX] {
                        let color = Color { matrix, primaries, transfer };
                        assert_eq!(bgra(format, size, &bytes, color, premultiplied), expected, "{format:?}, {color:?}");
                    }
                }
            }
        }
    }
}

#[test]
fn every_pixel_uses_its_own_samples() {
    for (width, height) in [(1, 1), (2, 1), (1, 2), (5, 3), (16, 9), (17, 32)] {
        for format in [Format::VideoRange, Format::FullRange] {
            let bytes = noise(format, width, height);
            for transfer in [1, 3, 4, i64::MAX] {
                let pixels = bgra(format, (width, height), &bytes, wide(transfer), true);
                assert_eq!(pixels.len(), width * height * 4);
                for (index, pixel) in pixels.as_chunks::<4>().0.iter().enumerate() {
                    let row = index / width / 2 * width.next_multiple_of(2);
                    let chroma = width * height + row + index % width / 2 * 2;
                    let samples = [bytes[index], bytes[chroma], bytes[chroma + 1]];
                    assert_eq!(bgra(format, (1, 1), &samples, wide(transfer), true), pixel);
                }
            }
        }
    }
}

#[test]
fn a_large_picture_is_the_same_as_its_rows_alone() {
    let (width, height): (usize, usize) = (1537, 771);
    for format in FORMATS {
        let bytes = noise(format, width, height);
        let (luma, rest) = bytes.split_at(width * height);
        let (chroma, alpha) = rest.split_at((width + 1) * height.div_ceil(2));
        for primaries in [1, 3] {
            let color = Color { matrix: 3, primaries, transfer: 3 };
            let film = Frame::new(format, width, height, &bytes, color).unwrap();
            for premultiplied in [true, false] {
                if !premultiplied && format != Format::VideoRangeAlpha {
                    continue;
                }
                let lines = luma.chunks(width * 2).zip(chroma.chunks(width + 1)).enumerate();
                let rows = lines.flat_map(|(pair, (luma, chroma))| {
                    let alpha = alpha.chunks(width * 2).nth(pair).unwrap_or_default();
                    let part = [luma, chroma, alpha].concat();
                    bgra(format, (width, luma.len() / width), &part, color, premultiplied)
                });
                let rows: Vec<u8> = rows.collect();
                for processors in [1, 4] {
                    let whole = film.bgra(premultiplied, processors);
                    assert!(*whole == rows, "{format:?}, {color:?}, {premultiplied}, {processors} processors");
                }
            }
        }
    }
}

#[test]
fn gray_stays_gray_and_never_gets_darker() {
    let samples: Vec<u8> = (0..=255).chain([128; 256]).collect();
    for transfer in [1, 3, 4] {
        let pixels = bgra(Format::FullRange, (256, 1), &samples, wide(transfer), true);
        let pixels = pixels.as_chunks::<4>().0;
        for [blue, green, red, _] in pixels {
            assert!(blue.max(green).max(red) - blue.min(green).min(red) <= 1);
        }
        assert!(pixels.is_sorted_by_key(|pixel| pixel[1]), "transfer {transfer}");
        assert_eq!((pixels[0], pixels[255]), ([0, 0, 0, 255], [255; 4]));
    }
}

#[test]
fn every_possible_sample_is_converted() {
    let mut samples: Vec<u8> = (0..=255).chain([0; 256]).collect();
    for transfer in [1, 3, 4] {
        for (cb, cr) in (0..=255).step_by(17).flat_map(|cb| (0..=255).step_by(17).map(move |cr| (cb, cr))) {
            samples[256..].as_chunks_mut::<2>().0.fill([cb, cr]);
            assert_eq!(bgra(Format::VideoRange, (256, 1), &samples, wide(transfer), true).len(), 1024);
        }
    }
}
