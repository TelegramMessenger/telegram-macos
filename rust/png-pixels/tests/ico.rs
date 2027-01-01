use telegram_png_pixels::ico::{decode, frame_count};

fn stored(input: &[u8], expected: usize) -> Option<Vec<u8>> {
    let ([0x78, 1, 1, lo, hi, a, b], rest) = input.split_first_chunk::<7>()? else { return None };
    if u16::from_le_bytes([*lo, *hi]) as usize != expected || [*a, *b] != [!*lo, !*hi] {
        return None;
    }
    let (raw, check) = rest.split_at_checked(expected)?;
    let (s1, s2) = raw.iter().fold((1u32, 0u32), |(a, b), &v| {
        let a = (a + u32::from(v)) % 65521;
        (a, (b + a) % 65521)
    });
    (check == (s2 << 16 | s1).to_be_bytes()).then(|| raw.to_vec())
}

fn read_u32(bytes: &mut &[u8]) -> u32 {
    let (raw, rest) = bytes.split_first_chunk::<4>().unwrap();
    *bytes = rest;
    u32::from_le_bytes(*raw)
}

fn read_f64(bytes: &mut &[u8]) -> f64 {
    let (raw, rest) = bytes.split_first_chunk::<8>().unwrap();
    *bytes = rest;
    f64::from_le_bytes(*raw)
}

fn dib32(width: u32, height: u32, pixels: &[u8], mask: &[u8]) -> Vec<u8> {
    let mut out = Vec::new();
    out.extend_from_slice(&40u32.to_le_bytes());
    out.extend_from_slice(&width.to_le_bytes());
    out.extend_from_slice(&(height * 2).to_le_bytes());
    out.extend_from_slice(&1u16.to_le_bytes());
    out.extend_from_slice(&32u16.to_le_bytes());
    out.extend_from_slice(&[0u8; 24]);
    out.extend_from_slice(pixels);
    out.extend_from_slice(mask);
    out
}

fn pack_ico(entries: &[(u8, u8, u16, &[u8])]) -> Vec<u8> {
    let mut out = vec![0, 0, 1, 0];
    out.extend_from_slice(&(entries.len() as u16).to_le_bytes());
    let mut offset = (6 + entries.len() * 16) as u32;
    for &(w, h, depth, payload) in entries {
        out.extend_from_slice(&[w, h, 0, 0, 1, 0]);
        out.extend_from_slice(&depth.to_le_bytes());
        out.extend_from_slice(&(payload.len() as u32).to_le_bytes());
        out.extend_from_slice(&offset.to_le_bytes());
        offset += payload.len() as u32;
    }
    for &(_, _, _, payload) in entries {
        out.extend_from_slice(payload);
    }
    out
}

#[test]
fn matches_recorded_swift_answers() {
    let mut data = &include_bytes!("ico-swift.bin")[..];
    let count = read_u32(&mut data) as usize;
    let mut cases = Vec::with_capacity(count);
    for _ in 0..count {
        let len = read_u32(&mut data) as usize;
        let limit = read_u32(&mut data) as usize;
        let mode = data[0];
        data = &data[1..];
        let frame_raw = read_u32(&mut data) as i32;
        let tw = read_f64(&mut data);
        let th = read_f64(&mut data);
        let (file, rest) = data.split_at(len);
        data = rest;
        cases.push((file, limit, mode, frame_raw, tw, th));
    }
    let mut expected = data;
    for (index, (file, limit, mode, frame_raw, tw, th)) in cases.into_iter().enumerate() {
        let valid_sig = expected[0];
        expected = &expected[1..];
        let got_count = frame_count(file);
        if valid_sig == 0 {
            assert!(got_count.is_none(), "case {index}");
            continue;
        }
        let exp_count = read_u32(&mut expected) as usize;
        assert_eq!(got_count, Some(exp_count), "case {index}");
        let has_pic = expected[0];
        expected = &expected[1..];
        let target = if mode & 1 != 0 { Some((tw, th)) } else { None };
        let frame_index = if mode & 2 != 0 {
            if frame_raw < 0 {
                assert_eq!(has_pic, 0, "case {index}");
                continue;
            }
            Some(frame_raw as usize)
        } else {
            None
        };
        let got = decode(file, target, limit, frame_index, stored);
        if has_pic == 0 {
            assert!(got.is_none(), "case {index}");
        } else {
            let w = read_u32(&mut expected) as usize;
            let h = read_u32(&mut expected) as usize;
            let (pixels, rest) = expected.split_at(w * h * 4);
            expected = rest;
            let pic = got.unwrap_or_else(|| panic!("case {index}"));
            assert_eq!((pic.width, pic.height), (w, h), "case {index}");
            assert_eq!(pic.rgba, pixels, "case {index}");
        }
    }
    assert!(expected.is_empty());
}

#[test]
fn keeps_maximum_entries_and_overflow_limits() {
    let frame = dib32(1, 1, &[10, 20, 30, 255], &[0, 0, 0, 0]);
    let make_many = |n: usize| {
        let mut out = vec![0, 0, 1, 0];
        out.extend_from_slice(&(n as u16).to_le_bytes());
        let payload_offset = (6 + n * 16) as u32;
        for _ in 0..n {
            out.extend_from_slice(&[1, 1, 0, 0, 1, 0, 32, 0]);
            out.extend_from_slice(&(frame.len() as u32).to_le_bytes());
            out.extend_from_slice(&payload_offset.to_le_bytes());
        }
        out.extend_from_slice(&frame);
        out
    };
    let ok = make_many(4096);
    assert_eq!(frame_count(&ok), Some(4096));
    let pic = decode(&ok, None, 1, Some(4095), stored).unwrap();
    assert_eq!((pic.width, pic.height), (1, 1));
    assert_eq!(pic.rgba, [30, 20, 10, 255]);
    assert!(decode(&ok, None, 1, Some(4096), stored).is_none());
    let too_many = make_many(4097);
    assert_eq!(frame_count(&too_many), Some(0));
    assert!(decode(&too_many, None, 1 << 24, None, stored).is_none());

    let mut overflow = pack_ico(&[(1, 1, 32, &frame)]);
    overflow[14..18].copy_from_slice(&u32::MAX.to_le_bytes());
    assert_eq!(frame_count(&overflow), Some(0));
    let mut wrap = pack_ico(&[(1, 1, 32, &frame)]);
    wrap[18..22].copy_from_slice(&u32::MAX.to_le_bytes());
    assert_eq!(frame_count(&wrap), Some(0));
    let mut huge_header = pack_ico(&[(1, 1, 32, &frame)]);
    huge_header[22..26].copy_from_slice(&u32::MAX.to_le_bytes());
    assert_eq!(frame_count(&huge_header), Some(0));
}

#[test]
fn checks_pixel_limit_palette_bounds_and_tie_order() {
    let red = dib32(2, 2, &[0, 0, 255, 255].repeat(4), &[0; 8]);
    let blue = dib32(2, 2, &[255, 0, 0, 255].repeat(4), &[0; 8]);
    let both = pack_ico(&[(2, 2, 32, &red), (2, 2, 32, &blue)]);
    assert_eq!(frame_count(&both), Some(2));
    assert!(decode(&both, None, 3, None, stored).is_none());
    assert_eq!(decode(&both, None, 4, None, stored).unwrap().rgba[..4], [255, 0, 0, 255]);
    assert_eq!(decode(&both, None, 4, Some(0), stored).unwrap().rgba[..4], [255, 0, 0, 255]);
    assert_eq!(decode(&both, None, 4, Some(1), stored).unwrap().rgba[..4], [0, 0, 255, 255]);

    let mut masked_oob = vec![40, 0, 0, 0, 1, 0, 0, 0, 2, 0, 0, 0, 1, 0, 4, 0];
    masked_oob.extend_from_slice(&[0; 16]);
    masked_oob.extend_from_slice(&[2, 0, 0, 0, 0, 0, 0, 0]);
    masked_oob.extend_from_slice(&[0, 0, 255, 0, 255, 0, 0, 0]);
    masked_oob.extend_from_slice(&[0x20, 0, 0, 0]);
    masked_oob.extend_from_slice(&[0x80, 0, 0, 0]);
    let oob_ico = pack_ico(&[(1, 1, 4, &masked_oob)]);
    assert_eq!(frame_count(&oob_ico), Some(1));
    assert!(decode(&oob_ico, None, 16, None, stored).is_none());

    let zero_dim = dib32(256, 256, &[0, 128, 255, 255].repeat(256 * 256), &vec![0u8; 32 * 256]);
    let big = pack_ico(&[(0, 0, 32, &zero_dim)]);
    assert_eq!(frame_count(&big), Some(1));
    assert!(decode(&big, None, 65535, None, stored).is_none());
    let decoded = decode(&big, None, 65536, None, stored).unwrap();
    assert_eq!((decoded.width, decoded.height), (256, 256));
    assert_eq!(&decoded.rgba[..4], &[255, 128, 0, 255]);
}

#[test]
fn reads_rgb555_icons_with_packed_and_padded_masks() {
    let mut bitmap = dib32(16, 16, &[0, 0x7c].repeat(256), &[0; 46]);
    bitmap[14..16].copy_from_slice(&16u16.to_le_bytes());
    bitmap[20..24].copy_from_slice(&512u32.to_le_bytes());
    let icon = pack_ico(&[(16, 16, 16, &bitmap)]);
    assert_eq!(frame_count(&icon), Some(1));
    assert_eq!(decode(&icon, None, 256, None, stored).unwrap().rgba, [255, 0, 0, 255].repeat(256));

    let pixels = [0x1f, 0, 0xe0, 3, 0, 0xfc, 0, 0, 0, 0x7c, 0xe0, 3, 0x1f, 0, 0, 0];
    let mut bitmap = dib32(3, 2, &pixels, &[0x40, 0, 0, 0, 0x80, 0, 0, 0]);
    bitmap[14..16].copy_from_slice(&16u16.to_le_bytes());
    let icon = pack_ico(&[(3, 2, 16, &bitmap)]);
    let picture = decode(&icon, None, 6, Some(0), stored).unwrap();
    let clear = [0; 4];
    let blue = [0, 0, 255, 255];
    assert_eq!(picture.rgba, [clear, [0, 255, 0, 255], blue, blue, clear, [255, 0, 0, 255]].concat());
}

#[test]
fn reads_mask_rows_packed_to_bytes() {
    for side in [16usize, 20, 24, 40, 48] {
        let mut expected = [30, 20, 10, 255].repeat(side * side);
        expected[((side - 1) * side + 4) * 4..][..16].fill(0);
        expected[(side - 2) * side * 4..][..16].fill(0);
        for depth in [1u16, 4, 8, 24, 32] {
            let palette = [10, 20, 30, 0].repeat(if depth <= 8 { 1 << depth } else { 0 });
            let mut row = if depth <= 8 { Vec::new() } else { [10, 20, 30, 0][..usize::from(depth / 8)].repeat(side) };
            row.resize((side * usize::from(depth)).div_ceil(32) * 4, 0);
            let icon = |mask_row: usize, mask_bytes: usize| {
                let mut mask = vec![0; mask_bytes];
                mask[0] = 0x0f;
                mask[mask_row] = 0xf0;
                let mut bitmap = dib32(side as u32, side as u32, &[&palette[..], &row.repeat(side)].concat(), &mask);
                bitmap[14..16].copy_from_slice(&depth.to_le_bytes());
                pack_ico(&[(side as u8, side as u8, depth, &bitmap)])
            };
            let (packed, padded) = (side.div_ceil(8), side.div_ceil(32) * 4);
            let rounded = side * (side + 7) / 8;
            for (mask_row, mask_bytes) in [(padded, padded * side), (packed, packed * side), (packed, rounded)] {
                let icon = icon(mask_row, mask_bytes);
                assert_eq!(frame_count(&icon), Some(1), "{side} {depth} {mask_bytes}");
                let picture = decode(&icon, None, side * side, None, stored).unwrap();
                assert!(picture.rgba == expected, "{side} {depth} {mask_bytes}");
            }
            assert_eq!(frame_count(&icon(packed, packed * side - 1)), Some(0), "{side} {depth}");
        }
    }
}

#[test]
fn keeps_every_size_of_an_icon_with_packed_masks() {
    let frames = [48usize, 32, 16].map(|side| {
        dib32(side as u32, side as u32, &[10, 20, 30, 255].repeat(side * side), &vec![0; side * (side + 7) / 8])
    });
    let icon = pack_ico(&[(48, 48, 32, &frames[0]), (32, 32, 32, &frames[1]), (16, 16, 32, &frames[2])]);
    assert_eq!(frame_count(&icon), Some(3));
    for side in [16, 32, 48] {
        let picture = decode(&icon, Some((side as f64, side as f64)), 48 * 48, None, stored).unwrap();
        assert_eq!((picture.width, picture.height), (side, side));
    }
}

#[test]
fn skips_the_optional_palette_of_truecolor_icons() {
    // A 24-bit, 16-bit or 32-bit bitmap may still carry `biClrUsed` palette entries before its pixels.
    for (depth, pixel, expected) in [
        (24u16, vec![0, 0, 255, 0], [255, 0, 0, 255]),
        (32, vec![0, 0, 255, 255], [255, 0, 0, 255]),
        (16, vec![0, 0x7c], [255, 0, 0, 255]),
    ] {
        let mut bitmap = dib32(1, 1, &[], &[]);
        bitmap[14..16].copy_from_slice(&depth.to_le_bytes());
        bitmap[32..36].copy_from_slice(&2u32.to_le_bytes());
        bitmap.extend([9u8; 8]);
        bitmap.extend(&pixel);
        bitmap.extend([0u8; 4]);
        let icon = pack_ico(&[(1, 1, depth, &bitmap)]);
        assert_eq!(frame_count(&icon), Some(1), "{depth}");
        assert_eq!(decode(&icon, None, 1, None, stored).unwrap().rgba, expected, "{depth}");
    }
}
