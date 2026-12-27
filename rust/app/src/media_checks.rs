use loom_bridge::{LoomBridgeAnswer, find, keep};
use std::sync::Mutex;
use telegram_media_checks::{MediaDecodePlane, SurfaceBudgetCore, valid_planes};

type KeptSurface = Mutex<SurfaceBudgetCore>;

fn words<const N: usize>(input: &[u8]) -> Option<[i64; N]> {
    let bytes: &[u8] = input.get(..N * 8)?;
    if input.len() != N * 8 {
        return None;
    }
    let chunks = bytes.as_chunks::<8>().0;
    Some(std::array::from_fn(|index| {
        i64::from_le_bytes(chunks[index])
    }))
}

fn surface_open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            if id != 0 {
                return None;
            }
            let [
                max_bytes,
                max_surface,
                max_per_owner,
                max_resident,
                initial_resident,
            ] = words::<5>(input)?;
            Some(Mutex::new(SurfaceBudgetCore::new(
                max_bytes,
                max_surface,
                max_per_owner,
                max_resident,
                initial_resident,
            )))
        },
    )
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
            pack(
                core.reserve_working(owner(lo, hi), bytes, headroom, || resident),
                false,
            )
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
            pack(
                core.reserve_allocation(owner(lo, hi), bytes, || resident),
                false,
            )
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

fn check_planes(count: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Ok(place) = <&mut [u8; 1]>::try_from(output) else {
        return false;
    };
    let (chunks, []) = input.as_chunks::<8>() else {
        return false;
    };
    if chunks.len() < 5 {
        return false;
    }
    let width = i64::from_le_bytes(chunks[0]);
    let height = i64::from_le_bytes(chunks[1]);
    let alpha = i64::from_le_bytes(chunks[2]) != 0;
    let bytes_per_sample = i64::from_le_bytes(chunks[3]);
    let allocation_size = i64::from_le_bytes(chunks[4]);
    let plane_count = usize::try_from(count).unwrap_or(usize::MAX);
    let expected_planes = if alpha { 3 } else { 2 };
    if plane_count != expected_planes || chunks.len() != 5 + plane_count * 5 {
        place[0] = 0;
        return true;
    }
    let mut planes = [MediaDecodePlane::new(0, 0, 0, 0, 0); 3];
    for (idx, slot) in planes[..plane_count].iter_mut().enumerate() {
        let base = 5 + idx * 5;
        *slot = MediaDecodePlane::new(
            i64::from_le_bytes(chunks[base]),
            i64::from_le_bytes(chunks[base + 1]),
            i64::from_le_bytes(chunks[base + 2]),
            i64::from_le_bytes(chunks[base + 3]),
            i64::from_le_bytes(chunks[base + 4]),
        );
    }
    place[0] = u8::from(valid_planes(
        &planes[..plane_count],
        width,
        height,
        alpha,
        bytes_per_sample,
        allocation_size,
    ));
    true
}

loom_bridge::border! {
    answer telegram_media_surface_budget_open = surface_open;
}

loom_bridge::border! {
    fill telegram_media_surface_budget_op = surface_op;
    fill telegram_media_valid_planes = check_planes;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok();
        id.filter(|_| text.ends_with("state: 0 }"))
    }

    fn pack(values: &[i64]) -> Vec<u8> {
        values.iter().flat_map(|v| v.to_le_bytes()).collect()
    }

    #[test]
    fn media_checks_border_validates_inputs_and_budgets() {
        assert!(id(surface_open(1, &pack(&[100, 100, 64, 100, 0]))).is_none());
        assert!(id(surface_open(0, &pack(&[100, 100, 64]))).is_none());
        let budget = id(surface_open(
            0,
            &pack(&[i64::MAX, i64::MAX, 64, i64::MAX, 0]),
        ))
        .unwrap();
        let mut out = [0u8; 8];
        assert!(!surface_op(budget, &[], &mut out));
        assert!(!surface_op(budget, &pack(&[0]), &mut [0; 7]));
        assert!(surface_op(
            budget,
            &pack(&[1, 1, 0, i64::MAX / 2 + 1, i64::MAX / 2, 0, 0]),
            &mut out
        ));
        assert_eq!(u64::from_le_bytes(out) & 1, 1);
        assert!(surface_op(budget, &pack(&[6, 1, 0, 100, 0, 0]), &mut out));
        assert_eq!(u64::from_le_bytes(out) & 1, 1);
        assert!(surface_op(budget, &pack(&[0]), &mut out));
        assert_eq!(i64::from_le_bytes(out), i64::MAX);
        assert!(surface_op(budget, &pack(&[5, 1, 0]), &mut out));
        let mut ok = [0u8; 1];
        let planes = pack(&[4, 4, 0, 1, 64, 4, 4, 4, 1, 0, 2, 2, 4, 2, 16]);
        assert!(check_planes(2, &planes, &mut ok));
        assert_eq!(ok[0], 1);
        assert!(!check_planes(2, &planes[..3], &mut ok));
    }
}
