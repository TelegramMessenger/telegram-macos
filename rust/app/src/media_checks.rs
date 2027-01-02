use loom_bridge::{LoomBridgeAnswer, find, keep};
use std::sync::Mutex;
use telegram_frame_pixels::{Format, Frame};
use telegram_media_checks::{
    Conversion, FrameFormat, FramePlan, MediaDecodePlane, ReadBuffer, ReadEvent, ReadQueue, Size, StreamBudget,
    SurfaceBudgetCore, valid_dimensions, valid_plane, valid_planes,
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
    if id == 1 {
        return keep(|_| 0, || {
            let [maximum, reserved] = words(input)?;
            Some(StreamBudget::new(maximum, reserved))
        });
    }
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
    if let ([operation, audio @ 0..=1], [result]) = (input, &mut *output) {
        let Some(budget) = find::<StreamBudget>(id) else { return false };
        *result = match operation {
            0 => u8::from(budget.reserve(*audio == 1)),
            1 => {
                budget.release(*audio == 1);
                1
            }
            _ => return false,
        };
        return true;
    }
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

fn check_planes(count: u64, input: &[u8], output: &mut [u8]) -> bool {
    if count == 11 {
        let (words, []) = input.as_chunks::<8>() else { return false };
        let Some((prefix, body)) = output.split_first_chunk_mut::<4>() else { return false };
        if words.is_empty() || body.len() != input.len() {
            return false;
        }
        let fields: Vec<_> = words.iter().map(|w| i64::from_le_bytes(*w)).collect();
        let Some(bytes) = telegram_media_checks::write_header(&fields) else { return false };
        let Ok(len) = u32::try_from(bytes.len()) else { return false };
        let Some(result) = body.get_mut(..bytes.len()) else { return false };
        result.copy_from_slice(&bytes);
        *prefix = len.to_be_bytes();
        return true;
    }
    if matches!(count, 9 | 10) {
        let Some((rest, length)) = input.split_last_chunk::<4>() else { return false };
        let Some((bytes, tag)) = rest.split_last_chunk::<4>() else { return false };
        let Some(fields) = telegram_media_checks::request(
            count == 10, u32::from_le_bytes(*tag), bytes, u32::from_le_bytes(*length) as usize,
        ) else { return false };
        if output.len() != std::mem::size_of_val(&fields) {
            return false;
        }
        for (slot, value) in output.chunks_exact_mut(8).zip(fields) {
            slot.copy_from_slice(&value.to_le_bytes());
        }
        return true;
    }
    if count == 8 {
        let Some([generation, attempt, flags @ 0..=127, event, seen, capacity, count @ 0..=32,
            buffered @ 0..=1, jitter]) = words::<9>(input)
        else { return false };
        if output.len() != 48 || attempt < 0 {
            return false;
        }
        use ReadEvent::*;
        let events = [Start, Take, Seek, Close, Pump, Frame, End, Failed, Busy, Sought, Refused, Timer, Subscribe];
        let Some(&event) = usize::try_from(event).ok().and_then(|i| events.get(i)) else { return false };
        let mut queue = ReadQueue {
            generation: generation as u64,
            attempt,
            active: flags & 1 != 0,
            pending: flags & 2 != 0,
            ended: flags & 4 != 0,
            failed: flags & 8 != 0,
            seeking: flags & 16 != 0,
            scheduled: flags & 32 != 0,
            waiting: flags & 64 != 0,
        };
        let buffer = ReadBuffer { buffered: buffered != 0, capacity, count };
        let (action, work, delay) = queue.apply(event, seen as u64, &buffer, f64::from_bits(jitter as u64));
        let flags = [queue.active, queue.pending, queue.ended, queue.failed, queue.seeking, queue.scheduled, queue.waiting]
            .into_iter().rev().fold(0, |bits, field| (bits << 1) | u64::from(field));
        let fields = [queue.generation, queue.attempt as u64, flags, action as u64, work as u64, delay.to_bits()];
        for (slot, value) in output.chunks_exact_mut(8).zip(fields) {
            slot.copy_from_slice(&value.to_le_bytes());
        }
        return true;
    }
    if count == 0 {
        if let [valid] = output {
            let Some([width, height]) = words(input) else { return false };
            *valid = u8::from(valid_dimensions(width, height));
            return true;
        }
        if let Ok(bytes) = <&mut [u8; 8]>::try_from(&mut *output) {
            if input.len() >= 64 {
                let (fields, []) = input.as_chunks::<8>() else { return false };
                let Some(rate) = telegram_media_checks::stream_frame_rate(fields) else { return false };
                *bytes = rate.to_le_bytes();
                return true;
            }
            let Some([code, width, height]) = words(input) else { return false };
            let Some(format) = u32::try_from(code).ok().and_then(Format::from_code) else { return false };
            let (Ok(w), Ok(h)) = (usize::try_from(width), usize::try_from(height)) else { return false };
            let Some(count) = Frame::byte_count(format, w, h) else { return false };
            *bytes = (count as i64).to_le_bytes();
            return true;
        }
        let Some((result, [])) = output.split_first_chunk_mut::<24>() else {
            return false;
        };
        let (chunks, []) = input.as_chunks::<8>() else {
            return false;
        };
        let number = |word: &[u8; 8]| f64::from_le_bytes(*word);
        let (size, mode) = match chunks {
            [w, h, max_w, max_h] => {
                let Some((scale, size)) = FramePlan::fit(
                    Size::new(number(w), number(h)),
                    Size::new(number(max_w), number(max_h)),
                ) else {
                    return false;
                };
                (size, scale)
            }
            [width, height, w, h, a, b, c, d, format] => {
                let format = match u64::from_le_bytes(*format) {
                    0x4247_5241 => FrameFormat::Bgra,
                    0x3432_3076 => FrameFormat::VideoRangeNV12,
                    _ => FrameFormat::Other,
                };
                let Some(plan) = FramePlan::new(
                    i64::from_le_bytes(*width), i64::from_le_bytes(*height), Size::new(number(w), number(h)),
                    format, number(a), number(b), number(c), number(d),
                ) else {
                    return false;
                };
                let mode = match plan.conversion {
                    Conversion::Bgra => 0.0,
                    Conversion::Transfer => 1.0,
                    Conversion::OrientedNV12 { resample: false, .. } => 2.0,
                    Conversion::OrientedNV12 { resample: true, rotated: false } => 3.0,
                    Conversion::OrientedNV12 { resample: true, rotated: true } => 4.0,
                };
                (plan.transfer_size, mode)
            }
            _ => return false,
        };
        result[..8].copy_from_slice(&size.width.to_le_bytes());
        result[8..16].copy_from_slice(&size.height.to_le_bytes());
        result[16..].copy_from_slice(&mode.to_le_bytes());
        return true;
    }
    let Ok(place) = <&mut [u8; 1]>::try_from(output) else {
        return false;
    };
    if matches!(count, 6 | 7) {
        let Some(fields) = words(input) else { return false };
        place[0] = u8::from(telegram_media_checks::valid_reply(count == 7, fields));
        return true;
    }
    if count == 1 {
        let Some([w, h, width, height, row, element, offset, allocation]) = words(input) else {
            return false;
        };
        place[0] = u8::from(valid_dimensions(w, h) && valid_plane(width, height, row, element, offset, allocation));
        return true;
    }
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
        id.filter(|_| answer.state == 0)
    }

    fn pack(values: &[i64]) -> Vec<u8> {
        values.iter().flat_map(|v| v.to_le_bytes()).collect()
    }

    #[test]
    fn stream_budget_reserves_audio_and_releases_video() {
        let streams = id(surface_open(1, &pack(&[2, 1]))).unwrap();
        let mut result = [0];
        assert!(!surface_op(streams, &[0, 2], &mut result));
        assert!(!surface_op(streams, &[0, 0], &mut [0; 8]));
        for (op, audio, expected) in [(0, 0, 1), (0, 0, 0), (0, 1, 1), (0, 1, 0), (1, 0, 1), (0, 0, 1)] {
            assert!(surface_op(streams, &[op, audio], &mut result));
            assert_eq!(result, [expected]);
        }
        assert!(loom_bridge::loom_bridge_free(streams));
    }

    #[test]
    fn headers_have_an_exact_word_buffer_and_a_big_endian_length() {
        let packet = pack(&[4, 7, -3, 524288]);
        let mut out = [0; 36];
        assert!(check_planes(11, &packet, &mut out));
        assert_eq!(&out[..4], &21u32.to_be_bytes());
        assert_eq!(&out[4..12], &7i64.to_be_bytes());
        assert_eq!(&out[12..20], &(-3i64).to_be_bytes());
        assert_eq!(out[20], 1);
        assert_eq!(&out[21..25], &524288u32.to_be_bytes());
        for input in [&packet[..31], &packet[..24], &pack(&[13, 7, -3, -1])] {
            let mut result = vec![17; input.len() + 4];
            assert!(!check_planes(11, input, &mut result));
            assert!(result.iter().all(|&x| x == 17));
        }
        assert!(!check_planes(11, &packet, &mut [0; 35]));
        assert!(!check_planes(11, &packet, &mut [0; 37]));
    }

    #[test]
    fn command_check_uses_a_little_endian_tag_and_length_after_the_header() {
        let mut record = 257i64.to_be_bytes().to_vec();
        record.extend(7u32.to_le_bytes());
        record.extend(8u32.to_le_bytes());
        for kind in [9, 10] {
            let mut fields = [0u8; 160];
            assert!(check_planes(kind, &record, &mut fields));
            assert_eq!(&fields[..8], &257i64.to_le_bytes());
            assert_eq!(&fields[8..], &[0; 152]);
            assert!(!check_planes(kind, &record, &mut fields[..159]));
            assert!(!check_planes(kind, &record, &mut [0; 161]));
            assert!(!check_planes(kind, &record[..7], &mut fields));
            assert!(!check_planes(kind, &record[..15], &mut fields));
            let mut wrong = record.clone();
            wrong[12] = 9;
            assert!(!check_planes(kind, &wrong, &mut fields));
        }
    }

    #[test]
    fn read_actions_use_a_complete_snapshot() {
        let transition = |fields: &[i64]| {
            let mut output = [0; 48];
            check_planes(8, &pack(fields), &mut output).then(|| words::<6>(&output).unwrap())
        };
        let read = [0, 0, 0, 12, 0, 4, 0, 1, 0];
        let waiting = transition(&read).unwrap();
        assert_eq!(waiting, [0, 0, 67, 9, 1, 0]);
        let retry = transition(&[0, 0, waiting[2], 8, 0, 4, 0, 1, 0.5f64.to_bits() as i64]).unwrap();
        assert_eq!(retry, [0, 1, 97, 7, 0, 0.001f64.to_bits() as i64]);
        let seek = transition(&[0, 1, retry[2], 2, 0, 4, 0, 1, 0]).unwrap();
        assert_eq!(seek, [1, 0, 81, 6, 0, 0]);
        assert_eq!(transition(&[1, 0, seek[2], 11, 0, 4, 0, 1, 0]), Some([1, 0, 81, 0, 0, 0]));
        for (index, value) in [(1, -1), (2, -1), (2, 128), (3, -1), (3, 13), (3, 1 << 32), (6, -1), (6, 33), (7, 2)] {
            let mut invalid = read;
            invalid[index] = value;
            assert_eq!(transition(&invalid), None);
        }
        let input = pack(&read);
        let mut short = [1; 47];
        assert!(!check_planes(8, &input, &mut short));
        assert_eq!(short, [1; 47]);
        assert!(!check_planes(8, &input[..71], &mut [0; 48]));
    }

    #[test]
    fn native_and_portable_replies_use_exactly_ten_words() {
        let mut ok = [0];
        let facts = pack(&[4, 8, 0, 0, 9, 0, 0, -1, -1, 0]);
        assert!(check_planes(6, &facts, &mut ok) && ok == [0]);
        assert!(check_planes(7, &facts, &mut ok) && ok == [1]);
        for kind in [6, 7] {
            assert!(!check_planes(kind, &facts[..79], &mut ok));
            assert!(!check_planes(kind, &[0; 81], &mut ok));
            assert!(!check_planes(kind, &facts, &mut [0; 8]));
        }
    }

    #[test]
    fn packed_sizes_reject_invalid_frames_before_allocation() {
        let mut bytes = [0; 8];
        for (code, count) in [(0x42475241, 60), (0x34323076, 27), (0x34323066, 27), (0x76306138, 42)] {
            assert!(check_planes(0, &pack(&[code, 3, 5]), &mut bytes));
            assert_eq!(i64::from_le_bytes(bytes), count);
        }
        let mut valid = [0];
        for (w, h, ok) in [(8192, 2048, 1), (8192, 2049, 0), (8193, 1, 0), (i64::MAX, i64::MAX, 0), (1, -1, 0)] {
            assert!(check_planes(0, &pack(&[w, h]), &mut valid));
            assert_eq!(valid[0], ok);
            assert_eq!(check_planes(0, &pack(&[0x42475241, w, h]), &mut bytes), ok == 1);
            assert!(check_planes(1, &pack(&[w, h, 3, 5, 12, 4, 0, 60]), &mut valid));
            assert_eq!(valid[0], ok);
        }
    }

    #[test]
    fn frame_geometry_and_packed_plane() {
        let mut result = [0; 24];
        let bounds = [1280.0_f64, 720.0, 640.0, 360.0].map(|v| v.to_bits() as i64);
        assert!(check_planes(0, &pack(&bounds), &mut result));
        assert_eq!(result.as_chunks::<8>().0, &[640.0_f64, 359.0, 0.5].map(f64::to_le_bytes));
        let mut request = [0_i64; 9];
        request[..2].copy_from_slice(&[640, 360]);
        request[2..8].copy_from_slice(&[360.0_f64, 640.0, 0.0, -1.0, 1.0, 0.0].map(|v| v.to_bits() as i64));
        for (format, mode) in [(0x3432_3076, 4.0), (0x4247_5241, 0.0), (0, 1.0)] {
            request[8] = format;
            assert!(check_planes(0, &pack(&request), &mut result));
            assert_eq!(result.as_chunks::<8>().0, &[640.0_f64, 360.0, mode].map(f64::to_le_bytes));
        }
        assert!(!check_planes(0, &pack(&request), &mut result[..23]));
        assert!(!check_planes(0, &pack(&request[..8]), &mut result));
        for (row, valid) in [(7680, 1), (64, 0), (i64::MAX, 0)] {
            let mut ok = [2];
            assert!(check_planes(1, &pack(&[1920, 1080, 1920, 1080, row, 4, 0, 8294400]), &mut ok));
            assert_eq!(ok, [valid]);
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
        assert!(check_planes(2, &planes, &mut ok));
        assert_eq!(ok[0], 1);
        assert!(!check_planes(2, &planes[..3], &mut ok));
    }
}
