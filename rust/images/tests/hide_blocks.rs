use telegram_images::picture_header::FileHeader;

const TURNED_PNG: &[u8] = &[
    0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00,
    0x40, 0x00, 0x00, 0x00, 0x20, 0x08, 0x02, 0x00, 0x00, 0x00, 0x2d, 0xff, 0xe9, 0xd3, 0x00, 0x00, 0x00, 0x1a, 0x65,
    0x58, 0x49, 0x66, 0x49, 0x49, 0x2a, 0x00, 0x08, 0x00, 0x00, 0x00, 0x01, 0x00, 0x12, 0x01, 0x03, 0x00, 0x01, 0x00,
    0x00, 0x00, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xa2, 0xc2, 0x03, 0x1b, 0x00, 0x00, 0x00, 0x41, 0x49,
    0x44, 0x41, 0x54, 0x78, 0xda, 0xed, 0xd7, 0xc1, 0x0d, 0x00, 0x30, 0x08, 0x03, 0xb1, 0xd0, 0xfd, 0x77, 0xa6, 0x53,
    0xa0, 0x52, 0xc9, 0xb7, 0x00, 0xf2, 0x2f, 0x54, 0x67, 0xb6, 0x1a, 0x3e, 0x70, 0xf2, 0x79, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xef, 0xaa, 0x64, 0x76, 0xb0, 0xb7, 0x7f, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x60, 0x6b, 0x17, 0x20, 0x92, 0x05, 0x3b, 0x2f, 0x8f, 0x13, 0xdf, 0x00, 0x00, 0x00, 0x00,
    0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
];

fn jpeg_segment(marker: u8, body: &[u8]) -> Vec<u8> {
    let mut out = vec![0xff, marker];
    out.extend(((body.len() + 2) as u16).to_be_bytes());
    out.extend(body);
    out
}

fn jpeg(before: &[u8]) -> Vec<u8> {
    let mut out = vec![0xff, 0xd8];
    out.extend(before);
    out.extend(jpeg_segment(0xc0, &[8, 1, 0, 2, 0, 1, 0, 0x11, 0]));
    out.extend(jpeg_segment(0xda, &[1, 0, 0]));
    out
}

fn exif(value: u8) -> Vec<u8> {
    let mut body = b"Exif".to_vec();
    body.extend([
        0, 0, 0x4d, 0x4d, 0, 42, 0, 0, 0, 8, 0, 2, 1, 0x0f, 0, 2, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0x12, 0, 3, 0, 0, 0, 1, 0,
        value, 0, 0,
    ]);
    jpeg_segment(0xe1, &body)
}

fn webp(canvas: &[u8], chunks: &[u8]) -> Vec<u8> {
    let mut out = b"RIFF".to_vec();
    out.push((8 + canvas.len() + chunks.len()) as u8);
    out.extend([0, 0, 0]);
    out.extend(b"WEBPVP8X");
    out.extend(canvas);
    out.extend(chunks);
    out
}

fn hidden(data: &[u8], except_first_exif: bool) -> Vec<usize> {
    let mut bytes = data.to_vec();
    FileHeader::parse(data).unwrap().hide_blocks(&mut bytes, except_first_exif);
    let changed: Vec<usize> =
        data.iter().zip(&bytes).enumerate().filter(|(_, (a, b))| a != b).map(|(i, _)| i).collect();
    assert!(changed.iter().all(|&i| bytes[i] == 0));
    changed
}

#[test]
fn hides_blocks() {
    let other = jpeg_segment(0xe1, b"http://ns");
    let first_exif = exif(6);
    let second_exif = exif(3);
    let two = jpeg(&[other.as_slice(), first_exif.as_slice(), second_exif.as_slice()].concat());
    let first = 2 + other.len() + 4;
    assert_eq!(hidden(&two, false), [first, first + first_exif.len()]);
    let shifted = [vec![0, 0], two.clone()].concat();
    assert_eq!(hidden(&shifted[2..], false), [first, first + first_exif.len()]);
    assert_eq!(hidden(&two, true), [first + first_exif.len()]);
    assert_eq!(hidden(&jpeg(&other), false), Vec::<usize>::new());

    let start = TURNED_PNG.windows(4).position(|w| w == b"eXIf").unwrap() + 4;
    assert_eq!(hidden(TURNED_PNG, false), [start]);
    let empty = [&TURNED_PNG[..33], &[0, 0, 0, 0], b"eXIf", &[0, 0, 0, 0], &TURNED_PNG[33..]].concat();
    assert_eq!(hidden(&empty, false), [start + 12]);

    for extra in 0..=2_u8 {
        let mut canvas = vec![10 + extra, 0, 0, 0, 8, 0, 0, 0, 63, 0, 0, 31, 0, 0];
        canvas.resize(canvas.len() + usize::from(extra + extra % 2), 0);
        let chunks = [b"ALPH".as_slice(), &[1, 0, 0, 0, 9, 0], b"EXIF", &[2, 0, 0, 0, 0x49, 0x49]].concat();
        let file = webp(&canvas, &chunks);
        assert_eq!(hidden(&file, false), [file.len() - 2]);
        for after in [
            vec![0; 3],
            vec![0; 40],
            [b"EXIF".as_slice(), &[2, 0, 0, 0, 0x49, 0x49]].concat(),
            [b"EXIF".as_slice(), &[0, 0, 0, 0x30, 0x49, 0x49]].concat(),
        ] {
            let mut bytes = [file.as_slice(), after.as_slice()].concat();
            FileHeader::parse(&bytes).unwrap().hide_blocks(&mut bytes, true);
            assert_eq!(bytes, file);
        }
    }

    for (length, offsets) in [(4096_usize, vec![]), (4097, vec![41])] {
        let mut profile = TURNED_PNG[..33].to_vec();
        profile.extend([(0), 0, (length >> 8) as u8, (length & 0xff) as u8]);
        profile.extend(b"iCCP");
        profile.extend(vec![0x78; length + 4]);
        profile.extend(&TURNED_PNG[33..]);
        assert_eq!(hidden(&profile, true), offsets);
    }
}
