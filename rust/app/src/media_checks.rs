use loom_bridge::{LoomBridgeAnswer, find, keep};
use std::sync::Mutex;
use telegram_media_checks::{
    Conversion, FrameFormat, FramePlan, MediaDecodePlane, Size, SurfaceBudgetCore, valid_dimensions, valid_plane,
    valid_planes, valid_reply, valid_stream,
};

type KeptSurface = Mutex<SurfaceBudgetCore>;

fn words<const N: usize>(input: &[u8]) -> Option<[i64; N]> {
    let bytes: &[u8] = input.get(..N * 8)?;
    if input.len() != N * 8 {
        return None;
    }
    let chunks = bytes.as_chunks::<8>().0;
    Some(std::array::from_fn(|index| i64::from_le_bytes(chunks[index])))
}

fn surface_open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || {
        if id != 0 {
            return None;
        }
        let [max_bytes, max_surface, max_per_owner, max_resident, initial_resident] = words::<5>(input)?;
        Some(Mutex::new(SurfaceBudgetCore::new(
            max_bytes,
            max_surface,
            max_per_owner,
            max_resident,
            initial_resident,
        )))
    })
}

fn surface_op(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Ok(place) = <&mut [u8; 8]>::try_from(output) else {
        return false;
    };
    let Some(kept) = find::<KeptSurface>(id) else {
        return false;
    };
    let Ok(mut core) = kept.lock() else {
        return false;
    };
    let Some((head, rest)) = input.split_first_chunk::<8>() else {
        return false;
    };
    let op = u64::from_le_bytes(*head);
    let owner = |lo: i64, hi: i64| u128::from(lo as u64) | (u128::from(hi as u64) << 64);
    let pack = |ok: bool, notify: bool| (u64::from(ok) | (u64::from(notify) << 1)).to_le_bytes();
    let result: Option<[u8; 8]> = match op {
        0 => rest.is_empty().then(|| core.reserved_bytes().to_le_bytes()),
        1 => words::<6>(rest).map(|[lo, hi, bytes, headroom, resident, _]| {
            pack(core.reserve_working(owner(lo, hi), bytes, headroom, || resident), false)
        }),
        2 => words::<7>(rest).map(|[lo, hi, bytes, has_headroom, headroom, resident, _]| {
            let hr = (has_headroom != 0).then_some(headroom);
            let (ok, notify) = core.resize_working(owner(lo, hi), bytes, hr, || resident);
            pack(ok, notify)
        }),
        3 => words::<5>(rest).map(|[lo, hi, bytes, resident, _]| {
            let (ok, notify) = core.try_working(owner(lo, hi), bytes, || resident);
            pack(ok, notify)
        }),
        4 => words::<2>(rest).map(|[lo, hi]| pack(true, core.materialize_working(owner(lo, hi)))),
        5 => words::<2>(rest).map(|[lo, hi]| pack(true, core.release_working(owner(lo, hi)))),
        6 => words::<5>(rest).map(|[lo, hi, bytes, resident, _]| {
            pack(core.reserve_allocation(owner(lo, hi), bytes, || resident), false)
        }),
        7 => words::<2>(rest).map(|[lo, hi]| pack(true, core.release_allocation(owner(lo, hi)))),
        8 => words::<6>(rest).map(|[lo, hi, surface, bytes, resident, _]| {
            let Ok(surface) = u32::try_from(surface) else {
                return pack(false, false);
            };
            let (ok, notify) = core.reserve(owner(lo, hi), surface, bytes, || resident);
            pack(ok, notify)
        }),
        9 => words::<3>(rest).map(|[lo, hi, surface]| {
            let Ok(surface) = u32::try_from(surface) else {
                return pack(false, false);
            };
            pack(true, core.release_surface(owner(lo, hi), surface))
        }),
        10 => words::<2>(rest).map(|[lo, hi]| pack(true, core.release_owner(owner(lo, hi)))),
        _ => None,
    };
    let Some(encoded) = result else {
        return false;
    };
    *place = encoded;
    true
}

fn check(kind: u64, input: &[u8], output: &mut [u8]) -> bool {
    if let [ok] = output {
        let answer = match kind {
            0 => words::<2>(input).map(|[w, h]| valid_dimensions(w, h)),
            1 => words::<6>(input).map(|[w, h, row, bpe, offset, size]| valid_plane(w, h, row, bpe, offset, size)),
            2 | 3 => {
                let (chunks, []) = input.as_chunks::<8>() else { return false };
                let Some((frame, rest)) = chunks.split_first_chunk::<5>() else { return false };
                let [w, h, alpha, sample, size] = frame.map(i64::from_le_bytes);
                let count = kind as usize;
                if rest.len() != count * 5 {
                    *ok = 0;
                    return true;
                }
                let mut planes = [MediaDecodePlane::new(0, 0, 0, 0, 0); 3];
                for (slot, data) in planes.iter_mut().zip(rest.as_chunks::<5>().0) {
                    let [width, height, row, element, offset] = data.map(i64::from_le_bytes);
                    *slot = MediaDecodePlane::new(width, height, row, element, offset);
                }
                Some(valid_planes(&planes[..count], w, h, alpha != 0, sample, size))
            }
            6 | 7 => words::<10>(input).map(|fields| valid_reply(kind == 7, fields)),
            8 => match input.len() {
                64 => words::<8>(input).map(|fields| valid_stream(&fields)),
                120 => words::<15>(input).map(|fields| valid_stream(&fields)),
                128 => words::<16>(input).map(|fields| valid_stream(&fields)),
                _ => None,
            },
            _ => None,
        };
        let Some(valid) = answer else { return false };
        *ok = u8::from(valid);
        return true;
    }

    let Ok(out) = <&mut [u8; 24]>::try_from(output) else { return false };
    let float = |word: i64| f64::from_bits(word as u64);
    let (first, size) = match kind {
        4 => {
            let Some([w, h, mw, mh]) = words::<4>(input) else { return false };
            let bounds = Size::new(float(w), float(h));
            let maximum = Size::new(float(mw), float(mh));
            let Some((scale, size)) = FramePlan::fit(bounds, maximum) else { return false };
            (scale.to_bits(), size)
        }
        5 => {
            let Some([w, h, ow, oh, format, a, b, c, d]) = words::<9>(input) else { return false };
            let format = match format {
                0 => FrameFormat::Bgra,
                1 => FrameFormat::VideoRangeNV12,
                2 => FrameFormat::Other,
                _ => return false,
            };
            let output = Size::new(float(ow), float(oh));
            let Some(plan) = FramePlan::new(w, h, output, format, float(a), float(b), float(c), float(d)) else {
                return false;
            };
            let code = match plan.conversion {
                Conversion::Bgra => 0,
                Conversion::Transfer => 1,
                Conversion::OrientedNV12 { rotated, resample } => 2 + 2 * u64::from(rotated) + u64::from(resample),
            };
            (code, plan.transfer_size)
        }
        _ => return false,
    };
    out[..8].copy_from_slice(&first.to_le_bytes());
    out[8..16].copy_from_slice(&size.width.to_le_bytes());
    out[16..].copy_from_slice(&size.height.to_le_bytes());
    true
}

loom_bridge::border! {
    answer telegram_media_surface_budget_open = surface_open;
}

loom_bridge::border! {
    fill telegram_media_surface_budget_op = surface_op;
    fill telegram_media_check = check;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok();
        id.filter(|_| answer.state == 0)
    }

    fn pack(values: &[i64]) -> Vec<u8> {
        values.iter().flat_map(|v| v.to_le_bytes()).collect()
    }

    #[test]
    fn frame_bounds_and_packed_rows() {
        let accepts = |kind, fields: &[i64]| {
            let mut ok = [0];
            check(kind, &pack(fields), &mut ok) && ok == [1]
        };
        for (w, h) in [(8192, 2048), (2048, 8192), (4096, 4096), (1, 1)] {
            assert!(accepts(0, &[w, h]));
        }
        for (w, h) in [(8193, 1), (1, 8193), (4096, 4097), (0, 1), (1, 0), (i64::MAX, 1)] {
            assert!(!accepts(0, &[w, h]));
        }
        let limit = 128 * 1024 * 1024;
        assert!(accepts(1, &[8192, 4096, 32768, 4, 0, limit]));
        assert!(accepts(1, &[1, 1, 1, 1, 5, 6]));
        for plane in [
            [8192, 4096, 32768, 4, 0, limit + 1],
            [8192, 4096, 32768, 4, 1, limit],
            [8192, 4096, 32767, 4, 0, limit],
            [8193, 1, 8193, 1, 0, limit],
            [1, 8193, 1, 1, 0, limit],
            [1, 1, 5, 5, 0, 5],
            [1, 1, 1, 0, 0, 1],
            [1, 1, 1, 1, -1, 1],
            [1, 1, 1, 1, 1, 1],
            [1, 2, i64::MAX, 1, 0, limit],
        ] {
            assert!(!accepts(1, &plane));
        }
        assert!(!accepts(0, &[1, 1, 1]));
        assert!(!accepts(1, &[1, 1, 1, 1, 0]));
        let yuv = [3, 3, 1, 1, 26, 3, 3, 3, 1, 0, 2, 2, 4, 2, 9, 3, 3, 3, 1, 17];
        assert!(accepts(3, &yuv));
        assert!(!accepts(2, &yuv));
        assert!(!accepts(3, &yuv[..15]));
    }

    #[test]
    fn fit_and_conversion_keep_the_decoder_rounding_and_axes() {
        let bits = |value: f64| value.to_bits() as i64;
        let result = |kind, fields: &[i64]| {
            let mut out = [0; 24];
            check(kind, &pack(fields), &mut out).then(|| words::<3>(&out).unwrap())
        };
        let fit = |max| result(4, &[1280., 720., max, 360.].map(bits));
        assert_eq!(fit(640.), Some([0.5, 640., 359.].map(bits)));
        assert_eq!(fit(0.), None);
        assert_eq!(fit(f64::INFINITY), None);
        let plan = |format, height, b| {
            result(5, &[640, 360, bits(360.), bits(height), format, 0, bits(b), bits(1.), 0])
        };
        assert_eq!(plan(0, 640., -1.), Some([0, bits(640.), bits(360.)]));
        assert_eq!(plan(1, 640., -1.), Some([5, bits(640.), bits(360.)]));
        assert_eq!(plan(1, 2048., -1.), Some([4, bits(2048.), bits(360.)]));
        assert_eq!(plan(2, 640., -1.), Some([1, bits(640.), bits(360.)]));
        assert_eq!(plan(3, 640., -1.), None);
        for height in [0., 639.5, 2049., f64::NAN] {
            assert_eq!(plan(1, height, -1.), None);
        }
        assert_eq!(plan(1, 640., f64::NAN), None);
        let mut short = [7; 23];
        assert!(!check(4, &pack(&[1.; 4].map(bits)), &mut short));
        assert_eq!(short, [7; 23]);
    }

    #[test]
    fn reply_kinds_and_stream_lengths_are_separate() {
        let mut ok = [0];
        let facts = pack(&[4, 8, 0, 0, 9, 0, 0, -1, -1, 0]);
        assert!(check(6, &facts, &mut ok) && ok == [0]);
        assert!(check(7, &facts, &mut ok) && ok == [1]);
        assert!(!check(7, &facts[..79], &mut ok));
        assert!(!check(8, &facts, &mut ok));
        let mut stream = pack(&[0, 0, 8000, 1, 0, 1, 0, 1f64.to_bits() as i64]);
        for n in [64, 120, 128] {
            stream.resize(n, 0);
            assert!(check(8, &stream, &mut ok) && ok == [1]);
            assert!(!check(8, &stream[..n - 1], &mut ok));
            assert!(!check(6, &stream, &mut ok));
            assert!(!check(8, &stream, &mut [0; 24]));
        }
    }

    #[test]
    fn media_checks_border_validates_inputs_and_budgets() {
        assert!(id(surface_open(1, &pack(&[100, 100, 64, 100, 0]))).is_none());
        assert!(id(surface_open(0, &pack(&[100, 100, 64]))).is_none());
        let budget = id(surface_open(0, &pack(&[i64::MAX, i64::MAX, 64, i64::MAX, 0]))).unwrap();
        let mut out = [0u8; 8];
        assert!(!surface_op(budget, &[], &mut out));
        assert!(!surface_op(budget, &pack(&[0]), &mut [0; 7]));
        assert!(surface_op(budget, &pack(&[1, 1, 0, i64::MAX / 2 + 1, i64::MAX / 2, 0, 0]), &mut out));
        assert_eq!(u64::from_le_bytes(out) & 1, 1);
        assert!(surface_op(budget, &pack(&[6, 1, 0, 100, 0, 0]), &mut out));
        assert_eq!(u64::from_le_bytes(out) & 1, 1);
        assert!(surface_op(budget, &pack(&[0]), &mut out));
        assert_eq!(i64::from_le_bytes(out), i64::MAX);
        assert!(surface_op(budget, &pack(&[5, 1, 0]), &mut out));
        let mut ok = [0u8; 1];
        let planes = pack(&[4, 4, 0, 1, 64, 4, 4, 4, 1, 0, 2, 2, 4, 2, 16]);
        assert!(check(2, &planes, &mut ok));
        assert_eq!(ok[0], 1);
        assert!(!check(2, &planes[..3], &mut ok));
    }
}
