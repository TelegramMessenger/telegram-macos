use loom_bridge::{LoomBridgeAnswer, find, keep};
use std::sync::Mutex;
use telegram_media_mix::{
    Circle, Color, Decoration, Matrix, Order, Picture, Resampler, Size, Transform, Turn,
    place_into,
};

type KeptResampler = Mutex<(Option<Resampler>, Vec<[f32; 2]>)>;

struct PlaceRequest {
    src: Size,
    dst: Size,
    transform: Transform,
}

fn u32s<const N: usize>(input: &[u8]) -> Option<[u32; N]> {
    if input.len() != N * 4 {
        return None;
    }
    let chunks = input.as_chunks::<4>().0;
    Some(std::array::from_fn(|i| u32::from_le_bytes(chunks[i])))
}

fn u64s<const N: usize>(input: &[u8]) -> Option<[u64; N]> {
    if input.len() != N * 8 {
        return None;
    }
    let chunks = input.as_chunks::<8>().0;
    Some(std::array::from_fn(|i| u64::from_le_bytes(chunks[i])))
}

fn resample_open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || {
        if id != 0 {
            if !input.is_empty() {
                return None;
            }
            let kept = find::<KeptResampler>(id)?;
            let guard = kept.lock().ok()?;
            return Some(Mutex::new((guard.0.clone(), Vec::<[f32; 2]>::new())));
        }
        let [input_rate, output_rate] = u32s::<2>(input)?;
        Some(Mutex::new((Some(Resampler::new(input_rate, output_rate)?), Vec::<[f32; 2]>::new())))
    })
}

fn resample_write(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Ok(place) = <&mut [u8; 8]>::try_from(output) else {
        return false;
    };
    let (frames, []) = input.as_chunks::<8>() else {
        return false;
    };
    let Some(kept) = find::<KeptResampler>(id) else {
        return false;
    };
    let Ok(mut guard) = kept.lock() else {
        return false;
    };
    let (resampler, pending) = &mut *guard;
    let Some(resampler) = resampler.as_mut() else {
        return false;
    };
    pending.clear();
    let mut chunk = [[0.0f32; 2]; 256];
    for group in frames.chunks(256) {
        for (slot, raw) in chunk.iter_mut().zip(group) {
            *slot = [
                f32::from_le_bytes([raw[0], raw[1], raw[2], raw[3]]),
                f32::from_le_bytes([raw[4], raw[5], raw[6], raw[7]]),
            ];
        }
        resampler.write(&chunk[..group.len()], pending);
    }
    *place = (pending.len() as u64).to_le_bytes();
    true
}

fn resample_finish(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !input.is_empty() {
        return false;
    }
    let Ok(place) = <&mut [u8; 8]>::try_from(output) else {
        return false;
    };
    let Some(kept) = find::<KeptResampler>(id) else {
        return false;
    };
    let Ok(mut guard) = kept.lock() else {
        return false;
    };
    let (resampler, pending) = &mut *guard;
    pending.clear();
    if let Some(resampler) = resampler.take() {
        resampler.finish(pending);
    }
    *place = (pending.len() as u64).to_le_bytes();
    true
}

fn resample_read(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !input.is_empty() {
        return false;
    }
    let Some(kept) = find::<KeptResampler>(id) else {
        return false;
    };
    let Ok(mut guard) = kept.lock() else {
        return false;
    };
    let pending = &mut guard.1;
    let (slots, []) = output.as_chunks_mut::<8>() else {
        return false;
    };
    if slots.len() != pending.len() {
        return false;
    }
    for (dst, &[left, right]) in slots.iter_mut().zip(pending.iter()) {
        dst[..4].copy_from_slice(&left.to_le_bytes());
        dst[4..].copy_from_slice(&right.to_le_bytes());
    }
    pending.clear();
    true
}

fn place_open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || {
        if id != 0 {
            return None;
        }
        let [sw, sh, dw, dh, m11, m12, m21, m22, tx, ty] = u64s::<10>(input)?;
        let src = Size { width: usize::try_from(sw).ok()?, height: usize::try_from(sh).ok()? };
        let dst = Size { width: usize::try_from(dw).ok()?, height: usize::try_from(dh).ok()? };
        let transform = Transform {
            matrix: [f64::from_bits(m11), f64::from_bits(m12), f64::from_bits(m21), f64::from_bits(m22)],
            translation: [f64::from_bits(tx), f64::from_bits(ty)],
        };
        Some(PlaceRequest { src, dst, transform })
    })
}

fn place_run(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(req) = find::<PlaceRequest>(id) else {
        return false;
    };
    place_into(input, req.src, req.dst, req.transform, output)
}

fn frame_size(id: u64) -> Size {
    Size {
        width: (id & 0xffff) as usize,
        height: ((id >> 16) & 0xffff) as usize,
    }
}

fn nv12(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let stride = (id >> 32) as usize;
    frame_size(id)
        .unpack_nv12(input, (stride != 0).then_some(stride), output)
        .is_some()
}

fn frame_format(id: u64) -> Option<(Size, Color, Order, usize)> {
    let [_, _, _, _, matrix, full, blue, processors] = id.to_le_bytes();
    if matrix > 1 || full > 1 || blue > 1 || !(1..=4).contains(&processors) {
        return None;
    }
    let color = Color {
        matrix: if matrix == 0 {
            Matrix::Bt601
        } else {
            Matrix::Bt709
        },
        full_range: full == 1,
    };
    let order = if blue == 1 { Order::Bgra } else { Order::Rgba };
    Some((frame_size(id), color, order, processors.into()))
}

fn pixels(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    frame_format(id).is_some_and(|(size, color, order, processors)| {
        color
            .pixels(input, size, order, processors, output)
            .is_some()
    })
}

fn planes(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    frame_format(id).is_some_and(|(size, color, order, processors)| {
        color
            .planes(input, size, order, processors, output)
            .is_some()
    })
}

fn decoration(input: &[u8]) -> Option<Decoration<'_>> {
    let (header, pixels) = input.split_at_checked(20)?;
    let [frames, width, height, columns, rows] = u32s::<5>(header)?.map(|number| number as usize);
    let (watermark, planes) = pixels.split_at_checked(width.checked_mul(height)?.checked_mul(4)?)?;
    Some(Decoration {
        watermark: Picture { size: Size { width, height }, rgba: watermark },
        planes: Picture { size: Size { width: columns, height: rows }, rgba: planes },
        frames,
    })
}

fn circle_open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || {
        let (size, color, ..) = frame_format(id)?;
        Some(Mutex::new(Circle::new(size.width, color, decoration(input))?))
    })
}

fn circle_aim(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let (Some([width, height, turn, frame]), [done]) = (u32s::<4>(input), output) else {
        return false;
    };
    let turns = [Turn::None, Turn::Quarter, Turn::Half, Turn::ThreeQuarters];
    let (Some(&turn), Some(kept)) = (turns.get(turn as usize), find::<Mutex<Circle>>(id)) else {
        return false;
    };
    let Ok(mut circle) = kept.lock() else {
        return false;
    };
    let size = Size { width: width as usize, height: height as usize };
    *done = circle.aim(size, turn, frame as usize).is_some().into();
    *done == 1
}

fn circle_draw(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(kept) = find::<Mutex<Circle>>(id) else {
        return false;
    };
    kept.lock().is_ok_and(|circle| circle.draw(input, output).is_some())
}

loom_bridge::border! {
    answer telegram_media_mix_circle_open = circle_open;
    answer telegram_media_mix_resample_open = resample_open;
    answer telegram_media_mix_place_open = place_open;
}

loom_bridge::border! {
    fill telegram_media_mix_resample_write = resample_write;
    fill telegram_media_mix_resample_finish = resample_finish;
    fill telegram_media_mix_resample_read = resample_read;
    fill telegram_media_mix_place_run = place_run;
    fill telegram_media_mix_pixels = pixels;
    fill telegram_media_mix_planes = planes;
    fill telegram_media_mix_nv12 = nv12;
    fill telegram_media_mix_circle_aim = circle_aim;
    fill telegram_media_mix_circle_draw = circle_draw;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nv12_accepts_packed_rows_and_a_short_last_row() {
        let size = 3 | (3 << 16);
        let input = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 20, 11, 21, 12, 22, 13, 23];
        let padded = [
            1, 2, 3, 0, 4, 5, 6, 0, 7, 8, 9, 0, 10, 20, 11, 21, 12, 22, 13, 23,
        ];
        let mut result = [0; 17];
        for (id, source) in [(size, &input[..]), (size | (4 << 32), &padded[..])] {
            assert!(nv12(id, source, &mut result));
            assert_eq!(
                result,
                [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 20, 21, 22, 23]
            );
            assert!(!nv12(id, &source[1..], &mut result));
            assert!(!nv12(id, source, &mut result[..16]));
        }
        for stride in [1, 3, u32::MAX] {
            assert!(!nv12(
                size | (u64::from(stride) << 32),
                &padded,
                &mut result
            ));
        }
    }

    #[test]
    fn conversion_uses_the_whole_frame_and_the_given_channel_order() {
        let rgba = u64::from_le_bytes([1, 0, 1, 0, 0, 1, 0, 1]);
        let bgra = u64::from_le_bytes([1, 0, 1, 0, 0, 1, 1, 4]);
        let mut yuv = [0; 3];
        assert!(planes(rgba, &[255, 0, 0, 255], &mut yuv));
        assert_eq!(yuv, [76, 85, 255]);
        let mut out = [0; 4];
        assert!(pixels(bgra, &yuv, &mut out));
        assert_eq!(out, [0, 0, 254, 255]);
        for bad in [0, rgba + 1, rgba | 2 << 32, bgra | 2 << 48, bgra | 1 << 56] {
            assert!(!planes(bad, &out, &mut yuv));
            assert!(!pixels(bad, &yuv, &mut out));
        }
        assert!(!planes(rgba, &out[..3], &mut yuv));
        assert!(!pixels(bgra, &yuv, &mut out[..3]));
    }

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        (answer.state == 0 && answer.id != 0).then_some(answer.id)
    }

    fn open_resampler() -> u64 {
        let rates: Vec<_> = [44100u32, 48000]
            .into_iter()
            .flat_map(u32::to_le_bytes)
            .collect();
        id(resample_open(0, &rates)).unwrap()
    }

    fn read_frames(handle: u64, count: [u8; 8]) -> Vec<u8> {
        let mut bytes = vec![0; u64::from_le_bytes(count) as usize * 8];
        assert!(resample_read(handle, &[], &mut bytes));
        bytes
    }

    #[test]
    fn copied_resamplers_match_one_pass_through_the_last_frame() {
        let frames: Vec<_> = (0..770)
            .map(|i| [i as f32 / 1024.0, (i % 7) as f32 / 4.0 - 0.75])
            .collect();
        let bytes = |stereo: &[[f32; 2]]| {
            stereo
                .as_flattened()
                .iter()
                .flat_map(|x| x.to_le_bytes())
                .collect::<Vec<_>>()
        };
        let mut reference = Resampler::new(44100, 48000).unwrap();
        let mut expected = Vec::new();
        reference.write(&frames, &mut expected);
        reference.finish(&mut expected);
        let expected = bytes(&expected);

        let original = open_resampler();
        let input = bytes(&frames);
        let (first, rest) = input.split_at(257 * 8);
        let mut count = [0; 8];
        assert!(resample_write(original, first, &mut count));
        let prefix = read_frames(original, count);
        let copy = id(resample_open(original, &[])).unwrap();
        assert_ne!(copy, original);

        for (handle, block) in [(original, rest.len()), (copy, 255 * 8)] {
            let mut actual = prefix.clone();
            for chunk in rest.chunks(block) {
                assert!(resample_write(handle, chunk, &mut count));
                actual.extend(read_frames(handle, count));
            }
            assert!(resample_finish(handle, &[], &mut count));
            let tail = read_frames(handle, count);
            assert!(!tail.is_empty());
            actual.extend(tail);
            assert!(loom_bridge::loom_bridge_free(handle));
            assert_eq!(actual, expected);
        }
    }

    #[test]
    fn media_mix_border_validates_inputs_and_runs() {
        let bad_rate: [u8; 8] = [0; 8];
        assert!(id(resample_open(0, &bad_rate)).is_none());
        let resampler = open_resampler();
        let mut count_out = [0u8; 8];
        assert!(!resample_write(resampler, &[0u8; 7], &mut count_out));
        let input: Vec<u8> = (0..100).flat_map(|_| [0.5f32.to_le_bytes(), (-0.5f32).to_le_bytes()].concat()).collect();
        assert!(resample_write(resampler, &input, &mut count_out));
        let mut pcm = read_frames(resampler, count_out);
        assert!(resample_finish(resampler, &[], &mut count_out));
        pcm.extend(read_frames(resampler, count_out));
        assert_eq!(pcm.len() / 8, 109);

        let req_args: Vec<u8> = [
            4u64,
            4,
            2,
            2,
            0.5f64.to_bits(),
            0.0f64.to_bits(),
            0.0f64.to_bits(),
            0.5f64.to_bits(),
            0.0f64.to_bits(),
            0.0f64.to_bits(),
        ]
        .into_iter()
        .flat_map(u64::to_le_bytes)
        .collect();
        let req = id(place_open(0, &req_args)).unwrap();
        let src = vec![128u8; 4 * 4 + 2 * 2 * 2];
        let mut dst = vec![0u8; 2 * 2 + 1 * 1 * 2];
        assert!(place_run(req, &src, &mut dst));
        assert!(!place_run(req, &src[..4], &mut dst));
        for handle in [resampler, req] {
            assert!(loom_bridge::loom_bridge_free(handle));
        }
    }
}
