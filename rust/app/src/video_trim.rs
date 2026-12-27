use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_video_trim::{Drag, Effect, Rect, Timeline, frame_path, mapped_run};

fn read_words<const N: usize>(input: &[u8]) -> Option<[u64; N]> {
    let (chunks, []) = input.as_chunks::<8>() else {
        return None;
    };
    let array: &[[u8; 8]; N] = chunks.try_into().ok()?;
    Some(array.map(u64::from_ne_bytes))
}

fn write_words(output: &mut [u8], values: &[u64]) -> bool {
    let (chunks, []) = output.as_chunks_mut::<8>() else {
        return false;
    };
    if chunks.len() != values.len() {
        return false;
    }
    for (place, &value) in chunks.iter_mut().zip(values) {
        *place = value.to_ne_bytes();
    }
    true
}

fn decode_timeline(words: &[u64]) -> Option<Timeline> {
    if words.len() < 11 {
        return None;
    }
    let flags = words[8];
    let drag = match (flags >> 8) & 0xFF {
        0 => None,
        1 => Some(Drag::Left(f64::from_bits(words[9]))),
        2 => Some(Drag::Right(f64::from_bits(words[9]))),
        3 => Some(Drag::Seek(f64::from_bits(words[9]))),
        4 => Some(Drag::PendingRange(
            f64::from_bits(words[9]),
            f64::from_bits(words[10]),
        )),
        5 => Some(Drag::Range(
            f64::from_bits(words[9]),
            f64::from_bits(words[10]),
        )),
        6 => Some(Drag::PendingTrack),
        7 => Some(Drag::Track(f64::from_bits(words[9]))),
        _ => return None,
    };
    let mut timeline = Timeline::default();
    timeline.width = f64::from_bits(words[0]);
    timeline.height = f64::from_bits(words[1]);
    timeline.collapsed = flags & 1 != 0;
    timeline.story = flags & 2 != 0;
    timeline.minimum = f64::from_bits(words[6]);
    timeline.maximum = if flags & 32 != 0 {
        Some(f64::from_bits(words[7]))
    } else {
        None
    };
    timeline.trimming = flags & 4 != 0;
    timeline.movable = flags & 8 != 0;
    timeline.duration = f64::from_bits(words[2]);
    timeline.start = f64::from_bits(words[3]);
    timeline.end = f64::from_bits(words[4]);
    timeline.position = f64::from_bits(words[5]);
    timeline.set_drag(drag);
    timeline.set_enabled(flags & 16 != 0);
    Some(timeline)
}

fn encode_drag(drag: Option<Drag>) -> (u64, u64, u64) {
    match drag {
        None => (0, 0, 0),
        Some(Drag::Left(value)) => (1, value.to_bits(), 0),
        Some(Drag::Right(value)) => (2, value.to_bits(), 0),
        Some(Drag::Seek(origin)) => (3, origin.to_bits(), 0),
        Some(Drag::PendingRange(start, end)) => (4, start.to_bits(), end.to_bits()),
        Some(Drag::Range(start, end)) => (5, start.to_bits(), end.to_bits()),
        Some(Drag::PendingTrack) => (6, 0, 0),
        Some(Drag::Track(last)) => (7, last.to_bits(), 0),
    }
}

fn encode_effect(effect: Effect) -> (u64, u64, u64) {
    match effect {
        Effect::BeginTrim => (0, 0, 0),
        Effect::Trim {
            start,
            end,
            right: false,
        } => (1, start.to_bits(), end.to_bits()),
        Effect::Trim {
            start,
            end,
            right: true,
        } => (2, start.to_bits(), end.to_bits()),
        Effect::EndTrim => (3, 0, 0),
        Effect::BeginSeek => (4, 0, 0),
        Effect::Seek(time) => (5, time.to_bits(), 0),
        Effect::EndSeek => (6, 0, 0),
        Effect::SelectTrack => (7, 0, 0),
        Effect::MoveTrack(dx) => (8, dx.to_bits(), 0),
    }
}

fn step(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(words) = read_words::<13>(input) else {
        return false;
    };
    let Some(mut timeline) = decode_timeline(&words[..11]) else {
        return false;
    };
    let arg = words[12];
    let effects = match words[11] {
        0 => timeline.press(f64::from_bits(arg)),
        1 => timeline.move_by(f64::from_bits(arg)),
        2 => timeline.release(f64::from_bits(arg)),
        3 => timeline.step(arg != 0),
        4 => timeline.activate(),
        _ => return false,
    };
    if effects.len() > 3 {
        return false;
    }
    let (drag_kind, drag_a, drag_b) = encode_drag(timeline.drag());
    let mut out = [0u64; 16];
    out[0] = timeline.start.to_bits();
    out[1] = timeline.end.to_bits();
    out[2] = timeline.position.to_bits();
    out[3] = drag_kind;
    out[4] = drag_a;
    out[5] = drag_b;
    out[6] = effects.len() as u64;
    for (index, effect) in effects.into_iter().enumerate() {
        let (tag, v0, v1) = encode_effect(effect);
        out[7 + index * 3] = tag;
        out[8 + index * 3] = v0;
        out[9 + index * 3] = v1;
    }
    write_words(output, &out)
}

fn query(kind: u64, input: &[u8], output: &mut [u8]) -> bool {
    match kind {
        0 => {
            let Some(words) = read_words::<12>(input) else {
                return false;
            };
            let Some(timeline) = decode_timeline(&words[..11]) else {
                return false;
            };
            write_words(output, &[timeline.x(f64::from_bits(words[11])).to_bits()])
        }
        1 => {
            let Some(words) = read_words::<12>(input) else {
                return false;
            };
            let Some(timeline) = decode_timeline(&words[..11]) else {
                return false;
            };
            write_words(
                output,
                &[timeline.value(f64::from_bits(words[11])).to_bits()],
            )
        }
        2 => {
            let Some(words) = read_words::<14>(input) else {
                return false;
            };
            let Some(timeline) = decode_timeline(&words[..11]) else {
                return false;
            };
            let Some(thumbs) = timeline.thumbnails(
                f64::from_bits(words[11]),
                f64::from_bits(words[12]),
                f64::from_bits(words[13]),
            ) else {
                return false;
            };
            write_words(
                output,
                &[
                    thumbs.width.to_bits(),
                    thumbs.height.to_bits(),
                    thumbs.pixel_width.to_bits(),
                    thumbs.pixel_height.to_bits(),
                    thumbs.count as u64,
                ],
            )
        }
        3 => {
            let Some(words) = read_words::<17>(input) else {
                return false;
            };
            let Some(timeline) = decode_timeline(&words[..11]) else {
                return false;
            };
            let adjoining = if words[12] != 0 {
                Some(Rect {
                    x: f64::from_bits(words[13]),
                    y: f64::from_bits(words[14]),
                    width: f64::from_bits(words[15]),
                    height: f64::from_bits(words[16]),
                })
            } else {
                None
            };
            let (rect, hidden) = timeline.playhead(f64::from_bits(words[11]), adjoining);
            write_words(
                output,
                &[
                    rect.x.to_bits(),
                    rect.y.to_bits(),
                    rect.width.to_bits(),
                    rect.height.to_bits(),
                    u64::from(hidden),
                ],
            )
        }
        4 => {
            let Some(words) = read_words::<5>(input) else {
                return false;
            };
            let (start, end, delay) = mapped_run(
                f64::from_bits(words[0]),
                f64::from_bits(words[1]),
                f64::from_bits(words[2]),
                f64::from_bits(words[3]),
                f64::from_bits(words[4]),
            );
            write_words(output, &[start.to_bits(), end.to_bits(), delay.to_bits()])
        }
        _ => false,
    }
}

fn layout(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let words = read_words::<11>(input)?;
        let timeline = decode_timeline(&words)?;
        let result = timeline.layout();
        let color_code: u64 = match result.color {
            "#ffffff" => 0,
            "#f8d74a" => 1,
            "#ffd300" => 2,
            _ => return None,
        };
        let header: [u64; 23] = [
            result.strip.x.to_bits(),
            result.strip.y.to_bits(),
            result.strip.width.to_bits(),
            result.strip.height.to_bits(),
            result.frame.x.to_bits(),
            result.frame.y.to_bits(),
            result.frame.width.to_bits(),
            result.frame.height.to_bits(),
            result.left_handle.x.to_bits(),
            result.left_handle.y.to_bits(),
            result.left_handle.width.to_bits(),
            result.left_handle.height.to_bits(),
            result.right_handle.x.to_bits(),
            result.right_handle.y.to_bits(),
            result.right_handle.width.to_bits(),
            result.right_handle.height.to_bits(),
            result.curtain_left_width.to_bits(),
            result.curtain_right_x.to_bits(),
            result.curtain_right_width.to_bits(),
            result.left_grip_x.to_bits(),
            result.right_grip_x.to_bits(),
            result.grip_y.to_bits(),
            u64::from(result.shows_frame) | (color_code << 1),
        ];
        let mut out = Vec::with_capacity(header.len() * 8 + result.path.len());
        for word in header {
            out.extend_from_slice(&word.to_le_bytes());
        }
        out.extend_from_slice(result.path.as_bytes());
        Some(out)
    })
}

fn path(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let [width, height] = read_words::<2>(input)?;
        Some(frame_path(f64::from_bits(width), f64::from_bits(height)).into_bytes())
    })
}

loom_bridge::border! {
    answer telegram_video_trim_layout = layout;
    answer telegram_video_trim_frame_path = path;
}

loom_bridge::border! {
    fill telegram_video_trim_step = step;
    fill telegram_video_trim_query = query;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pack(words: &[u64]) -> Vec<u8> {
        words.iter().flat_map(|w| w.to_ne_bytes()).collect()
    }

    #[test]
    fn border_steps_queries_and_rejects_bad_inputs() {
        let mut state = [
            400.0f64.to_bits(),
            48.0f64.to_bits(),
            10.0f64.to_bits(),
            2.0f64.to_bits(),
            8.0f64.to_bits(),
            2.0f64.to_bits(),
            1.0f64.to_bits(),
            0,
            4 | 16,
            0,
            0,
        ];
        let mut input = state.to_vec();
        input.extend_from_slice(&[0, 80.0f64.to_bits()]);
        let mut out = [0u8; 16 * 8];
        assert!(step(0, &pack(&input), &mut out));
        let words = read_words::<16>(&out).unwrap();
        assert_eq!(words[3], 1);
        assert_eq!(words[6], 1);
        assert_eq!(words[7], 0);
        state[8] = (4 | 16) | (words[3] << 8);
        state[9] = words[4];
        let mut query_in = state.to_vec();
        query_in.push(5.0f64.to_bits());
        let mut x_out = [0u8; 8];
        assert!(query(0, &pack(&query_in), &mut x_out));
        assert!((f64::from_bits(u64::from_ne_bytes(x_out)) - 200.0).abs() < 1e-9);
        assert!(!step(0, &[], &mut out));
        assert!(!query(99, &[], &mut x_out));
    }
}
