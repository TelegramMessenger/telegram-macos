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
