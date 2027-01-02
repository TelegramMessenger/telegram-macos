use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::Mutex;
use telegram_sound::{Capture, Captions, Message, packets, stored_samples, voice_packets};

type KeptPages = Mutex<(Message, Vec<u8>)>;
type KeptLevels = Mutex<Capture>;
type KeptCaptions = Mutex<Captions>;

fn read_u32(rest: &mut &[u8]) -> Option<u32> {
    let (head, tail) = rest.split_first_chunk::<4>()?;
    *rest = tail;
    Some(u32::from_le_bytes(*head))
}

fn read_f64(rest: &mut &[u8]) -> Option<f64> {
    let (head, tail) = rest.split_first_chunk::<8>()?;
    *rest = tail;
    Some(f64::from_le_bytes(*head))
}

fn pages_open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    let make = || match id {
        0 => {
            let (head, rest) = input.split_first_chunk::<6>()?;
            let serial = u32::from_le_bytes(head[0..4].try_into().ok()?);
            let lookahead = u16::from_le_bytes(head[4..6].try_into().ok()?);
            let version = std::str::from_utf8(rest).ok()?;
            let mut initial = Vec::new();
            let message = Message::new(serial, lookahead, version, &mut initial);
            Some((message, initial))
        }
        _ => input
            .is_empty()
            .then(|| find::<KeptPages>(id)?.lock().ok().map(|state| (state.0.clone(), Vec::new())))
            .flatten(),
    };
    keep(|_| 0, || make().map(Mutex::new))
}

fn pages_next(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let kept = find::<KeptPages>(id)?;
        let mut state = kept.lock().ok()?;
        let (message, initial) = &mut *state;
        let Some((&op, mut rest)) = input.split_first() else {
            return Some(std::mem::take(initial));
        };
        match op {
            1 => {
                let mut out = Vec::with_capacity(8 + rest.len());
                out.extend_from_slice(&[0; 8]);
                if !message.take_frames(rest, &mut out) {
                    return None;
                }
                out[0..8].copy_from_slice(&message.duration().to_le_bytes());
                Some(out)
            }
            2 => {
                let (&flags, tail) = rest.split_first()?;
                rest = tail;
                let count = usize::try_from(read_u32(&mut rest)?).ok()?;
                let mut ogg = Vec::new();
                let mut ok = true;
                for _ in 0..count {
                    let size = usize::try_from(read_u32(&mut rest)?).ok()?;
                    let (packet, next) = rest.split_at_checked(size)?;
                    rest = next;
                    if ok && !message.push_packet(Some(packet), &mut ogg) {
                        ok = false;
                    }
                }
                if !rest.is_empty() {
                    return None;
                }
                if ok && flags & 1 != 0 {
                    ok = message.push_packet(None, &mut ogg);
                }
                if ok && flags & 2 != 0 {
                    ok = message.complete_finish(&mut ogg);
                }
                let mut out = Vec::with_capacity(9 + ogg.len());
                out.push(u8::from(ok));
                out.extend_from_slice(&message.duration().to_le_bytes());
                out.extend_from_slice(&ogg);
                Some(out)
            }
            3 if rest.is_empty() => {
                if message.is_failed() {
                    return None;
                }
                let mut out = Vec::new();
                if message.is_open() {
                    message.flush(&mut out);
                }
                Some(out)
            }
            4 if rest.is_empty() => {
                let mut out = Vec::new();
                match message.take_finish_frames(&mut out) {
                    None => Some(vec![0]),
                    Some(true) => Some(vec![1]),
                    Some(false) => {
                        let mut reply = Vec::with_capacity(1 + out.len());
                        reply.push(2);
                        reply.extend_from_slice(&out);
                        Some(reply)
                    }
                }
            }
            5 if rest.is_empty() => Some(vec![u8::from(message.is_open()), u8::from(message.is_finished())]),
            _ => None,
        }
    })
}

fn read_packets(mode: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| match mode {
        0 => {
            let (list, end) = packets(input)?;
            let total = 16usize
                .checked_add(list.len().checked_mul(8)?)?
                .checked_add(list.iter().try_fold(0usize, |sum, packet| sum.checked_add(packet.len()))?)?;
            let mut out = Vec::with_capacity(total);
            out.extend_from_slice(&end.to_le_bytes());
            out.extend_from_slice(&(list.len() as u64).to_le_bytes());
            for packet in &list {
                out.extend_from_slice(&(packet.len() as u64).to_le_bytes());
                out.extend_from_slice(packet);
            }
            Some(out)
        }
        1 => {
            let (skipped, left, list) = voice_packets(input)?;
            let total = 16usize
                .checked_add(list.len().checked_mul(4)?)?
                .checked_add(list.iter().try_fold(0usize, |sum, packet| sum.checked_add(packet.len()))?)?;
            let mut out = Vec::with_capacity(total);
            out.extend_from_slice(&(u32::try_from(skipped).ok()?).to_le_bytes());
            out.extend_from_slice(&(left as u64).to_le_bytes());
            out.extend_from_slice(&(u32::try_from(list.len()).ok()?).to_le_bytes());
            for packet in &list {
                out.extend_from_slice(&(u32::try_from(packet.len()).ok()?).to_le_bytes());
                out.extend_from_slice(packet);
            }
            Some(out)
        }
        _ => None,
    })
}

fn stored(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Ok(place) = <&mut [u8; 8]>::try_from(output) else {
        return false;
    };
    *place = stored_samples(input).to_le_bytes();
    true
}

fn levels_open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    let make = || match id {
        0 => input.is_empty().then(Capture::default),
        _ => input
            .is_empty()
            .then(|| find::<KeptLevels>(id)?.lock().ok().map(|state| state.clone()))
            .flatten(),
    };
    keep(|_| 0, || make().map(Mutex::new))
}

fn levels_peaks(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let kept = find::<KeptLevels>(id)?;
        let mut capture = kept.lock().ok()?;
        let Some((&op, mut rest)) = input.split_first() else {
            let peaks = capture.peaks();
            let mut out = Vec::with_capacity(peaks.len().checked_mul(2)?);
            for &sample in peaks {
                out.extend_from_slice(&sample.to_le_bytes());
            }
            return Some(out);
        };
        let mut out = Vec::new();
        match op {
            0 => capture.set_rate(i64::from_le_bytes(rest.try_into().ok()?)),
            1 => capture.receive(rest, &mut out),
            2 => capture.consume(rest, &mut out),
            3 if rest.is_empty() => capture.finish_rate(&mut out),
            4 if rest.is_empty() => out = capture.tap_tail(),
            5 if rest.is_empty() => out = capture.held().to_vec(),
            6 if rest.is_empty() => capture.clear_pending(),
            7 if rest.is_empty() => capture.clear_rate(),
            8 if rest.is_empty() => capture.reset_levels(),
            9 => capture.meter(rest, |_| {}),
            10 => {
                let (&paused, tail) = rest.split_first()?;
                rest = tail;
                let timestamp = read_f64(&mut rest)?;
                let (levels, report) = capture.meter_and_throttle(rest, timestamp, paused != 0);
                out.reserve(1 + levels.len() * 4);
                out.push(u8::from(report));
                for level in levels {
                    out.extend_from_slice(&level.to_le_bytes());
                }
            }
            11 => {
                let (&paused, tail) = rest.split_first()?;
                rest = tail;
                let lower = read_f64(&mut rest)?;
                let upper = read_f64(&mut rest)?;
                let duration = read_f64(&mut rest)?;
                if !rest.is_empty() {
                    return None;
                }
                out.push(Capture::plan_trim(paused != 0, lower, upper, duration));
            }
            12 => {
                let lower = read_f64(&mut rest)?;
                let upper = read_f64(&mut rest)?;
                let duration = read_f64(&mut rest)?;
                if !rest.is_empty() {
                    return None;
                }
                capture.trim_range(lower, upper, duration);
            }
            13 => {
                let stored = read_f64(&mut rest)?;
                let whole = read_f64(&mut rest)?;
                if !rest.is_empty() {
                    return None;
                }
                out.push(u8::from(capture.keep_stored(stored, whole)));
            }
            14 => {
                let buckets = usize::try_from(u64::from_le_bytes(rest.try_into().ok()?)).ok()?;
                let built = capture.waveform(buckets)?;
                out.reserve(4usize.checked_add(built.samples.len().checked_mul(2)?)?);
                out.extend_from_slice(&built.peak.to_le_bytes());
                for &sample in &built.samples {
                    out.extend_from_slice(&sample.to_le_bytes());
                }
            }
            15 if rest.is_empty() => capture.reset_timestamp(),
            16 => {
                let encoded = read_f64(&mut rest)?;
                if !rest.is_empty() {
                    return None;
                }
                out.extend_from_slice(&capture.effective_duration(encoded).to_le_bytes());
            }
            _ => return None,
        }
        Some(out)
    })
}

fn captions_open(rate: u64, input: &[u8]) -> LoomBridgeAnswer {
    let make = || Captions::new(i64::try_from(rate).ok().filter(|_| input.is_empty())?);
    keep(|_| 0, || make().map(Mutex::new))
}

fn captions_convert(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let ([samples @ .., total], []) = output.as_chunks_mut::<4>() else {
        return false;
    };
    let Some(kept) = find::<KeptCaptions>(id) else {
        return false;
    };
    let Ok(mut captions) = kept.lock() else {
        return false;
    };
    let Some(made) = captions
        .convert(input, samples)
        .and_then(|made| u32::try_from(made).ok())
    else {
        return false;
    };
    *total = made.to_le_bytes();
    true
}

loom_bridge::border! {
    answer telegram_sound_pages_open = pages_open;
    answer telegram_sound_pages_next = pages_next;
    answer telegram_sound_packets = read_packets;
    answer telegram_sound_levels_open = levels_open;
    answer telegram_sound_levels_peaks = levels_peaks;
    answer telegram_sound_captions_open = captions_open;
}

loom_bridge::border! {
    fill telegram_sound_stored_samples = stored;
    fill telegram_sound_captions_convert = captions_convert;
    fill telegram_story_waveform_add = telegram_sound::story_waveform_wire;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok();
        id.filter(|_| answer.state == 0)
    }

    #[test]
    fn pages_round_trip_and_reject_bad_lengths() {
        assert!(id(pages_open(0, &[1, 2, 3])).is_none());
        let mut open_args = 9u32.to_le_bytes().to_vec();
        open_args.extend_from_slice(&312u16.to_le_bytes());
        open_args.extend_from_slice(b"libopus 1.6.1");
        let writer = id(pages_open(0, &open_args)).unwrap();
        let headers = find::<Vec<u8>>(id(pages_next(writer, &[])).unwrap()).unwrap().to_vec();
        assert!(headers.starts_with(b"OggS"));
        assert_eq!(find::<Vec<u8>>(id(pages_next(writer, &[])).unwrap()).unwrap().as_slice(), &[]);
        assert!(id(pages_open(writer, &[0])).is_none());
        let cloned = id(pages_open(writer, &[])).unwrap();
        let mut take_in = vec![1];
        take_in.extend_from_slice(&vec![0u8; 1920]);
        let taken = find::<Vec<u8>>(id(pages_next(writer, &take_in)).unwrap()).unwrap().to_vec();
        assert_eq!(taken.len(), 8 + 1920);
        let mut push_in = vec![2, 0];
        push_in.extend_from_slice(&1u32.to_le_bytes());
        push_in.extend_from_slice(&3u32.to_le_bytes());
        push_in.extend_from_slice(&[5, 6, 7]);
        let pushed = find::<Vec<u8>>(id(pages_next(writer, &push_in)).unwrap()).unwrap().to_vec();
        assert_eq!(pushed[0], 1);
        let fin_frames = find::<Vec<u8>>(id(pages_next(writer, &[4])).unwrap()).unwrap().to_vec();
        assert_eq!(fin_frames[0], 2);
        assert_eq!(fin_frames.len(), 1 + 1920);
        let mut fin_push = vec![2, 2];
        fin_push.extend_from_slice(&1u32.to_le_bytes());
        fin_push.extend_from_slice(&3u32.to_le_bytes());
        fin_push.extend_from_slice(&[8, 9, 10]);
        let fin_out = find::<Vec<u8>>(id(pages_next(writer, &fin_push)).unwrap()).unwrap().to_vec();
        assert_eq!(fin_out[0], 1);
        let mut file = headers;
        file.extend_from_slice(&pushed[9..]);
        file.extend_from_slice(&fin_out[9..]);
        let unpacked = find::<Vec<u8>>(id(read_packets(1, &file)).unwrap()).unwrap().to_vec();
        assert_eq!(u32::from_le_bytes(unpacked[0..4].try_into().unwrap()), 312);
        assert_eq!(u64::from_le_bytes(unpacked[4..12].try_into().unwrap()), 960);
        assert_eq!(u32::from_le_bytes(unpacked[12..16].try_into().unwrap()), 2);
        assert!(id(read_packets(2, &file)).is_none());
        let cloned_fin = find::<Vec<u8>>(id(pages_next(cloned, &[4])).unwrap()).unwrap().to_vec();
        assert_eq!(cloned_fin[0], 2);
        let mut count = [0u8; 8];
        assert!(!stored(0, &file, &mut [0; 7]));
        assert!(stored(0, &file, &mut count));
        assert_eq!(i64::from_le_bytes(count), 960);
    }

    #[test]
    fn capture_wire_steps_and_rejects_bad_inputs() {
        let capture = id(levels_open(0, &[])).unwrap();
        let read = |input: &[u8]| -> Option<Vec<u8>> {
            let key = id(levels_peaks(capture, input))?;
            Some(find::<Vec<u8>>(key)?.to_vec())
        };
        assert!(read(&[0, 1, 2, 3]).is_none());
        assert!(read(&[3, 0]).is_none());
        assert!(read(&[4, 0]).is_none());
        assert!(read(&[5, 0]).is_none());
        assert!(read(&[6, 0]).is_none());
        assert!(read(&[7, 0]).is_none());
        assert!(read(&[8, 0]).is_none());
        assert!(read(&[17]).is_none());
        let mut set = vec![0];
        set.extend_from_slice(&16_000i64.to_le_bytes());
        assert_eq!(read(&set), Some(Vec::new()));
        let mut recv = vec![1];
        for sample in [1000i16, -2000] {
            recv.extend_from_slice(&sample.to_le_bytes());
        }
        assert_eq!(read(&recv), Some(Vec::new()));
        let tap = read(&[4]).unwrap();
        assert_eq!(tap.len(), 12);
        assert_eq!(read(&[5]).unwrap().len(), 6);
        assert_eq!(read(&[3]), Some(Vec::new()));
        assert_eq!(read(&[5]).unwrap().len(), 12);
        assert_eq!(read(&[6]), Some(Vec::new()));
        assert_eq!(read(&[5]), Some(Vec::new()));
        assert_eq!(read(&[7]), Some(Vec::new()));
        let mut silent = vec![9];
        for sample in [4000i16; 100] {
            silent.extend_from_slice(&sample.to_le_bytes());
        }
        assert_eq!(read(&silent), Some(Vec::new()));
        assert_eq!(read(&[]).unwrap(), 4000i16.to_le_bytes());
        assert_eq!(read(&[8]), Some(Vec::new()));
        assert_eq!(read(&[]), Some(Vec::new()));
    }

    #[test]
    fn levels_and_waveform_reject_bad_inputs() {
        assert!(id(levels_open(0, &[1])).is_none());
        let meter = id(levels_open(0, &[])).unwrap();
        let read = |input: &[u8]| -> Option<Vec<u8>> {
            let key = id(levels_peaks(meter, input))?;
            Some(find::<Vec<u8>>(key)?.to_vec())
        };
        let mut add = vec![10, 0];
        add.extend_from_slice(&1.0f64.to_le_bytes());
        for _ in 0..1200 {
            add.extend_from_slice(&4000i16.to_le_bytes());
        }
        let added = read(&add).unwrap();
        assert_eq!(added[0], 1);
        assert_eq!(f32::from_le_bytes(added[1..5].try_into().unwrap()), 1.0);
        let mut wf = vec![14];
        wf.extend_from_slice(&10u64.to_le_bytes());
        assert!(read(&wf).is_some());
        let mut bad_wf = vec![14];
        bad_wf.extend_from_slice(&0u64.to_le_bytes());
        assert!(read(&bad_wf).is_none());
        let mut plan = vec![11, 1];
        for v in [0.0f64, 0.5, 1.0] {
            plan.extend_from_slice(&v.to_le_bytes());
        }
        assert_eq!(read(&plan), Some(vec![2]));
        let mut trim = vec![12];
        for v in [0.0f64, 0.5, 1.0] {
            trim.extend_from_slice(&v.to_le_bytes());
        }
        assert_eq!(read(&trim), Some(Vec::new()));
        let mut kept = vec![13];
        for v in [0.5f64, 1.0] {
            kept.extend_from_slice(&v.to_le_bytes());
        }
        assert_eq!(read(&kept), Some(vec![1]));
        let mut dur = vec![16];
        dur.extend_from_slice(&1.0f64.to_le_bytes());
        assert_eq!(read(&dur).unwrap(), 0.5f64.to_le_bytes());
        assert!(read(&[11, 1, 0]).is_none());
        assert!(read(&[15, 0]).is_none());
    }

    #[test]
    fn captions_check_rates_objects_and_sizes() {
        for rate in [0, 7_999, 192_001, u64::MAX] {
            assert!(id(captions_open(rate, &[])).is_none(), "{rate}");
        }
        assert!(id(captions_open(48_000, &[0])).is_none());
        let input: Vec<u8> = (0..2_880i16)
            .flat_map(|at| (at * 11).to_le_bytes())
            .collect();
        let captions = id(captions_open(48_000, &[])).unwrap();
        let fresh = id(captions_open(48_000, &[])).unwrap();
        let levels = id(levels_open(0, &[])).unwrap();
        let mut output = vec![7u8; 962 * 4];
        for (wrong, sound) in [(u64::MAX, &input), (levels, &input)] {
            assert!(!captions_convert(wrong, sound, &mut output));
        }
        for size in [0, 3, 4, 944 * 4, 945 * 4 - 1, 945 * 4 + 1] {
            assert!(
                !captions_convert(captions, &input, &mut output[..size]),
                "{size}"
            );
        }
        assert!(output.iter().all(|&byte| byte == 7));
        let mut least = vec![0u8; 945 * 4];
        assert!(captions_convert(captions, &input, &mut output));
        assert!(captions_convert(fresh, &input, &mut least));
        assert_eq!(output[..944 * 4], least[..944 * 4]);
        assert_eq!(output[961 * 4..], 944u32.to_le_bytes());
        assert_eq!(least[944 * 4..], 944u32.to_le_bytes());
        for sound in [&[][..], &[1]] {
            assert!(captions_convert(captions, sound, &mut output[..4]));
            assert_eq!(output[..4], [0; 4]);
        }
    }

    #[test]
    fn captions_fit_into_the_room_that_swift_gives() {
        for rate in (8_000..=192_000)
            .step_by(61)
            .chain([16_000, 44_100, 48_000, 192_000])
        {
            let captions = id(captions_open(rate, &[])).unwrap();
            for count in [1, 2, 3, 40, 441, 7, 1_025, 1, 90] {
                let last = count * 16_000 / rate as usize + 1;
                let mut output = vec![0u8; (last + 1) * 4];
                assert!(
                    captions_convert(captions, &vec![1; count * 2], &mut output),
                    "{rate} {count}"
                );
            }
        }
    }
}
