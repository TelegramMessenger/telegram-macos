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

#[test]
fn nv12_swar_matches_scalar_reference() {
    for (w, h, pad) in [(1, 1, 0), (2, 2, 0), (3, 3, 5), (7, 5, 3), (15, 9, 4), (17, 13, 6), (33, 17, 8), (64, 32, 0)] {
        let size = Size { width: w, height: h };
        let y_stride = w + pad;
        let uv_w = w.next_multiple_of(2);
        let uv_stride = uv_w + pad;
        let mut nv12 = vec![0u8; y_stride * h + uv_stride * h.div_ceil(2)];
        for (i, b) in nv12.iter_mut().enumerate() {
            *b = (i.wrapping_mul(73).wrapping_add(19)) as u8;
        }
        let f = DecodedFrame {
            size,
            matrix: 1,
            primaries: 1,
            transfer: 1,
            full_range: false,
            packing: Packing::Nv12,
            luma_stride: y_stride,
            chroma_stride: uv_stride,
        };
        let got = f.edit(&nv12, None, 1).unwrap();
        let half = w.div_ceil(2);
        let mut expected = vec![0u8; size.bytes().unwrap()];
        for r in 0..h {
            expected[r * w..(r + 1) * w].copy_from_slice(&nv12[r * y_stride..r * y_stride + w]);
        }
        let chroma = &nv12[y_stride * h..];
        let u_base = w * h;
        let v_base = u_base + half * h.div_ceil(2);
        for r in 0..h.div_ceil(2) {
            for c in 0..half {
                expected[u_base + r * half + c] = chroma[r * uv_stride + c * 2];
                expected[v_base + r * half + c] = chroma[r * uv_stride + c * 2 + 1];
            }
        }
        assert_eq!(got, expected);
        let mut unpacked = vec![0u8; size.bytes().unwrap()];
        if pad == 0 {
            size.unpack_nv12(&nv12, None, &mut unpacked).unwrap();
            assert_eq!(unpacked, expected);
        }
        let padded_stride = w.next_multiple_of(2) + 8;
        let mut strided = vec![0u8; padded_stride * h + padded_stride * h.div_ceil(2)];
        for (i, b) in strided.iter_mut().enumerate() {
            *b = (i.wrapping_mul(59).wrapping_add(11)) as u8;
        }
        size.unpack_nv12(&strided, Some(padded_stride), &mut unpacked).unwrap();
        let mut strided_expected = vec![0u8; size.bytes().unwrap()];
        for r in 0..h {
            strided_expected[r * w..(r + 1) * w]
                .copy_from_slice(&strided[r * padded_stride..r * padded_stride + w]);
        }
        let s_chroma = &strided[padded_stride * h..];
        for r in 0..h.div_ceil(2) {
            for c in 0..half {
                strided_expected[u_base + r * half + c] = s_chroma[r * padded_stride + c * 2];
                strided_expected[v_base + r * half + c] = s_chroma[r * padded_stride + c * 2 + 1];
            }
        }
        assert_eq!(unpacked, strided_expected);
    }
}
