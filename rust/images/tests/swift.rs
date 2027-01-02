mod answers;

#[test]
fn answers_of_swift() {
    let recorded = include_str!("swift.txt");
    let mut count = 0;
    for line in recorded.lines() {
        let (input, expected) = line.split_once('\t').unwrap();
        assert_eq!(answers::answer(input), expected, "{}", &input[..input.len().min(80)]);
        count += 1;
    }
    assert!(count > 20);
}

use telegram_images::pdf_image::PdfImageHeader;

const IMAGE: PdfImageHeader = PdfImageHeader { width: 640, height: 480, bits_per_component: 8 };

#[test]
fn pdf_reads_libjpeg_and_openjpeg_headers() {
    let jpeg = answers::decode(
        "ffd8ffe000104a46494600010100000100010000ffdb004300100b0c0e0c0a100e0d0e1211101318281a181616183123251d283a333d3c3933383740485c4e404457453738506d51575f626768673e4d71797064785c656763ffc0000b080011002101011100ffc4001500010100000000000000000000000000000005ffc40014100100000000000000000000000000000000ffda0008010100003f00980000000fffd9",
    );
    let jp2 = answers::decode(
        "0000000c6a5020200d0a870a00000014667479706a703220000000006a7032200000002d6a70326800000016696864720000000d000000150001070700000000000f636f6c72010000000000110000009c6a703263ff4fff5100290000000000150000000d0000000000000000000000150000000d00000000000000000001070101ff52000c00000001000004040001ff5c00044040ff640025000143726561746564206279204f70656e4a5045472076657273696f6e20322e352e34ff90000a00000000002a0001ff93c7d432115054aff306660c0000000061212ff8f7280000000309097fffd9",
    );
    let deep = answers::decode(
        "0000000c6a5020200d0a870a00000014667479706a703220000000006a7032200000002d6a70326800000016696864720000000b0000001300010f0700000000000f636f6c7201000000000011000000a86a703263ff4fff5100290000000000130000000b0000000000000000000000130000000b000000000000000000010f0101ff52000c00000001000004040001ff5c00044080ff640025000143726561746564206279204f70656e4a5045472076657273696f6e20322e352e34ff90000a0000000000360001ff93cffc3090115054afc50daf16000000000309097fd21d4000000018484bff2c8800000000018484bfffd9",
    );
    let small = PdfImageHeader { width: 21, height: 13, bits_per_component: 8 };
    assert_eq!(PdfImageHeader::parse(&jpeg), Some(PdfImageHeader { width: 33, height: 17, bits_per_component: 8 }));
    assert_eq!(PdfImageHeader::parse(&jp2), Some(small));
    assert_eq!(PdfImageHeader::parse(&deep), Some(PdfImageHeader { width: 19, height: 11, bits_per_component: 16 }));
    let start = jp2.windows(4).position(|bytes| bytes == [0xff, 0x4f, 0xff, 0x51]).unwrap();
    assert_eq!(PdfImageHeader::parse(&jp2[start..]), Some(small));
    for file in [jpeg, jp2] {
        let padded = [&[1, 2, 3][..], &file].concat();
        assert_eq!(PdfImageHeader::parse(&padded[3..]), PdfImageHeader::parse(&file));
    }
}

const FRAME: &[u8] = &[0xff, 0xc0, 0, 17, 8, 1, 224, 2, 128, 3, 0xff, 0xd9, 0, 0xff, 0xd9, 0, 0xff, 0xd9, 0];

fn jpeg(segments: &[&[u8]]) -> Vec<u8> {
    [&[0xff, 0xd8][..], &segments.concat(), &[0xff, 0xda]].concat()
}

#[test]
fn pdf_jpeg_skips_segments_and_embedded_thumbnails() {
    let mut thumbnail = FRAME.to_vec();
    thumbnail[5..9].copy_from_slice(&[0, 9, 0, 9]);
    let photo = jpeg(&[
        &[0xff, 0xe1, 0, 25],
        &jpeg(&[&thumbnail]),
        &[0xff, 0xdb, 0, 3, 0, 0xff, 0xc4, 0, 3, 0, 0xff, 0xcc, 0, 3, 0],
        FRAME,
        &[0xff, 0xdd, 0, 4, 0, 8, 0xff, 0xfe, 0, 2],
    ]);
    for data in [
        photo,
        jpeg(&[&[0xff, 0xff], FRAME]),
        jpeg(&[&[1, 2, 3, 0xff, 0], FRAME, &[4]]),
        jpeg(&[&[0xff, 1, 0xff, 0xd0, 0xff, 0xd7], FRAME]),
    ] {
        assert_eq!(PdfImageHeader::parse(&data), Some(IMAGE));
    }
    for length in 0..=2 {
        assert_eq!(PdfImageHeader::parse(&jpeg(&[&[0xff, 0xe0, 0, length], FRAME])), Some(IMAGE));
    }
    let wide = jpeg(&[&[0xff, 0xc0, 0, 11, 12, 0, 1, 255, 255, 1, 0xff, 0xd9, 0]]);
    assert_eq!(PdfImageHeader::parse(&wide), Some(PdfImageHeader { width: 65535, height: 1, bits_per_component: 12 }));
}

#[test]
fn pdf_jpeg_requires_one_standalone_frame() {
    for marker in (0xc0..=0xcf).filter(|m| ![0xc4, 0xcc].contains(m)) {
        let mut frame = FRAME.to_vec();
        frame[1] = marker;
        let standalone = matches!(marker, 0xc0..=0xc3 | 0xc9..=0xcb);
        assert_eq!(PdfImageHeader::parse(&jpeg(&[&frame])), standalone.then_some(IMAGE), "{marker:x}");
    }
    for marker in [2, 0xbf, 0xd8, 0xd9, 0xde, 0xdf, 0xf0, 0xfd] {
        assert_eq!(PdfImageHeader::parse(&jpeg(&[FRAME, &[0xff, marker, 0, 3, 0]])), None);
    }
    for data in [
        jpeg(&[]),
        jpeg(&[FRAME, FRAME]),
        [&[0xff, 0xd8][..], FRAME].concat(),
        jpeg(&[&[0xff, 0xe0, 0, 200, 0, 0], FRAME]),
        jpeg(&[&[0xff, 0xc0, 0, 8, 8, 1, 224, 2, 128, 0]]),
    ] {
        assert_eq!(PdfImageHeader::parse(&data), None);
    }
    for (at, bytes) in [(7, &[0, 0][..]), (5, &[0, 0]), (4, &[0]), (4, &[33]), (3, &[16]), (3, &[18])] {
        let mut frame = FRAME.to_vec();
        frame[at..at + bytes.len()].copy_from_slice(bytes);
        assert_eq!(PdfImageHeader::parse(&jpeg(&[&frame])), None);
    }
}

fn jp2_box(kind: &[u8; 4], body: &[u8]) -> Vec<u8> {
    [&(body.len() as u32 + 8).to_be_bytes(), kind.as_slice(), body].concat()
}

fn jp2(boxes: &[&[u8]]) -> Vec<u8> {
    [jp2_box(b"jP  ", &[13, 10, 135, 10]), jp2_box(b"ftyp", b"jp2 "), boxes.concat()].concat()
}

fn header(width: u32, height: u32, depth: u8) -> Vec<u8> {
    let body = [&height.to_be_bytes()[..], &width.to_be_bytes(), &[0, 3, depth, 7, 0, 0]].concat();
    jp2_box(b"jp2h", &jp2_box(b"ihdr", &body))
}

fn stream(area: [u32; 4], depths: &[u8]) -> Vec<u8> {
    let mut data = vec![0xff, 0x4f, 0xff, 0x51, 0, 38 + 3 * depths.len() as u8, 0, 0];
    data.extend(area.into_iter().flat_map(u32::to_be_bytes));
    data.extend([0; 16]);
    data.extend((depths.len() as u16).to_be_bytes());
    data.extend(depths.iter().flat_map(|&depth| [depth, 1, 1]));
    data
}

const AREA: [u32; 4] = [640, 480, 0, 0];

#[test]
fn pdf_jp2_uses_the_larger_dimensions_and_depth() {
    let image = header(640, 480, 7);
    let code = jp2_box(b"jp2c", &stream(AREA, &[7; 3]));
    let mixed = jp2_box(b"jp2c", &stream(AREA, &[7, 0x8b, 3]));
    assert_eq!(PdfImageHeader::parse(&jp2(&[&image, &jp2_box(b"free", &[1, 2]), &code])), Some(IMAGE));
    assert_eq!(PdfImageHeader::parse(&jp2(&[&header(9, 9, 7), &code])), Some(IMAGE));
    let large = PdfImageHeader { width: 900, height: 700, bits_per_component: 16 };
    assert_eq!(PdfImageHeader::parse(&jp2(&[&header(900, 700, 15), &code])), Some(large));
    let deep = PdfImageHeader { bits_per_component: 12, ..IMAGE };
    assert_eq!(PdfImageHeader::parse(&jp2(&[&header(640, 480, 255), &mixed])), Some(deep));
    assert_eq!(PdfImageHeader::parse(&jp2(&[&header(640, 480, 0x8b), &code])), Some(deep));
    let cropped = PdfImageHeader { width: 500, height: 400, bits_per_component: 1 };
    assert_eq!(PdfImageHeader::parse(&stream([640, 480, 140, 80], &[0])), Some(cropped));
    let limit = PdfImageHeader { width: 65536, height: 65536, bits_per_component: 32 };
    assert_eq!(PdfImageHeader::parse(&stream([65536, 65536, 0, 0], &[31])), Some(limit));
}

#[test]
fn pdf_jp2_follows_box_lengths() {
    let image = header(640, 480, 7);
    let data = stream(AREA, &[7; 3]);
    let long = [b"\0\0\0\x01jp2c".as_slice(), &(data.len() as u64 + 16).to_be_bytes(), &data].concat();
    assert_eq!(PdfImageHeader::parse(&jp2(&[&image, &long])), Some(IMAGE));
    let code = jp2_box(b"jp2c", &data);
    for (length, expected) in [(0u32, Some(IMAGE)), (1 << 20, Some(IMAGE)), (12, None)] {
        let mut changed = code.clone();
        changed[..4].copy_from_slice(&length.to_be_bytes());
        assert_eq!(PdfImageHeader::parse(&jp2(&[&image, &changed])), expected);
    }
    let short = jp2_box(b"jp2h", &jp2_box(b"ihdr", &image[16..27]));
    assert_eq!(PdfImageHeader::parse(&jp2(&[&short, &code])), Some(IMAGE));
    for length in [2u32, 7, 0x7fff_ffff] {
        assert_eq!(PdfImageHeader::parse(&jp2(&[&image, &length.to_be_bytes(), b"free", &code])), None);
    }
    assert_eq!(PdfImageHeader::parse(&jp2(&[&image, b"\0\0\0\x01free", &(-16i64).to_be_bytes(), &code])), None);
}

#[test]
fn pdf_jp2_requires_one_usable_header_and_codestream() {
    let image = header(640, 480, 7);
    let data = stream(AREA, &[7; 3]);
    let code = jp2_box(b"jp2c", &data);
    let mut wrong = image.clone();
    wrong[12..16].copy_from_slice(b"colr");
    for file in [
        jp2(&[&image]),
        jp2(&[&code]),
        jp2(&[&code, &image]),
        jp2(&[&image, &image, &code]),
        jp2(&[&wrong, &code]),
        jp2(&[&header(0, 480, 7), &code]),
    ] {
        assert_eq!(PdfImageHeader::parse(&file), None);
    }
    let mut marker = data.clone();
    marker[3] = 0x52;
    let mut length = data;
    length[5] = 46;
    for broken in [
        marker,
        stream([640, 480, 640, 0], &[7; 3]),
        stream([640, 480, 0, 481], &[7; 3]),
        stream([65537, 480, 0, 0], &[7; 3]),
        stream([640, 65537, 0, 0], &[7; 3]),
        stream(AREA, &[]),
        stream(AREA, &[32]),
        length,
    ] {
        assert_eq!(PdfImageHeader::parse(&broken), None);
        assert_eq!(PdfImageHeader::parse(&jp2(&[&image, &jp2_box(b"jp2c", &broken)])), None);
    }
}

#[test]
fn pdf_image_rejects_every_truncation_and_bad_signature() {
    let mut photo = jpeg(&[&[0xff, 0xe0, 0, 4, 0, 0], FRAME]);
    let data = stream(AREA, &[7; 3]);
    let file = jp2(&[&header(640, 480, 7), &jp2_box(b"jp2c", &data)]);
    for bytes in [&photo, &data, &file] {
        assert_eq!(PdfImageHeader::parse(bytes), Some(IMAGE));
        for end in 0..bytes.len() {
            assert_eq!(PdfImageHeader::parse(&bytes[..end]), None, "{end} of {}", bytes.len());
        }
    }
    photo[1] = 0xd7;
    assert_eq!(PdfImageHeader::parse(&photo), None);
    for index in 0..12 {
        let mut damaged = file.clone();
        damaged[index] ^= 1;
        assert_eq!(PdfImageHeader::parse(&damaged), None, "{index}");
    }
    assert_eq!(PdfImageHeader::parse(b"\x89PNG\r\n\x1a\n"), None);
    assert_eq!(PdfImageHeader::parse(b"%PDF-1.7"), None);
}

use telegram_images::picture_header::FileHeader;

fn photo(marker: u8, before: &[u8]) -> Vec<u8> {
    let mut data = vec![0xff, 0xd8];
    data.extend(before);
    data.extend([0xff, marker, 0, 11, 8, 1, 0, 2, 0, 1, 0, 0x11, 0, 0xff, 0xda, 0, 5, 1, 0, 0]);
    data
}

fn exif(value: u8, kind: u8, offset: u8, count: u8) -> Vec<u8> {
    let mut bytes = b"\xff\xe1\0\x2aExif\0\0MM\0*\0\0\0".to_vec();
    bytes.extend([
        offset, 0, 2, 1, 0x0f, 0, 2, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0x12, 0, kind, 0, 0, 0, count, 0, value, 0, 0,
    ]);
    bytes
}

#[test]
fn picture_jpeg_orientation_and_frame_refusals() {
    let plain = FileHeader::parse(&photo(0xc0, &[])).unwrap();
    assert_eq!((plain.width, plain.height, plain.orientation), (512, 256, 1));
    assert!(!plain.has_alpha && !plain.is_animated);
    assert!(FileHeader::parse(&photo(0xc2, &[])).is_some());
    for value in 1..=8 {
        let image = photo(0xc0, &exif(value, 3, 8, 1));
        assert_eq!(FileHeader::parse(&image).unwrap().orientation, i64::from(value));
    }
    for segment in
        [exif(0, 3, 8, 1), exif(9, 3, 8, 1), exif(6, 4, 8, 1), exif(6, 3, 8, 2), exif(6, 3, 7, 1), exif(6, 3, 200, 1)]
    {
        assert_eq!(FileHeader::parse(&photo(0xc0, &segment)).unwrap().orientation, 1);
    }
    for pair in [
        [exif(3, 3, 8, 1), exif(6, 3, 8, 1)].concat(),
        [b"\xff\xe1\0\x0bhttp://ns".to_vec(), exif(3, 3, 8, 1)].concat(),
    ] {
        assert_eq!(FileHeader::parse(&photo(0xc0, &pair)).unwrap().orientation, 3);
    }
    for marker in [0xc3, 0xc5, 0xc9, 0xcd, 0xcf] {
        assert!(FileHeader::parse(&photo(marker, &[])).is_none());
    }
    for marker in [1, 0xd0, 0xd7, 0xd8, 0xd9] {
        assert!(FileHeader::parse(&photo(0xc0, &[0xff, marker])).is_none());
    }
    for before in
        [&[0xff, 0xc0, 0, 11, 8, 1, 0, 1, 0, 1, 0, 0x11, 0][..], &[0xff, 0xe0, 0, 1], &[0xff, 0xe0, 0xff, 0xff]]
    {
        assert!(FileHeader::parse(&photo(0xc0, before)).is_none());
    }
}

fn png_and_webp() -> [Vec<u8>; 3] {
    let png = answers::decode(
        "89504e470d0a1a0a0000000d49484452000000400000002008020000002dffe9d30000001a6558496649492a0008000000010012010300010000000800000000000000a2c2031b000000414944415478daedd7c10d00300803b1d0fd77a653a052c9b700f22f5467b61a3e70f27900000000000000000000efaa6476b0b77f00000000000000000000606b172092053b2f8f13df0000000049454e44ae426082",
    );
    let lossless = answers::decode(
        "5249464638000000574542505650384c2c0000002f3fc007101f201048de1f3a8df9171014fc1fdd0046640f804880c4939ef4a4894c8de8ff040c8bbe82475f",
    );
    let lossy = answers::decode("52494646800000005745425056503820740000003006009d012a400020003e2d10");
    [png, lossy, lossless]
}

#[test]
fn picture_png_and_webp_flags() {
    let [png, lossy, lossless] = png_and_webp();
    let animated = answers::decode("524946464201000057454250565038580a000000020000003f00001f0000414e49");
    let image = FileHeader::parse(&png).unwrap();
    assert_eq!((image.width, image.height, image.orientation), (64, 32, 8));
    assert!(!image.has_alpha);
    for (data, alpha, movie) in [(lossless, true, false), (lossy, false, false), (animated, false, true)] {
        let image = FileHeader::parse(&data).unwrap();
        assert_eq!((image.width, image.height, image.orientation), (64, 32, 1));
        assert_eq!((image.has_alpha, image.is_animated), (alpha, movie));
    }
}

#[test]
fn picture_header_prefixes_and_foreign_data() {
    let jpeg = photo(0xc0, &exif(6, 3, 8, 1));
    let [mut png, mut lossy, lossless] = png_and_webp();
    let pixels = png.windows(4).position(|chunk| chunk == b"IDAT").unwrap() + 4;
    for (data, end) in [(&jpeg, jpeg.len() - 5), (&png, pixels), (&lossy, 30), (&lossless, 25)] {
        for length in 0..end {
            assert_eq!(FileHeader::parse(&data[..length]), None, "{length} of {end}");
        }
        let header = FileHeader::parse(data).unwrap();
        assert_eq!(FileHeader::parse(&data[..end]), Some(header));
        let padded = [&[0, 0][..], data].concat();
        assert!(FileHeader::parse(&padded[2..]).is_some());
    }
    for (width, height) in [(10000, 10000), (10001, 10000), (65537, 1), (0, 32), (u32::MAX, u32::MAX)] {
        png[16..24].copy_from_slice(&[width.to_be_bytes(), height.to_be_bytes()].concat());
        assert_eq!(FileHeader::parse(&png).is_some(), width == 10000);
    }
    lossy[4..8].copy_from_slice(b"ftyp");
    let mut long = b"\xff\xd8\xff\xe0ftyp".to_vec();
    long.extend([0; 0x6670]);
    long.extend(&jpeg[2..]);
    for data in
        [&lossy[..], &long, b"", b"GIF89a", b"%PDF-1.7", b"RIFF\0\0\0\0WAVEfmt ", b"RIFF\0\0\0\0WEBPALPH\0\0\0\0"]
    {
        assert_eq!(FileHeader::parse(data), None);
    }
}

#[test]
fn picture_empty_exif_precedes_png_orientation() {
    let [png, _, _] = png_and_webp();
    let empty = [&png[..33], b"\0\0\0\0eXIf\0\0\0\0", &png[33..]].concat();
    assert_eq!(FileHeader::parse(&empty).unwrap().orientation, 1);
}

#[test]
fn heif_tile_start_codes_and_grain() {
    use telegram_images::bitstream::holds_one_picture;
    use telegram_images::heif::Picture;

    let turned = include_bytes!("../../../packages/ImageDecodeXPC/Tests/ImageDecodeHEIFTests/Samples/p3-turned.heic");
    let small = include_bytes!("../../../packages/ImageDecodeXPC/Tests/ImageDecodeHEIFTests/Samples/small-cell.heic");
    let honest = Picture::parse(turned).unwrap();
    let large = Picture::parse(small).unwrap();
    let coded = &large.colour.pictures[0];
    let tile: Vec<_> = large.extents(coded).iter().flat_map(|range| small[range.clone()].iter().copied()).collect();
    let mut filler = vec![0x4c, 0x01, 0xff];
    for set in [
        "40010c01ffff01600000030090000003000003005d959409",
        "42010101600000030090000003000003005da0020080301c03c300b0e595952930bc05a02000000300200000030321",
        "4401c0718312",
    ] {
        filler.extend([0, 0, 1]);
        filler.extend(answers::decode(set));
    }
    let mut data = vec![0, 0, 0, filler.len() as u8];
    data.extend(filler);
    data.extend(&tile);
    assert!(!holds_one_picture(false, &turned[honest.colour.pictures[0].configuration.clone()], &data));
    let grain = [0, 0, 0, 11, 0x4e, 0x01, 0x13, 0x06, 0x00, 0x20, 0x00, 0x00, 0xff, 0xa0, 0x80];
    assert!(holds_one_picture(false, &small[coded.configuration.clone()], &[&grain[..], &tile].concat()));
}
