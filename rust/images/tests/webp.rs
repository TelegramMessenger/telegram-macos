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

#[test]
fn gif_versions_and_webp_frame_limits() {
    for version in [b"GIF87a", b"GIF89a"] {
        let bytes = [version.as_slice(), &[64, 1, 240, 0]].concat();
        let gif = FileHeader::parse(&bytes).unwrap();
        assert_eq!((gif.width, gif.height), (320, 240));
        assert_eq!(gif.kind, telegram_images::picture_header::Kind::Gif);
        assert!(gif.is_animated);
        assert!(FileHeader::parse(&bytes[..9]).is_none());
    }
    assert!(FileHeader::parse(b"GIF88a\x40\x01\xf0\0").is_none());
    let film = |milliseconds: &[u16]| {
        let mut body = b"WEBP".to_vec();
        body.extend(chunk(b"VP8X", &[2, 0, 0, 0, 63, 0, 0, 31, 0, 0]));
        for time in milliseconds {
            let mut frame = [0; 16];
            frame[12..14].copy_from_slice(&time.to_le_bytes());
            body.extend(chunk(b"ANMF", &frame));
        }
        chunk(b"RIFF", &body)
    };
    let webp = FileHeader::parse(&film(&[40, 1, 1000])).unwrap();
    assert_eq!(webp.frame_durations, [0.04, 0.001, 1.0]);
    assert!(webp.is_animated);
    assert_eq!(webp.largest_frame_bytes, 16);
    assert_eq!(webp.animation_overhead(), Some(64 * 32 * 20));
    let overhead = |times: &[u16]| FileHeader::parse(&film(times)).unwrap().animation_overhead();
    assert_eq!(overhead(&[500; 600]), Some(40960));
    assert_eq!(overhead(&[40; 601]), None);
    assert_eq!(overhead(&[501; 600]), None);
    assert_eq!(overhead(&[60000, 60000, 60000, 60000, 59950, 10]), None);
    assert_eq!(overhead(&[60000, 60000, 60000, 60000, 59950, 11]), Some(40960));
    assert_eq!(FileHeader::parse(&film(&[40; 4096])).unwrap().frame_durations.len(), 4096);
    assert!(FileHeader::parse(&film(&[40; 4097])).is_none());
}

#[test]
fn webp_picture_must_fit_canvas_and_chunk() {
    let file = |picture: &[u8]| {
        let mut data = b"RIFF".to_vec();
        data.extend(((22 + picture.len()) as u32).to_le_bytes());
        data.extend(b"WEBP");
        data.extend(chunk(b"VP8X", &[8, 0, 0, 0, 63, 0, 0, 31, 0, 0]));
        data.extend(picture);
        data
    };
    let lossy = |width, height, length| {
        let mut data = b"VP8 ".to_vec();
        data.extend([length, 0, 0, 0, 0x30, 0, 0, 0x9d, 1, 0x2a, width, 0, height, 0]);
        data
    };
    let lossless = |width: u32, height: u32, length, signature| {
        let mut data = b"VP8L".to_vec();
        data.extend([length, 0, 0, 0, signature]);
        data.extend(((width - 1) | ((height - 1) << 14)).to_le_bytes());
        data
    };
    let vp8 = lossy(64, 32, 10);
    let vp8l = lossless(64, 32, 5, 0x2f);
    assert!(!FileHeader::parse(&file(&vp8)).unwrap().is_animated);
    assert!(!FileHeader::parse(&file(&vp8l)).unwrap().is_animated);
    let movie = [vp8.as_slice(), b"ANMF\0\0\0\0"].concat();
    assert!(FileHeader::parse(&file(&movie)).unwrap().is_animated);
    for bad in [
        lossy(65, 32, 10),
        lossy(64, 33, 10),
        [vp8, lossy(16, 16, 10)].concat(),
        lossy(64, 32, 9),
        lossy(64, 32, 11),
        lossy(65, 32, 200),
        lossless(65, 32, 5, 0x2f),
        lossless(64, 33, 5, 0x2f),
        lossless(16384, 16384, 5, 0x2f),
        [vp8l, lossless(16, 16, 5, 0x2f)].concat(),
        lossless(64, 32, 4, 0x2f),
        lossless(64, 32, 5, 0x2e),
    ] {
        assert!(FileHeader::parse(&file(&bad)).is_none(), "{bad:?}");
    }
}

#[test]
fn truncated_exif_after_padded_canvas_is_refused() {
    for extra in 0..=2 {
        let mut canvas = vec![8, 0, 0, 0, 63, 0, 0, 31, 0, 0];
        canvas.resize(10 + extra, 0);
        let mut body = b"WEBP".to_vec();
        body.extend(chunk(b"VP8X", &canvas));
        body.extend(chunk(b"ALPH", &[9]));
        body.extend(chunk(b"EXIF", b"II"));
        let mut file = chunk(b"RIFF", &body);
        assert!(FileHeader::parse(&file).is_some());
        file.pop();
        assert_eq!(FileHeader::parse(&file), None);
    }
}

#[test]
fn animation_reservation_keeps_opening_and_conversion_separate() {
    use telegram_images::picture_header::retained_animation_bytes;
    let gif = FileHeader::parse(b"GIF89a\x04\x00\x04\x00").unwrap();
    let opening = gif.animation_overhead().unwrap();
    assert_eq!(opening, (32 << 20) + 64);
    let retained = 65536 + 2000 + 16 * 8 + (32 << 20);
    let required = 1000 + 65536 + 2000 + opening + retained + 16 * 12;
    let gif_bytes = |limit| retained_animation_bytes(4, 4, 700, false, 1000, opening, limit, 0);
    assert_eq!(gif_bytes(required), Some(retained));
    assert_eq!(gif_bytes(required - 1), None);
    let webp = |count, limit, side| retained_animation_bytes(1024, 1024, count, true, 1000, 20 << 20, limit, side);
    let retained = 65536 + 2000 + (16 << 20) + (256 << 20);
    assert_eq!(webp(64, 512 << 20, 0), Some(retained));
    assert_eq!(webp(65, 512 << 20, 0), None);
    let convert = |side| retained_animation_bytes(1024, 1024, 2, true, 1000, 0, 45 << 20, side);
    assert!(convert(128).is_some());
    assert!(convert(1024).is_none());
    assert_eq!(retained_animation_bytes(1, 1, 1, false, i64::MAX, 0, i64::MAX, 0), None);
}
