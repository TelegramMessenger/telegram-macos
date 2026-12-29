#![forbid(unsafe_code)]

use telegram_pixel_buffer::mirror_frame_rows;

#[test]
fn reverses_whole_pixels_in_each_row_and_keeps_padding() {
    let source = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26];
    let mut output = [0; 26];
    assert!(mirror_frame_rows(&source, &mut output, 3, 13));
    assert_eq!(output, [9, 10, 11, 12, 5, 6, 7, 8, 1, 2, 3, 4, 13, 22, 23, 24, 25, 18, 19, 20, 21, 14, 15, 16, 17, 26]);
}

#[test]
fn refuses_incomplete_rows_and_mismatched_buffers() {
    for (width, stride) in [(0, 8), (3, 8), (2, 0), (2, 9), (usize::MAX, 8)] {
        assert!(!mirror_frame_rows(&[0; 16], &mut [0; 16], width, stride));
    }
    assert!(!mirror_frame_rows(&[], &mut [], 2, 8));
    assert!(!mirror_frame_rows(&[0; 16], &mut [0; 8], 2, 8));
}

#[test]
fn two_reflections_restore_the_original_frame() {
    for (width, height, stride) in [(1, 2, 6), (37, 23, 192), (64, 64, 256), (350, 350, 1408), (700, 700, 2816)] {
        let original: Vec<_> = (0..height * stride).map(|i| (i % 251) as u8).collect();
        let mut reversed = vec![0; original.len()];
        let mut restored = vec![0; original.len()];
        assert!(mirror_frame_rows(&original, &mut reversed, width, stride));
        for y in 0..height {
            let row = y * stride;
            for x in 0..width {
                let dst = row + x * 4;
                let src = row + (width - 1 - x) * 4;
                assert_eq!(&reversed[dst..dst + 4], &original[src..src + 4], "pixel ({x}, {y}), width {width}");
            }
            let padding = row + width * 4..row + stride;
            assert_eq!(&reversed[padding.clone()], &original[padding], "padding in row {y}, width {width}");
        }
        assert!(mirror_frame_rows(&reversed, &mut restored, width, stride));
        assert_eq!(restored, original);
    }
}
