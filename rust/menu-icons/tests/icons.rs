#![forbid(unsafe_code)]

use std::borrow::Cow;
use telegram_menu_icons::{BLACK_TEMPLATE, Layout, Pixels};

#[test]
fn padded_mask_and_black_template() {
    let layout = Layout::new(1, 2, 8).unwrap();
    let source = [200, 100, 50, 255, 0, 0, 0, 0, 100, 50, 25, 128, 0, 0, 0, 0];
    let (plane, pixels) = layout.capture(&source).unwrap();
    assert_eq!(plane, [255, 128]);
    assert_eq!(pixels, Pixels::Mask([200, 100, 50, 255]));
    assert_eq!(&*layout.bytes(&pixels, &plane).unwrap(), &source);
    assert_eq!(
        &*layout.bytes(&BLACK_TEMPLATE, &plane).unwrap(),
        &[0, 0, 0, 255, 0, 0, 0, 0, 0, 0, 0, 128, 0, 0, 0, 0]
    );
}

#[test]
fn every_alpha_uses_the_opaque_color_even_when_it_comes_last() {
    let layout = Layout::new(16, 16, 64).unwrap();
    let mut source = Vec::new();
    for a in 0..=255_u32 {
        for c in [1, 127, 254] {
            source.push(((c * a + 127) / 255) as u8);
        }
        source.push(a as u8);
    }
    let (plane, pixels) = layout.capture(&source).unwrap();
    assert_eq!(pixels, Pixels::Mask([1, 127, 254, 255]));
    assert_eq!(plane, (0..=255).collect::<Vec<u8>>());
    assert_eq!(&*layout.bytes(&pixels, &plane).unwrap(), source.as_slice());
    let template = layout.bytes(&BLACK_TEMPLATE, &plane).unwrap();
    for (i, p) in template.as_chunks::<4>().0.iter().enumerate() {
        assert_eq!(*p, [0, 0, 0, i as u8]);
    }
}

#[test]
fn a_one_level_color_difference_keeps_the_original_bytes() {
    let layout = Layout::new(2, 1, 8).unwrap();
    let source = [8, 21, 46, 128, 16, 42, 90, 255];
    let (plane, pixels) = layout.capture(&source).unwrap();
    assert_eq!(pixels, Pixels::Bytes(source.to_vec()));
    let raw = layout.bytes(&pixels, &plane).unwrap();
    assert!(matches!(raw, Cow::Borrowed(_)));
    assert_eq!(&*raw, &source);
}

#[test]
fn translucent_and_clear_icons_have_no_opaque_color() {
    let layout = Layout::new(1, 1, 4).unwrap();
    for source in [[36, 14, 8, 128], [0; 4]] {
        let (plane, pixels) = layout.capture(&source).unwrap();
        assert_eq!(pixels, Pixels::Bytes(source.to_vec()));
        assert_eq!(plane, [source[3]]);
    }
}

#[test]
fn padding_is_excluded_from_matching_and_zeroed_in_the_result() {
    let layout = Layout::new(1, 2, 8).unwrap();
    for second in [30, 31] {
        let source = [
            30, 40, 50, 255, 9, 8, 7, 255, second, 40, 50, 255, 8, 7, 6, 255,
        ];
        let (plane, pixels) = layout.capture(&source).unwrap();
        assert_eq!(matches!(pixels, Pixels::Mask(_)), second == 30);
        assert_eq!(
            &*layout.bytes(&pixels, &plane).unwrap(),
            &[30, 40, 50, 255, 0, 0, 0, 0, second, 40, 50, 255, 0, 0, 0, 0]
        );
    }
}

#[test]
fn two_tints_share_an_alpha_plane() {
    let layout = Layout::new(2, 1, 8).unwrap();
    let (plane, first) = layout.capture(&[255, 0, 0, 255, 128, 0, 0, 128]).unwrap();
    let (other, second) = layout.capture(&[0, 0, 255, 255, 0, 0, 128, 128]).unwrap();
    assert_eq!(plane, other);
    assert_ne!(first, second);
    assert_eq!(
        &*layout.bytes(&second, &plane).unwrap(),
        &[0, 0, 255, 255, 0, 0, 128, 128]
    );
}

#[test]
fn black_masks_use_plane_alpha_and_leave_odd_padding_clear() {
    let layout = Layout::new(16, 16, 69).unwrap();
    let plane: Vec<u8> = (0..=255).collect();
    for fourth in [0, 127, 255] {
        let mask = Pixels::Mask([0, 0, 0, fourth]);
        assert!(layout.bytes(&mask, &plane[..255]).is_none());
        let bytes = layout.bytes(&mask, &plane).unwrap();
        assert_eq!(bytes.len(), 16 * 69);
        for (row, alphas) in bytes.chunks_exact(69).zip(plane.chunks_exact(16)) {
            for (pixel, &a) in row.chunks_exact(4).zip(alphas) {
                assert_eq!(pixel, [0, 0, 0, a]);
            }
            assert_eq!(row[64..], [0; 5]);
        }
    }
}

#[test]
fn a_single_nonzero_color_channel_still_tints_the_mask() {
    let layout = Layout::new(1, 1, 4).unwrap();
    for mut color in [[1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 1, 0]] {
        let mask = Pixels::Mask(color);
        color[3] = 255;
        assert_eq!(&*layout.bytes(&mask, &[255]).unwrap(), &color);
    }
}

#[test]
fn capture_and_expand_round_trip_and_validate() {
    let layout = Layout::new(1, 2, 8).unwrap();
    let source = [200, 100, 50, 255, 0, 0, 0, 0, 100, 50, 25, 128, 0, 0, 0, 0];
    let (plane, pixels) = layout.capture(&source).unwrap();
    assert_eq!(pixels, Pixels::Mask([200, 100, 50, 255]));
    assert_eq!(plane, [255, 128]);
    assert_eq!(&*layout.bytes(&pixels, &plane).unwrap(), &source);
    let mixed = [8, 21, 46, 128, 16, 42, 90, 255];
    let two = Layout::new(2, 1, 8).unwrap();
    assert_eq!(
        two.capture(&mixed).unwrap().1,
        Pixels::Bytes(mixed.to_vec())
    );
    assert!(layout.capture(&source[..8]).is_none());
    assert!(
        layout
            .bytes(&Pixels::Bytes(source[..10].to_vec()), &plane)
            .is_none()
    );
    assert!(layout.bytes(&pixels, &plane[..1]).is_none());
    assert!(
        layout
            .bytes(&Pixels::Bytes(source[..15].to_vec()), &plane)
            .is_none()
    );
}
