use loom_bridge::border;
use telegram_avatar_video::{FrameSequence, Geometry, Rect, Size, Transform, Trim, VideoRange};

border! {
    fill telegram_avatar_video_range = range;
    fill telegram_avatar_video_geometry = geometry;
    fill telegram_avatar_video_crop = crop;
    fill telegram_avatar_video_frame = frame;
}

pub(crate) fn words<const N: usize>(bytes: &[u8]) -> Option<[u64; N]> {
    let (chunks, []) = bytes.as_chunks::<8>() else {
        return None;
    };
    let words: &[[u8; 8]; N] = chunks.try_into().ok()?;
    Some(words.map(u64::from_ne_bytes))
}

pub(crate) fn floats<const N: usize>(bytes: &[u8]) -> Option<[f64; N]> {
    words(bytes).map(|words| words.map(f64::from_bits))
}

pub(crate) fn write<const N: usize>(output: &mut [u8], words: [u64; N]) -> bool {
    let (chunks, []) = output.as_chunks_mut::<8>() else {
        return false;
    };
    if chunks.len() != N {
        return false;
    }
    for (chunk, word) in chunks.iter_mut().zip(words) {
        *chunk = word.to_ne_bytes();
    }
    true
}

fn write_geometry(output: &mut [u8], geometry: Option<Geometry>) -> bool {
    let Some(Geometry { size, transform: t }) = geometry else {
        return false;
    };
    write(
        output,
        [
            size.width,
            size.height,
            t.m11,
            t.m12,
            t.m21,
            t.m22,
            t.tx,
            t.ty,
        ]
        .map(f64::to_bits),
    )
}

fn range(has_cover: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some([duration, start, end, cover]) = floats(input) else {
        return false;
    };
    let Some(range) = VideoRange::new(
        duration,
        Trim { start, end },
        (has_cover != 0).then_some(cover),
    ) else {
        return false;
    };
    let ticks = [range.start_ticks, range.end_ticks, range.thumbnail_ticks].map(i64::cast_unsigned);
    write(
        output,
        [
            ticks[0],
            ticks[1],
            ticks[2],
            range.key_frame.unwrap_or(0.0).to_bits(),
        ],
    )
}

fn geometry(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some([width, height, m11, m12, m21, m22, tx, ty]) = floats(input) else {
        return false;
    };
    write_geometry(
        output,
        Geometry::new(
            Size { width, height },
            Transform {
                m11,
                m12,
                m21,
                m22,
                tx,
                ty,
            },
        ),
    )
}

fn crop(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(
        [
            w,
            h,
            m11,
            m12,
            m21,
            m22,
            tx,
            ty,
            x,
            y,
            width,
            height,
            view_width,
            view_height,
        ],
    ) = floats(input)
    else {
        return false;
    };
    let base = Geometry {
        size: Size {
            width: w,
            height: h,
        },
        transform: Transform {
            m11,
            m12,
            m21,
            m22,
            tx,
            ty,
        },
    };
    let selection = Rect {
        x,
        y,
        size: Size { width, height },
    };
    write_geometry(
        output,
        base.cropped(
            selection,
            Size {
                width: view_width,
                height: view_height,
            },
        ),
    )
}

fn frame(index: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some([start, end, fps]) = words(input).map(|words| words.map(u64::cast_signed)) else {
        return false;
    };
    let (Ok(start), Ok(end)) = (i32::try_from(start), i32::try_from(end)) else {
        return false;
    };
    let Some(frame) = FrameSequence::new(start, end, fps)
        .and_then(|sequence| sequence.frame(index.cast_signed()))
    else {
        return false;
    };
    let numbers = [
        i64::from(frame.source),
        frame.time.ticks,
        i64::from(frame.time.timescale),
    ]
    .map(i64::cast_unsigned);
    write(
        output,
        [
            numbers[0],
            numbers[1],
            numbers[2],
            f64::from(frame.progress).to_bits(),
        ],
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pack<const N: usize>(values: [f64; N]) -> Vec<u8> {
        values
            .iter()
            .flat_map(|value| value.to_ne_bytes())
            .collect()
    }

    fn pack_ints<const N: usize>(values: [i64; N]) -> Vec<u8> {
        values
            .iter()
            .flat_map(|value| value.to_ne_bytes())
            .collect()
    }

    fn quarter_turn() -> Transform {
        Transform {
            m11: 0.0,
            m12: 1.0,
            m21: -1.0,
            m22: 0.0,
            tx: 500.0,
            ty: -20.0,
        }
    }

    #[test]
    fn a_range_keeps_its_ticks_and_the_cover_only_when_there_is_one() {
        let trim = Trim {
            start: 0.25,
            end: 0.75,
        };
        for cover in [None, Some(0.0), Some(0.5), Some(1.0)] {
            let mut output = [0; 32];
            let input = pack([4.0, trim.start, trim.end, cover.unwrap_or(0.9)]);
            assert!(range(u64::from(cover.is_some()), &input, &mut output));
            let [start, end, thumbnail, key] = words(&output).unwrap();
            let expected = VideoRange::new(4.0, trim, cover).unwrap();
            assert_eq!(
                [start, end, thumbnail].map(u64::cast_signed),
                [
                    expected.start_ticks,
                    expected.end_ticks,
                    expected.thumbnail_ticks
                ]
            );
            assert_eq!(f64::from_bits(key), expected.key_frame.unwrap_or(0.0));
        }
        for input in [
            [4.0, 0.75, 0.25, 0.0],
            [f64::NAN, 0.0, 1.0, 0.0],
            [4.0, 0.0, 1.0, f64::NAN],
        ] {
            assert!(!range(1, &pack(input), &mut [0; 32]));
        }
    }

    #[test]
    fn a_turned_video_is_cropped_as_in_the_crate() {
        let t = quarter_turn();
        let expected = Geometry::new(
            Size {
                width: 640.0,
                height: 480.0,
            },
            t,
        )
        .unwrap();
        let mut base = [0; 64];
        assert!(geometry(
            0,
            &pack([640.0, 480.0, t.m11, t.m12, t.m21, t.m22, t.tx, t.ty]),
            &mut base
        ));
        let mut same = [0; 64];
        assert!(write_geometry(&mut same, Some(expected)));
        assert_eq!(base, same);

        let mut cropped = [0; 64];
        let selection = [24.0, 64.0, 120.0, 112.0, 240.0, 320.0];
        assert!(crop(
            0,
            &[&base[..], &pack(selection)].concat(),
            &mut cropped
        ));
        assert_eq!(
            floats(&cropped),
            Some([224.0, 224.0, 0.0, 1.0, -1.0, 0.0, 432.0, -128.0])
        );
        assert!(!crop(
            0,
            &[&base[..], &pack([480.0, 0.0, 40.0, 40.0, 480.0, 640.0])].concat(),
            &mut cropped
        ));
    }

    #[test]
    fn frames_follow_the_sequence_and_stop_after_the_last_one() {
        let expected: Vec<_> = FrameSequence::new(7, 12, 60).unwrap().collect();
        for (index, sample) in expected.iter().enumerate() {
            let mut output = [0; 32];
            assert!(frame(index as u64, &pack_ints([7, 12, 60]), &mut output));
            let [source, ticks, timescale, progress] = words(&output).unwrap();
            assert_eq!(
                [source, ticks, timescale],
                [sample.source as u64, index as u64, 30]
            );
            assert_eq!(f64::from_bits(progress) as f32, sample.progress);
        }
        for index in [expected.len() as u64, i64::MAX as u64, u64::MAX] {
            assert!(!frame(index, &pack_ints([7, 12, 60]), &mut [0; 32]));
        }
        for range in [[12, 7, 60], [-1, 7, 60], [0, i64::MAX, 60], [0, 7, 0]] {
            assert!(!frame(0, &pack_ints(range), &mut [0; 32]));
        }
    }

    #[test]
    fn refuses_other_lengths() {
        let input = [0; 120];
        for (run, count, length) in [
            (range as fn(u64, &[u8], &mut [u8]) -> bool, 32, 32),
            (geometry, 64, 64),
            (crop, 112, 64),
            (frame, 24, 32),
        ] {
            for (count, length) in [
                (count - 1, length),
                (count + 8, length),
                (count - 8, length),
            ] {
                assert!(!run(0, &input[..count], &mut vec![0; length]));
            }
        }
        let t = quarter_turn();
        assert!(!geometry(
            0,
            &pack([1.0, 1.0, t.m11, t.m12, t.m21, t.m22, t.tx, t.ty]),
            &mut [0; 56]
        ));
        assert!(!range(0, &pack([4.0, 0.0, 1.0, 0.0]), &mut [0; 40]));
        assert!(!frame(0, &pack_ints([0, 7, 60]), &mut [0; 31]));
    }
}
