use telegram_png_pixels::decode;

fn stored(input: &[u8], expected: usize) -> Option<Vec<u8>> {
    let ([0x78, 1, 1, lo, hi, a, b], rest) = input.split_first_chunk::<7>()? else { return None };
    if u16::from_le_bytes([*lo, *hi]) as usize != expected || [*a, *b] != [!*lo, !*hi] {
        return None;
    }
    let (raw, check) = rest.split_at_checked(expected)?;
    let (a, b) = raw.iter().fold((1u32, 0u32), |(a, b), &v| {
        let a = (a + u32::from(v)) % 65521;
        (a, (b + a) % 65521)
    });
    (check == (b << 16 | a).to_be_bytes()).then(|| raw.to_vec())
}

fn word(bytes: &mut &[u8]) -> usize {
    let (n, rest) = bytes.split_first_chunk::<4>().unwrap();
    *bytes = rest;
    u32::from_be_bytes(*n) as usize
}

#[test]
fn same_pixels_and_refusals_as_swift() {
    let mut bytes = &include_bytes!("swift.bin")[..];
    let mut cuts = 0;
    for case in 0..244 {
        let n = word(&mut bytes);
        let (png, rest) = bytes.split_at(n);
        bytes = rest;
        let width = word(&mut bytes);
        let height = word(&mut bytes);
        let read = |file: &[u8]| decode(file, 1 << 24, None, |_| true, stored);
        let result = read(png);
        if width == 0 {
            assert!(result.is_none(), "case {case}");
            continue;
        }
        let picture = result.unwrap_or_else(|| panic!("case {case}"));
        assert_eq!((picture.width, picture.height), (width, height), "case {case}");
        let (pixels, rest) = bytes.split_at(width * height * 4);
        bytes = rest;
        assert_eq!(picture.rgba, pixels, "case {case}");
        if n <= 120 {
            for end in 0..n {
                assert!(read(&png[..end]).is_none(), "case {case} cut at {end}");
                cuts += 1;
            }
        }
    }
    assert!(bytes.is_empty());
    assert_eq!(cuts, 5645);
}

fn gray(width: u32, height: u32) -> Vec<u8> {
    let mut bytes = &include_bytes!("swift.bin")[..];
    let length = word(&mut bytes);
    let mut file = bytes[..length].to_vec();
    file[16..20].copy_from_slice(&width.to_be_bytes());
    file[20..24].copy_from_slice(&height.to_be_bytes());
    let crc = telegram_zip_archive::crc32(0, &file[12..29]);
    file[29..33].copy_from_slice(&crc.to_be_bytes());
    file
}

#[test]
fn dimensions_and_budget_before_inflate() {
    for (w, h) in [(0, 1), (1, 0), (8193, 1), (1, 8193), (4096, 4097)] {
        assert!(decode(&gray(w, h), 1 << 24, None, |_| panic!(), stored).is_none());
    }
    for (w, h) in [(8192, 1), (1, 8192)] {
        let n = w * h;
        let result = decode(
            &gray(w, h),
            n as usize,
            Some((w as usize, h as usize)),
            |count| count == 8192,
            |_, size| Some(vec![0; size]),
        )
        .unwrap();
        assert_eq!(result.rgba.len(), 8192 * 4);
        assert!(result.rgba.iter().all(|&byte| byte == 0));
    }
    let file = gray(4096, 4096);
    let mut asked = 0;
    assert!(
        decode(
            &file,
            1 << 24,
            None,
            |count| {
                asked = count;
                false
            },
            |_, _| panic!()
        )
        .is_none()
    );
    assert_eq!(asked, 1 << 24);
    let file = gray(1, 1);
    assert!(decode(&file, 0, None, |_| panic!(), stored).is_none());
    for frame in [(2, 1), (1, 2)] {
        assert!(decode(&file, 1, Some(frame), |_| panic!(), stored).is_none());
    }
    assert!(decode(&file, 1, Some((1, 1)), |_| true, stored).is_some());
}

#[test]
fn exact_inflated_length() {
    for size in [1, 3] {
        assert!(decode(&gray(1, 1), 1, None, |_| true, |_, _| Some(vec![0; size])).is_none());
    }
}

#[test]
fn split_data_and_previous_row_before_premultiplication() {
    let mut png = gray(1, 2);
    png.truncate(33);
    png[24..26].copy_from_slice(&[8, 6]);
    let crc = telegram_zip_archive::crc32(0, &png[12..29]);
    png[29..33].copy_from_slice(&crc.to_be_bytes());
    for bytes in [b"IDATa".as_slice(), b"IDAT", b"IDATbc", b"IEND"] {
        png.extend_from_slice(&((bytes.len() - 4) as u32).to_be_bytes());
        png.extend_from_slice(bytes);
        png.extend_from_slice(&telegram_zip_archive::crc32(0, bytes).to_be_bytes());
    }
    let raw = vec![0, 100, 50, 20, 0, 2, 1, 2, 3, 255];
    let start = raw.as_ptr();
    let pixels = telegram_png_pixels::decode_chunks(
        &png,
        2,
        None,
        |_| true,
        |chunks, expected| {
            assert_eq!(expected, raw.len());
            assert_eq!(chunks.collect::<Vec<_>>(), [b"a".as_slice(), b"", b"bc"]);
            Some(raw)
        },
    )
    .unwrap();
    assert_eq!(pixels.rgba.as_ptr(), start);
    assert_eq!(pixels.rgba, [0, 0, 0, 0, 101, 52, 23, 255]);
}
