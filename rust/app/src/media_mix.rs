use loom_bridge::{LoomBridgeAnswer, find, keep};
use std::sync::Mutex;
use telegram_media_mix::{
    Circle, Color, Decoration, Matrix, Order, Picture, Resampler, Size, Transform, Turn,
    place_into,
};

type KeptResampler = Mutex<Resampler>;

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

fn resample_open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || {
        let [input_rate, output_rate] = u32s::<2>(input)?;
        Some(Mutex::new(Resampler::new(input_rate, output_rate)?))
    })
}

fn resample_write(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let (samples, []) = input.as_chunks::<4>() else {
        return false;
    };
    let (slots, []) = output.as_chunks_mut::<4>() else {
        return false;
    };
    let (Some((count, slots)), Some(kept)) = (slots.split_first_mut(), find::<KeptResampler>(id)) else {
        return false;
    };
    let Ok(mut resampler) = kept.lock() else {
        return false;
    };
    let frames: Vec<_> = samples.iter().map(|sample| [f32::from_le_bytes(*sample); 2]).collect();
    let mut sound = Vec::with_capacity(slots.len());
    resampler.write(&frames, &mut sound);
    let (Some(slots), Ok(length)) = (slots.get_mut(..sound.len()), u32::try_from(sound.len())) else {
        return false;
    };
    *count = length.to_le_bytes();
    for (slot, [sample, _]) in slots.iter_mut().zip(sound) {
        *slot = sample.to_le_bytes();
    }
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

    fn open_resampler(input: u32, output: u32) -> Option<u64> {
        id(resample_open(0, &[input, output].map(u32::to_le_bytes).concat()))
    }

    fn bytes(samples: &[f32]) -> Vec<u8> {
        samples.iter().flat_map(|sample| sample.to_le_bytes()).collect()
    }

    fn voice(count: usize) -> Vec<f32> {
        (0..count).map(|i| (i * 37 % 101) as f32 / 101.0 - 0.5).collect()
    }

    fn resampled(handle: u64, samples: &[f32], room: usize) -> Option<Vec<u8>> {
        let mut output = vec![9; 4 + room * 4];
        resample_write(handle, &bytes(samples), &mut output).then(|| {
            let (count, sound) = output.split_first_chunk().unwrap();
            sound[..u32::from_le_bytes(*count) as usize * 4].to_vec()
        })
    }

    #[test]
    fn a_voice_in_pieces_is_the_voice_in_one_piece_and_always_fits() {
        for (input, output) in [(44_100, 48_000), (8_000, 48_000), (16_000, 48_000), (96_000, 48_000), (192_000, 48_000), (11_025, 48_000)] {
            let samples = voice(9_000);
            let mut expected = Vec::new();
            let frames: Vec<_> = samples.iter().map(|sample| [*sample; 2]).collect();
            Resampler::new(input, output).unwrap().write(&frames, &mut expected);
            let expected: Vec<_> = expected.iter().map(|frame| frame[0]).collect();
            assert!(expected.len() > 1_000);
            for block in [1, 7, 256, 441, 9_000] {
                let handle = open_resampler(input, output).unwrap();
                let mut actual = Vec::new();
                for piece in samples.chunks(block) {
                    let room = piece.len() * output as usize / input as usize + 1;
                    actual.extend(resampled(handle, piece, room).unwrap());
                }
                assert!(loom_bridge::loom_bridge_free(handle));
                assert_eq!(actual, bytes(&expected), "{input} {block}");
            }
        }
    }

    #[test]
    fn a_voice_that_cannot_be_read_or_kept_is_refused() {
        for (input, output) in [(0, 0), (0, 48_000), (48_000, 0)] {
            assert!(open_resampler(input, output).is_none());
        }
        assert!(id(resample_open(0, &[0; 7])).is_none());
        let handle = open_resampler(44_100, 48_000).unwrap();
        let mut output = [0; 64];
        assert!(!resample_write(handle, &[0; 7], &mut output));
        assert!(!resample_write(handle, &[0; 8], &mut output[..63]));
        assert!(!resample_write(handle, &[0; 8], &mut []));
        assert_eq!(resampled(handle, &[], 0), Some(Vec::new()));
        assert_eq!(resampled(handle, &voice(441), 10), None);
        assert!(loom_bridge::loom_bridge_free(handle));
        assert_eq!(resampled(handle, &voice(441), 600), None);
    }

    #[test]
    fn placing_validates_inputs_and_runs() {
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
        assert!(loom_bridge::loom_bridge_free(req));
    }
}
