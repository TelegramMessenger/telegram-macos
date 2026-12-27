#![forbid(unsafe_code)]

use telegram_pixel_buffer::{Format, GrayPicture, linux_text_picture, windows_text_picture};

fn check(picture: Option<GrayPicture>, answer: &str) {
    if answer == "-" {
        assert_eq!(picture, None);
        return;
    }
    let mut fields = answer.split(',');
    let actual = picture.unwrap();
    assert_eq!(actual.width, fields.next().unwrap().parse::<usize>().unwrap());
    assert_eq!(actual.height, fields.next().unwrap().parse::<usize>().unwrap());
    let hex = fields.next().unwrap();
    assert_eq!(actual.gray.len() * 2, hex.len());
    for (i, pixel) in actual.gray.iter().enumerate() {
        assert_eq!(*pixel, u8::from_str_radix(&hex[2 * i..2 * i + 2], 16).unwrap());
    }
}

#[test]
fn swift_recognition_pixels() {
    for line in include_str!("recognition.txt").lines() {
        let mut f = line.split_whitespace();
        let mut read = || f.next().unwrap().parse::<usize>().unwrap();
        let (w, h, pad) = (read(), read(), read());
        let format = if read() == 1 { Format::Bgra8 } else { Format::Rgba8 };
        let (side, cancel) = (read(), read());
        let mut state = f.next().unwrap().parse::<u64>().unwrap();
        let mode = f.next().unwrap().parse::<u8>().unwrap();
        let expected_calls = f.next().unwrap().parse::<usize>().unwrap();
        let stride = w * 4 + pad;
        let pixels: Vec<_> = (0..stride * h)
            .map(|i| {
                state = state.wrapping_mul(6364136223846793005).wrapping_add(1);
                let v = (state >> 32) as u8;
                match (mode, i % 4 == 3) {
                    (1, true) => 255,
                    (2 | 3, true) => 128,
                    (2, false) => v & 31,
                    (3, false) => 64,
                    _ => v,
                }
            })
            .collect();
        let mut calls = 0;
        let linux = linux_text_picture(&pixels, w, h, stride, format, || {
            calls += 1;
            calls == cancel
        });
        assert_eq!(calls, expected_calls);
        check(linux, f.next().unwrap());
        check(windows_text_picture(&pixels, w, h, side), f.next().unwrap());
    }
}

#[test]
fn linux_samples_last_odd_column_and_row() {
    let w = 4097;
    let stride = w * 4 + 3;
    let mut pixels = vec![0; stride * 3];
    pixels[2 * stride + 4 * (w - 1)..][..4].copy_from_slice(&[0, 0, 255, 255]);
    let image = linux_text_picture(&pixels, w, 3, stride, Format::Bgra8, || false).unwrap();
    assert_eq!((image.width, image.height), (2049, 2));
    assert_eq!(image.gray.last(), Some(&77));
    assert!(image.gray[..4097].iter().all(|&x| x == 255));
}

#[test]
fn windows_enlarges_only_when_both_limits_allow_it() {
    for (w, side, expected) in [(1600, 3200, 3200), (1600, 3199, 1600), (1601, 4096, 1601)] {
        let image = windows_text_picture(&vec![255; 4 * w], w, 1, side).unwrap();
        assert_eq!(image.width, expected);
        assert!(image.gray.iter().all(|&x| x == 255));
    }
}

#[test]
fn rejects_bad_surfaces_before_reading() {
    for (w, h, row) in
        [(0, 2, 4), (1, 0, 4), (1, 1, 3), (8193, 1, 4), (1, 8193, 4), (usize::MAX, 1, 4), (1, 1, usize::MAX), (2, 2, 8)]
    {
        assert_eq!(linux_text_picture(&[0; 4], w, h, row, Format::Rgba8, || panic!()), None);
        assert_eq!(windows_text_picture(&[], w, h, usize::MAX), None);
    }
    assert_eq!(linux_text_picture(&[0; 4], 1, 1, 4, Format::Rgba16, || panic!()), None);
}
