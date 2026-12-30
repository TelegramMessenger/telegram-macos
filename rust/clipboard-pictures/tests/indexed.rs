use telegram_clipboard_pictures::Bitmap;

const RED: [u8; 4] = [232, 12, 69, 255];
const BLUE: [u8; 4] = [5, 103, 255, 255];

fn dib(header: usize, width: i32, height: i32, bits: u16, used: u32, table: &[[u8; 4]], rows: &[u8]) -> Vec<u8> {
    let mut bytes = vec![0; header];
    bytes[..4].copy_from_slice(&(header as u32).to_le_bytes());
    bytes[4..8].copy_from_slice(&width.to_le_bytes());
    bytes[8..12].copy_from_slice(&height.to_le_bytes());
    bytes[12..14].copy_from_slice(&1u16.to_le_bytes());
    bytes[14..16].copy_from_slice(&bits.to_le_bytes());
    bytes[32..36].copy_from_slice(&used.to_le_bytes());
    for &[r, g, b, _] in table {
        bytes.extend_from_slice(&[b, g, r, 123]); // RGBQUAD's fourth byte is reserved, not alpha.
    }
    bytes.extend_from_slice(rows);
    bytes
}

fn rgba(bytes: &[u8]) -> Option<Vec<u8>> {
    Some(Bitmap::new(bytes, 1000)?.premultiplied_rgba())
}

#[test]
fn packed_rows_are_msb_first_and_padding_is_not_a_color() {
    for (depth, row1, row2) in [
        (1, [0b0101_1111, 222, 222, 222], [0b1011_1111, 222, 222, 222]),
        (4, [0x01, 0x0F, 222, 222], [0x10, 0x1F, 222, 222]),
        (8, [0, 1, 0, 222], [1, 0, 1, 222]),
    ] {
        for header in [40, 108, 124] {
            for height in [2i32, -2] {
                let rows = if height > 0 { [row2, row1] } else { [row1, row2] }.concat();
                let b = dib(header, 3, height, depth, 2, &[RED, BLUE], &rows);
                assert_eq!(rgba(&b), Some([RED, BLUE, RED, BLUE, RED, BLUE].concat()));
            }
        }
    }
}

#[test]
fn zero_count_means_full_table_and_palette_255_is_not_alpha() {
    for bits in [1u16, 4, 8] {
        let mut colors = vec![RED; 1 << bits];
        *colors.last_mut().unwrap() = BLUE;
        let b = dib(40, 1, 1, bits, 0, &colors, &[255; 4]);
        assert_eq!(rgba(&b), Some(BLUE.to_vec()));
    }
}

#[test]
fn scaled_indexed_pixels_are_averaged_after_applying_the_palette() {
    let b = dib(40, 2, -2, 4, 2, &[RED, BLUE], &[0x01, 255, 255, 255, 0x10, 255, 255, 255]);
    let image = Bitmap::new(&b, 1).unwrap();
    assert_eq!((image.width, image.height), (1, 1));
    assert_eq!(image.premultiplied_rgba(), [119, 58, 162, 255]);
}

#[test]
fn no_partial_picture_for_incomplete_palettes_rows_or_invalid_indices() {
    assert!(rgba(&dib(40, 1, 1, 4, 0, &[RED, BLUE], &[0; 4])).is_none());
    assert!(rgba(&dib(40, 1, 1, 1, 3, &[RED, BLUE, RED], &[0; 4])).is_none());
    let good = dib(40, 1, 1, 8, 1, &[RED], &[0; 4]);
    for end in 0..good.len() {
        assert!(rgba(&good[..end]).is_none());
    }
    for (bits, rows) in [(1, [128, 0, 0, 0]), (4, [16, 0, 0, 0]), (8, [1, 0, 0, 0])] {
        assert!(rgba(&dib(40, 1, 1, bits, 1, &[RED], &rows)).is_none());
    }
    for compression in [1u32, 2, 3, 6] {
        let mut b = good.clone();
        b[16..20].copy_from_slice(&compression.to_le_bytes());
        assert!(rgba(&b).is_none());
    }
}

#[test]
fn packed_source_is_bounded_even_when_the_destination_is_small() {
    // At one bit per pixel, a few MiB can describe hundreds of millions of input pixels.
    let rows = vec![0u8; 1024 * 4097];
    let accepted = dib(40, 8192, 4096, 1, 0, &[RED, BLUE], &rows[..1024 * 4096]);
    assert!(Bitmap::new(&accepted, 1).is_some());
    let over = dib(40, 8192, 4097, 1, 0, &[RED, BLUE], &rows);
    assert!(Bitmap::new(&over, 1).is_none());
}
