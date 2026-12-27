#![forbid(unsafe_code)]

use telegram_media_mix::{DecodedFrame, Packing, Size, Transform};

#[test]
fn recorded_swift_hdr_planes() {
    let source = Size { width: 3, height: 3 };
    let target = Size { width: 2, height: 2 };
    let scale = 2.0 / 3.0;
    let fit = Transform { matrix: [scale, 0.0, 0.0, scale], translation: [0.0, 0.0] };
    let turn = Transform { matrix: [0.0, scale, -scale, 0.0], translation: [2.0, 0.0] };
    let p010: Vec<_> = (0..17u16).flat_map(|i| ((i * 97 + 2) << 6).to_le_bytes()).collect();
    let nv12 = [1, 25, 49, 73, 98, 122, 146, 170, 195, 219, 243, 11, 36, 60, 84, 108, 133];
    for (transfer, full_range, transform, planes) in [
        (3, false, fit, [78, 112, 141, 186, 124, 133]),
        (3, true, turn, [141, 77, 182, 112, 124, 134]),
        (4, false, fit, [70, 94, 119, 156, 130, 140]),
        (4, true, turn, [112, 68, 144, 91, 131, 141]),
    ] {
        let frame = DecodedFrame {
            size: source,
            matrix: 3,
            primaries: 3,
            transfer,
            full_range,
            packing: Packing::P010,
            luma_stride: 6,
            chroma_stride: 8,
        };
        let placement = Some((target, transform));
        assert_eq!(frame.edit(&p010, placement, 1).unwrap(), planes);
        assert!(frame.edit(&p010[1..], placement, 1).is_none());
        let frame = DecodedFrame { packing: Packing::Nv12, luma_stride: 3, chroma_stride: 4, ..frame };
        assert_eq!(frame.edit(&nv12, placement, 1).unwrap(), planes);
    }
}

#[test]
fn padded_standard_frame() {
    let source = [0, 1, 2, 99, 3, 4, 5, 99, 6, 7, 8, 99, 9, 10, 11, 12, 99, 13, 14, 15, 16, 99];
    let size = Size { width: 3, height: 3 };
    let frame = DecodedFrame {
        size,
        matrix: 1,
        primaries: 1,
        transfer: 1,
        full_range: false,
        packing: Packing::Nv12,
        luma_stride: 4,
        chroma_stride: 5,
    };
    let expected = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 13, 15, 10, 12, 14, 16];
    assert_eq!(frame.edit(&source, None, 1).unwrap(), expected);
    let identity = Transform { matrix: [1., 0., 0., 1.], translation: [0., 0.] };
    assert_eq!(frame.edit(&source, Some((size, identity)), 1).unwrap(), expected);
    let mut alpha = source.to_vec();
    alpha.extend([0; 12]);
    let frame = DecodedFrame { packing: Packing::Nv12Alpha, ..frame };
    assert_eq!(frame.edit(&alpha, None, 1).unwrap(), expected);
    for end in 0..alpha.len() {
        assert!(frame.edit(&alpha[..end], None, 1).is_none());
    }
    let frame = DecodedFrame { chroma_stride: usize::MAX, ..frame };
    assert!(frame.edit(&alpha, None, 1).is_none());
}
