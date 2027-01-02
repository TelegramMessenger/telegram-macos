use telegram_images::picture_header::FileHeader;

fn chunk(name: &[u8; 4], body: &[u8]) -> Vec<u8> {
    let mut out = (body.len() as u32).to_be_bytes().to_vec();
    out.extend(name);
    out.extend(body);
    out.extend([0; 4]);
    out
}

fn exif(orientation: u8) -> Vec<u8> {
    let mut body = b"MM\0*\0\0\0\x08\0\x01\x01\x12\0\x03\0\0\0\x01\0".to_vec();
    body.extend([orientation, 0, 0, 0, 0, 0]);
    body
}

fn png(before_data: &[Vec<u8>], after_data: &[Vec<u8>]) -> Vec<u8> {
    let mut out = b"\x89PNG\r\n\x1a\n".to_vec();
    out.extend(chunk(b"IHDR", &[0, 0, 0, 4, 0, 0, 0, 3, 8, 2, 0, 0, 0]));
    before_data.iter().for_each(|piece| out.extend(piece));
    out.extend(chunk(b"IDAT", &[0x78, 0x9c, 0x63, 0, 0]));
    out.extend(chunk(b"IDAT", &[1, 2, 3]));
    after_data.iter().for_each(|piece| out.extend(piece));
    out.extend(chunk(b"IEND", &[]));
    out
}

#[test]
fn png_exif_written_after_the_pixels_is_found() {
    // libpng writes the eXIf chunk in png_write_end, after the IDAT chunks, and PNG 1.5 allows it there.
    let data = png(&[], &[chunk(b"eXIf", &exif(6))]);
    let header = FileHeader::parse(&data).unwrap();
    assert_eq!((header.width, header.height, header.orientation), (4, 3, 6));
    assert_eq!(&data[header.exif_blocks()[0]..][..2], b"MM");
}

#[test]
fn png_exif_before_the_pixels_still_wins() {
    let data = png(&[chunk(b"eXIf", &exif(3))], &[chunk(b"eXIf", &exif(8))]);
    let header = FileHeader::parse(&data).unwrap();
    assert_eq!(header.orientation, 3);
    assert_eq!(header.exif_blocks().len(), 2);
}

#[test]
fn png_cut_inside_the_pixels_is_still_a_picture() {
    let data = png(&[], &[]);
    assert!(FileHeader::parse(&data[..data.len() - 20]).is_some());
}

#[test]
fn png_exif_with_the_jpeg_marker_in_front_keeps_its_rotation() {
    let prefixed = [&b"Exif\0\0"[..], &exif(6)].concat();
    let data = png(&[chunk(b"eXIf", &prefixed)], &[]);
    let header = FileHeader::parse(&data).unwrap();
    assert_eq!(header.orientation, 6);
    assert_eq!(&data[header.exif_blocks()[0]..][..4], b"Exif");
    let data = png(&[chunk(b"eXIf", b"Exif\0\0")], &[]);
    assert_eq!(FileHeader::parse(&data).unwrap().orientation, 1);
}
