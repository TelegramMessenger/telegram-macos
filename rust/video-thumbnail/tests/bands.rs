#![forbid(unsafe_code)]

use telegram_video_thumbnail::{Color, Format, Frame, Shown, thumbnail};

#[test]
fn odd_hdr_thumbnail_uses_the_right_chroma_row_across_bands() {
    let image = |width: usize, height: usize| {
        let format = Format::VideoRange;
        let mut bytes = vec![128; format.byte_count(width, height).unwrap()];
        for (i, row) in bytes[width * height..].chunks_mut(width.div_ceil(2) * 2).enumerate() {
            row.fill(if i.is_multiple_of(2) { 96 } else { 160 });
        }
        let color = Color { matrix: 3, primaries: 3, transfer: 3 };
        let frame = Frame::new(format, width, height, &bytes, color).unwrap();
        let shown = Shown { width, height, sample_aspect_ratio: 1.0, matrix: Some([1.0, 0.0, 0.0, 1.0]) };
        thumbnail(&frame, &shown, width as f64, height as f64).unwrap().bgra
    };
    let expected = image(1, 4);
    let result = image(801, 451);
    for (i, row) in result.as_chunks::<{ 801 * 4 }>().0.iter().enumerate() {
        let pixel = &expected.as_chunks::<4>().0[i % 4];
        assert!(row.as_chunks::<4>().0.iter().all(|p| p == pixel));
    }
}
