use telegram_png_pixels::header_channel_depth;

fn png_header(depth: u8) -> Vec<u8> {
    let mut bytes = vec![
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
    ];
    bytes.extend_from_slice(&[
        0x00, 0x00, 0x04, 0x00, 0x00, 0x00, 0x04, 0x00, depth, 0x06, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    ]);
    bytes
}

#[test]
fn reads_depth_from_header() {
    for depth in [1, 2, 4, 8, 16] {
        assert_eq!(header_channel_depth(&png_header(depth)), Some(depth));
    }
}

#[test]
fn rejects_non_png() {
    let mut jpeg = vec![0xFF, 0xD8, 0xFF];
    jpeg.resize(33, 0);
    assert_eq!(header_channel_depth(&jpeg), None);
    assert_eq!(header_channel_depth(&png_header(16)[..20]), None);
    assert_eq!(header_channel_depth(&png_header(7)), None);
}
