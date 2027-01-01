use telegram_images::picture_header::FileHeader;

fn chunk(name: &[u8; 4], body: &[u8]) -> Vec<u8> {
    let mut out = name.to_vec();
    out.extend((body.len() as u32).to_le_bytes());
    out.extend(body);
    out.resize(out.len() + body.len() % 2, 0);
    out
}

fn webp_body() -> Vec<u8> {
    let mut body = b"WEBP".to_vec();
    body.extend(chunk(b"VP8X", &[0x08, 0, 0, 0, 63, 0, 0, 47, 0, 0]));
    body.extend(chunk(b"VP8 ", &[0, 0, 0, 0x9d, 0x01, 0x2a, 64, 0, 48, 0]));
    body
}

fn webp(orientations: &[u16]) -> Vec<u8> {
    let mut body = webp_body();
    for orientation in orientations {
        let mut exif = b"MM\0*\0\0\0\x08\0\x01\x01\x12\0\x03\0\0\0\x01".to_vec();
        exif.extend(orientation.to_be_bytes());
        exif.extend([0; 6]);
        body.extend(chunk(b"EXIF", &exif));
    }
    chunk(b"RIFF", &body)
}

#[test]
fn webp_orientation_with_exif_prefix() {
    let mut body = webp_body();
    let exif = b"Exif\0\0II*\0\x08\0\0\0\x01\0\x12\x01\x03\0\x01\0\0\0\x06\0\0\0\0\0\0\0";
    body.extend(chunk(b"EXIF", exif));
    let data = chunk(b"RIFF", &body);
    let header = FileHeader::parse(&data).unwrap();
    assert_eq!(header.orientation, 6);
    assert_eq!(&data[header.exif_blocks()[0]..], exif);
}

#[test]
fn webp_orientation_is_read() {
    for orientation in 1..=8 {
        let header = FileHeader::parse(&webp(&[orientation])).unwrap();
        assert_eq!((header.width, header.height, header.orientation), (64, 48, i64::from(orientation)));
    }
    assert_eq!(FileHeader::parse(&webp(&[])).unwrap().orientation, 1);
    assert_eq!(FileHeader::parse(&webp(&[6, 3])).unwrap().orientation, 6);
}
