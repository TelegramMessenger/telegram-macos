#![forbid(unsafe_code)]

use telegram_pixel_buffer::mirror_frame_rows;

#[test]
fn one_pixel_wide_keeps_padding_and_tail() {
    let mut data = [1, 2, 3, 4, 9, 9, 5, 6, 7, 8, 8, 8, 11];
    let original = data;
    mirror_frame_rows(&mut data, 1, 2, 6);
    assert_eq!(data, original);
}

#[test]
fn reverse_pixels_without_swapping_channels_or_rows() {
    let mut data = [1, 2, 3, 4, 10, 20, 30, 40, 11, 12, 13, 14, 15, 16, 17, 18];
    mirror_frame_rows(&mut data, 2, 2, 8);
    assert_eq!(data, [10, 20, 30, 40, 1, 2, 3, 4, 15, 16, 17, 18, 11, 12, 13, 14]);
}

#[test]
fn odd_rows_keep_the_center_pixel_and_spare_bytes() {
    let mut data = [1, 2, 3, 4, 8, 6, 9, 7, 10, 20, 30, 40, 99, 98, 97, 96, 11, 12];
    mirror_frame_rows(&mut data, 3, 1, 16);
    assert_eq!(data, [10, 20, 30, 40, 8, 6, 9, 7, 1, 2, 3, 4, 99, 98, 97, 96, 11, 12]);
}

#[test]
fn flipping_twice_restores_the_entire_buffer() {
    for (width, height, stride) in [(37, 23, 192), (64, 64, 256), (350, 350, 1408), (700, 700, 2816)] {
        let original: Vec<_> = (0..height * stride + 11).map(|i| (i % 251) as u8).collect();
        let mut bytes = original.clone();
        mirror_frame_rows(&mut bytes, width, height, stride);
        for y in 0..height {
            let start = y * stride;
            let end = start + width * 4;
            assert_eq!(&bytes[start..start + 4], &original[end - 4..end]);
            assert_eq!(&bytes[end..start + stride], &original[end..start + stride]);
        }
        mirror_frame_rows(&mut bytes, width, height, stride);
        assert_eq!(bytes, original);
    }
}
