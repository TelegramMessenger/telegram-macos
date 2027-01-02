use telegram_images::icns;

fn icns_element(kind: &[u8; 4], body: &[u8]) -> Vec<u8> {
    [kind.as_slice(), &(body.len() as u32 + 8).to_be_bytes(), body].concat()
}

#[test]
fn icns_picks_the_smallest_large_enough() {
    let elements = [icns_element(b"ic08", b"big"), icns_element(b"icp5", b"mid"), icns_element(b"ic07", b"")].concat();
    let data = [b"icns".as_slice(), &(elements.len() as u32 + 8).to_be_bytes(), &elements].concat();
    assert_eq!(icns::representation(&data, 32), Some(27..30));
    assert_eq!(icns::representation(&data, 33), Some(16..19));
    assert_eq!(icns::representation(&data, 300), None);
    assert!(icns::reads_elements(&data, |_, _| true));
    assert!(!icns::reads_elements(&data, |kind, _| &kind != b"icp5"));
}

#[test]
fn icns_refuses_broken_lengths() {
    assert!(!icns::reads_elements(b"icns", |_, _| true));
    assert!(!icns::reads_elements(b"icnx12345678", |_, _| true));
    assert!(!icns::reads_elements(&[b"icns\0\0\0\x10".as_slice(), b"ic07\xff\xff\xff\xff"].concat(), |_, _| true));
    assert!(!icns::reads_elements(&[b"icns\0\0\0\x10".as_slice(), b"ic07\0\0\0\x07"].concat(), |_, _| true));
    assert!(!icns::reads_elements(&[b"icns\0\0\0\x10".as_slice(), b"ic07\0\0\0\x08x"].concat(), |_, _| true));
    assert!(icns::reads_elements(b"icns\0\0\0\x08", |_, _| false));
}

#[test]
fn legacy_icons_apply_byte_and_bit_masks_to_rgb() {
    use icns::Coding::{PackedRgb, PlainRgb};
    let mut rgba = [0; 32];
    assert!(icns::pixels(PlainRgb, &[9, 255, 128, 1].repeat(8), &[128; 8], &mut rgba));
    assert_eq!(rgba.as_slice(), [128, 64, 1, 128].repeat(8));
    let payload = [133, 255, 133, 127, 133, 3];
    assert!(icns::pixels(PackedRgb, &payload, &[0x81], &mut rgba));
    assert_eq!(&rgba[..4], &[255, 127, 3, 255]);
    assert_eq!(&rgba[4..28], &[0; 24]);
    assert_eq!(&rgba[28..], &rgba[..4]);
    assert!(icns::pixels(PackedRgb, &payload, &[], &mut rgba));
    assert_eq!(rgba.as_slice(), [255, 127, 3, 255].repeat(8));
    assert!(!icns::pixels(PackedRgb, &payload, &[1, 2], &mut rgba));
}

#[test]
fn packed_argb_mixes_literals_and_repeats_without_crossing_planes() {
    use icns::Coding::PackedArgb;
    let payload = [3, 0, 1, 128, 255, 129, 255, 0, 0, 128, 128, 129, 1];
    let mut rgba = [0; 16];
    assert!(icns::pixels(PackedArgb, &payload, &[], &mut rgba));
    assert_eq!(rgba, [0, 0, 0, 0, 1, 1, 0, 1, 128, 64, 1, 128, 255, 128, 1, 255]);
    for end in 0..payload.len() {
        assert!(!icns::pixels(PackedArgb, &payload[..end], &[], &mut rgba));
    }
    assert!(!icns::pixels(PackedArgb, &[130, 1, 128, 2, 129, 3, 129, 4], &[], &mut rgba));
    assert!(!icns::pixels(PackedArgb, &[payload.as_slice(), &[0]].concat(), &[], &mut rgba));
    assert!(!icns::pixels(PackedArgb, &payload, &[], &mut []));
    assert!(!icns::pixels(PackedArgb, &payload, &[], &mut [0; 15]));
}

#[test]
fn legacy_run_and_literal_limits() {
    use icns::Coding::PackedRgb;
    let mut payload = vec![255, 255, 127];
    payload.extend(0..128);
    payload.extend([1, 128, 129, 255, 0]);
    let mut rgba = [0; 130 * 4];
    assert!(icns::pixels(PackedRgb, &payload, &[], &mut rgba));
    assert_eq!(&rgba[129 * 4..], &[255, 129, 0, 255]);
    assert!(!icns::pixels(PackedRgb, &payload, &[], &mut vec![0; (128 * 128 + 1) * 4]));
}

fn icon(elements: &[Vec<u8>]) -> Vec<u8> {
    let body = elements.concat();
    [b"icns".as_slice(), &(body.len() as u32 + 8).to_be_bytes(), &body].concat()
}

fn png(side: u32, color: u8) -> Vec<u8> {
    let chunk =
        |kind: &[u8; 4], body: &[u8]| [&(body.len() as u32).to_be_bytes(), kind.as_slice(), body, &[0; 4]].concat();
    let size = [side.to_be_bytes(), side.to_be_bytes()].concat();
    [
        b"\x89PNG\r\n\x1a\n".as_slice(),
        &chunk(b"IHDR", &[&size[..], &[8, color, 0, 0, 0]].concat()),
        &chunk(b"IDAT", &[0; 4]),
        &chunk(b"IEND", &[]),
    ]
    .concat()
}

const MOST: i64 = 1 << 24;

fn plan(elements: &[Vec<u8>]) -> Option<Vec<(i64, icns::Coding, bool)>> {
    let pictures = icns::pictures(&icon(elements), MOST)?;
    Some(pictures.into_iter().map(|picture| (picture.width, picture.coding, picture.has_alpha)).collect())
}

#[test]
fn larger_pictures_come_first_and_retina_wins_a_tie() {
    use icns::Coding::{PlainRgb, Png};
    let elements = [
        icns_element(b"is32", &[0; 1024]),
        icns_element(b"ic05", &png(32, 2)),
        icns_element(b"ic11", &png(32, 6)),
        icns_element(b"icp5", &png(32, 2)),
        icns_element(b"ic07", &png(128, 2)),
    ];
    assert_eq!(
        plan(&elements).unwrap(),
        [(128, Png, false), (32, Png, true), (32, Png, false), (32, Png, false), (16, PlainRgb, false)]
    );
    let pictures = icns::pictures(&icon(&elements), MOST).unwrap();
    assert!(pictures[2].payload.start < pictures[3].payload.start);
}

#[test]
fn a_byte_mask_wins_over_a_bit_mask_and_the_first_one_stays() {
    let elements = [
        icns_element(b"ics#", &[7; 65]),
        icns_element(b"ics#", &[[8; 32], [1; 32]].concat()),
        icns_element(b"ics#", &[9; 64]),
        icns_element(b"s8mk", &[2; 255]),
        icns_element(b"s8mk", &[3; 256]),
        icns_element(b"s8mk", &[4; 256]),
        icns_element(b"is32", &[0; 1024]),
    ];
    let mask = |elements: &[Vec<u8>]| {
        let data = icon(elements);
        let picture = icns::pictures(&data, MOST).unwrap().remove(0);
        (picture.has_alpha, data[picture.mask].to_vec())
    };
    assert_eq!(mask(&elements), (true, vec![3; 256]));
    assert_eq!(mask(&[&elements[..3], &elements[6..]].concat()), (true, vec![1; 32]));
    assert_eq!(mask(&elements[6..]), (false, vec![]));
}

#[test]
fn packed_pictures_need_their_shortest_length() {
    use icns::Coding::{PackedArgb, PackedRgb};
    let argb = |count: usize| icns_element(b"ic04", &[b"ARGB".as_slice(), &vec![0; count]].concat());
    assert_eq!(plan(&[argb(16)]).unwrap(), [(16, PackedArgb, true)]);
    assert_eq!(plan(&[argb(15)]), None);
    assert_eq!(plan(&[icns_element(b"is32", &[0; 12])]).unwrap(), [(16, PackedRgb, false)]);
    assert_eq!(plan(&[icns_element(b"is32", &[0; 11])]), None);
    let large = |first: u8, count: usize| icns_element(b"it32", &[vec![first], vec![0; count - 1]].concat());
    assert_eq!(plan(&[large(0, 4 + 127 * 6)]).unwrap(), [(128, PackedRgb, false)]);
    assert_eq!(plan(&[large(0, 3 + 127 * 6)]), None);
    assert_eq!(plan(&[large(1, 4 + 127 * 6)]), None);
    let jpeg_2000 = [&[0xff, 0x4f, 0xff, 0x51][..], &[0; 1020]].concat();
    assert_eq!(plan(&[icns_element(b"icp4", &jpeg_2000)]), None);
}

#[test]
fn icons_stay_within_their_limits() {
    let picture = icns_element(b"is32", &[0; 1024]);
    let large = icns_element(b"ic07", &png(4096, 2));
    assert!(icns::pictures(&icon(std::slice::from_ref(&large)), MOST).is_some());
    assert!(icns::pictures(&icon(&[large]), MOST - 1).is_none());
    assert_eq!(plan(&[icns_element(b"ic07", &png(4097, 2))]), None);
    assert_eq!(plan(&vec![picture.clone(); 4096]).unwrap().len(), 4096);
    assert_eq!(plan(&vec![picture.clone(); 4097]), None);
    let empty = |count: usize| [vec![icns_element(b"TOC ", b""); count], vec![picture.clone()]].concat();
    assert!(plan(&empty(4 * 4096 - 1)).is_some());
    assert_eq!(plan(&empty(4 * 4096)), None);
}

#[test]
fn a_cut_or_mislabelled_icon_has_no_pictures() {
    let data = icon(&[icns_element(b"is32", &[0; 1024]), icns_element(b"s8mk", &[9; 256])]);
    assert!(icns::pictures(&data, MOST).is_some());
    for end in 0..data.len() {
        assert!(icns::pictures(&data[..end], MOST).is_none(), "{end}");
    }
    assert!(icns::pictures(&[&data[..], &[7; 5]].concat(), MOST).is_some());
    for size in [0u32, 7, 8, 20, u32::MAX] {
        let wrong = [&data[..4], &size.to_be_bytes(), &data[8..]].concat();
        assert!(icns::pictures(&wrong, MOST).is_none(), "{size}");
    }
}

#[test]
fn representation_size_boundaries() {
    let data = icon(&[
        icns_element(b"ic10", b"1024"),
        icns_element(b"ic07", b"128"),
        icns_element(b"icp4", b"16"),
        icns_element(b"ic09", b"512"),
    ]);
    for (pixels, expected) in
        [(1, "16"), (16, "16"), (17, "128"), (128, "128"), (129, "512"), (513, "1024"), (1024, "1024")]
    {
        assert_eq!(&data[icns::representation(&data, pixels).unwrap()], expected.as_bytes(), "{pixels}");
    }
    assert_eq!(icns::representation(&data, 1025), None);
}

#[test]
fn representation_uses_first_nonempty_tie_and_skips_unknown_elements() {
    let retina = icns_element(b"ic13", b"retina");
    let plain = icns_element(b"ic08", b"plain");
    let first = icon(&[icns_element(b"ic08", b""), retina.clone(), plain.clone()]);
    let second = icon(&[plain, retina]);
    assert_eq!(&first[icns::representation(&first, 200).unwrap()], b"retina");
    assert_eq!(&second[icns::representation(&second, 200).unwrap()], b"plain");
    let other = icon(&[
        icns_element(b"TOC ", b"table"),
        icns_element(&[1, 2, 3, 4], b""),
        icns_element(b"ic07", b"128"),
        icns_element(b"icp6", b""),
        icns_element(b"info", b"plist"),
    ]);
    assert_eq!(&other[icns::representation(&other, 60).unwrap()], b"128");
}

#[test]
fn representation_rejects_empty_or_wrong_containers() {
    let mut wrong = icon(&[icns_element(b"ic07", b"128")]);
    wrong[..4].copy_from_slice(b"ICNS");
    for data in [vec![], b"icns".to_vec(), icon(&[]), icon(&[icns_element(b"ic07", b"")]), wrong] {
        assert_eq!(icns::representation(&data, 16), None);
    }
}

#[test]
fn representation_keeps_prior_choice_at_a_broken_length() {
    let first = icns_element(b"ic09", b"512");
    for length in [0u32, 7, 12, 0x7fff_ffff, u32::MAX] {
        let mut broken = icns_element(b"ic07", b"128");
        broken[4..8].copy_from_slice(&length.to_be_bytes());
        let data = icon(&[first.clone(), broken]);
        assert_eq!(&data[icns::representation(&data, 60).unwrap()], b"512", "{length}");
    }
    let data = icon(&[first, b"ic07".to_vec()]);
    assert_eq!(&data[icns::representation(&data, 60).unwrap()], b"512");
}
