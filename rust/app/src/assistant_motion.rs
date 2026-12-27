use loom_bridge::{LoomBridgeAnswer, find, keep};
use std::f64::consts::PI;
use std::sync::Mutex;
use telegram_assistant_motion::{AIDuckBubblePhysics, Layout, NODE_COUNT, Point, Rect};

type Bubble = Mutex<AIDuckBubblePhysics>;
type BubbleProps = (Point, f64, Rect, bool);

const MAX_MEMBERS: usize = 65_536;
const HEADER_WORDS: usize = 19;
const SNAPSHOT_FIXED_WORDS: usize = HEADER_WORDS + NODE_COUNT * 2;
const AVATAR_WORDS: usize = 11;

fn words<const N: usize>(input: &[u8]) -> Option<[u64; N]> {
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

fn decode_bool(raw: u64) -> Option<bool> {
    match raw {
        0 => Some(false),
        1 => Some(true),
        _ => None,
    }
}

fn decode_props(raw: [u64; 8]) -> Option<BubbleProps> {
    let busy = decode_bool(raw[7])?;
    Some((
        Point::new(f64::from_bits(raw[0]), f64::from_bits(raw[1])),
        f64::from_bits(raw[2]),
        Rect::new(
            f64::from_bits(raw[3]),
            f64::from_bits(raw[4]),
            f64::from_bits(raw[5]),
            f64::from_bits(raw[6]),
        ),
        busy,
    ))
}

fn apply_props(bubble: &mut AIDuckBubblePhysics, props: BubbleProps) {
    bubble.duck_center = props.0;
    bubble.duck_radius = props.1;
    bubble.bounds = props.2;
    bubble.busy = props.3;
}

fn decode_members(input: &[u8]) -> Option<(BubbleProps, Vec<i64>)> {
    let (chunks, []) = input.as_chunks::<8>() else {
        return None;
    };
    if chunks.len() < 9 {
        return None;
    }
    let header: &[[u8; 8]; 8] = chunks[..8].try_into().ok()?;
    let props = decode_props(header.map(u64::from_ne_bytes))?;
    let count = usize::try_from(u64::from_ne_bytes(chunks[8])).ok()?;
    if count > MAX_MEMBERS || chunks.len() != 9usize.checked_add(count)? {
        return None;
    }
    let mut ids = Vec::with_capacity(count);
    for chunk in &chunks[9..] {
        ids.push(i64::from_ne_bytes(*chunk));
    }
    Some((props, ids))
}

fn write_snapshot(bubble: &AIDuckBubblePhysics, output: &mut [u8]) -> bool {
    let (chunks, []) = output.as_chunks_mut::<8>() else {
        return false;
    };
    if chunks.len() < SNAPSHOT_FIXED_WORDS {
        return false;
    }
    let projected = bubble.projected();
    let flags = u64::from(bubble.front) | (u64::from(bubble.is_calm()) << 1);
    let header = [
        bubble.time.to_bits(),
        bubble.position.0.to_bits(),
        bubble.position.1.to_bits(),
        bubble.position.2.to_bits(),
        bubble.velocity.0.to_bits(),
        bubble.velocity.1.to_bits(),
        bubble.velocity.2.to_bits(),
        bubble.core_level.to_bits(),
        bubble.layout.bubble.to_bits(),
        bubble.layout.avatar.to_bits(),
        bubble.layout.core.to_bits(),
        bubble.depth().to_bits(),
        bubble.scale().to_bits(),
        bubble.opacity().to_bits(),
        projected.x.to_bits(),
        projected.y.to_bits(),
        bubble.radius().to_bits(),
        flags,
        bubble.avatars.len() as u64,
    ];
    for (place, value) in chunks[..HEADER_WORDS].iter_mut().zip(header) {
        *place = value.to_ne_bytes();
    }
    for (index, node) in bubble.nodes.iter().enumerate() {
        let base = HEADER_WORDS + index * 2;
        chunks[base] = node.x.to_bits().to_ne_bytes();
        chunks[base + 1] = node.y.to_bits().to_ne_bytes();
    }
    let Some(avatar_words) = bubble.avatars.len().checked_mul(AVATAR_WORDS) else {
        return false;
    };
    let Some(total_words) = SNAPSHOT_FIXED_WORDS.checked_add(avatar_words) else {
        return false;
    };
    if chunks.len() >= total_words {
        for (index, avatar) in bubble.avatars.iter().enumerate() {
            let screen = bubble.avatar_screen_position(avatar);
            let base = SNAPSHOT_FIXED_WORDS + index * AVATAR_WORDS;
            let row = [
                avatar.id as u64,
                avatar.position.x.to_bits(),
                avatar.position.y.to_bits(),
                avatar.velocity.dx.to_bits(),
                avatar.velocity.dy.to_bits(),
                avatar.angle.to_bits(),
                avatar.presence.to_bits(),
                u64::from(avatar.leaving),
                avatar.phase.to_bits(),
                screen.x.to_bits(),
                screen.y.to_bits(),
            ];
            for (place, value) in chunks[base..base + AVATAR_WORDS].iter_mut().zip(row) {
                *place = value.to_ne_bytes();
            }
        }
    }
    true
}

fn bubble_open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let physics = if id == 0 {
                let (props, ids) = decode_members(input)?;
                AIDuckBubblePhysics::new(props.0, props.1, &ids, props.2, props.3)
            } else {
                if !input.is_empty() {
                    return None;
                }
                find::<Bubble>(id)?.lock().ok()?.clone()
            };
            Some(Mutex::new(physics))
        },
    )
}

fn bubble_step(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(raw) = words::<10>(input) else {
        return false;
    };
    let Some(props) = decode_props([
        raw[0], raw[1], raw[2], raw[3], raw[4], raw[5], raw[6], raw[7],
    ]) else {
        return false;
    };
    let op = raw[8];
    let arg = f64::from_bits(raw[9]);
    let Some(kept) = find::<Bubble>(id) else {
        return false;
    };
    let Ok(mut bubble) = kept.lock() else {
        return false;
    };
    apply_props(&mut bubble, props);
    match op {
        0 => bubble.advance(arg),
        1 => bubble.step(arg),
        2 => bubble.hide_core(),
        3 => {}
        _ => return false,
    }
    write_snapshot(&bubble, output)
}

fn bubble_members(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((props, ids)) = decode_members(input) else {
        return false;
    };
    let Some(kept) = find::<Bubble>(id) else {
        return false;
    };
    let Ok(mut bubble) = kept.lock() else {
        return false;
    };
    apply_props(&mut bubble, props);
    bubble.set_members(&ids);
    write_snapshot(&bubble, output)
}

fn bubble_query(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(raw) = words::<11>(input) else {
        return false;
    };
    let op = raw[8];
    let arg0 = raw[9];
    let arg1 = raw[10];
    match op {
        4 => {
            if id != 0 {
                return false;
            }
            let Some(count) = usize::try_from(arg0).ok() else {
                return false;
            };
            let Some(core) = decode_bool(arg1) else {
                return false;
            };
            let layout = Layout::make(count, core);
            write_words(
                output,
                &[
                    layout.bubble.to_bits(),
                    layout.avatar.to_bits(),
                    layout.core.to_bits(),
                ],
            )
        }
        5 => {
            if id != 0 {
                return false;
            }
            write_words(output, &[AIDuckBubblePhysics::phase(arg0 as i64).to_bits()])
        }
        6 => {
            if id != 0 {
                return false;
            }
            let index = arg0 as i64;
            let value = if let Ok(nonneg) = usize::try_from(index) {
                AIDuckBubblePhysics::slot(nonneg)
            } else {
                (index as f64) / (NODE_COUNT as f64) * 2.0 * PI
            };
            write_words(output, &[value.to_bits()])
        }
        0..=3 => {
            let Some(props) = decode_props([
                raw[0], raw[1], raw[2], raw[3], raw[4], raw[5], raw[6], raw[7],
            ]) else {
                return false;
            };
            let Some(kept) = find::<Bubble>(id) else {
                return false;
            };
            let Ok(mut bubble) = kept.lock() else {
                return false;
            };
            let saved = (
                bubble.duck_center,
                bubble.duck_radius,
                bubble.bounds,
                bubble.busy,
            );
            apply_props(&mut bubble, props);
            let ok = match op {
                0 => {
                    let hit =
                        bubble.contains(Point::new(f64::from_bits(arg0), f64::from_bits(arg1)));
                    write_words(output, &[u64::from(hit)])
                }
                1 => write_words(output, &[bubble.shape(f64::from_bits(arg0)).to_bits()]),
                2 => {
                    let target = bubble.target(f64::from_bits(arg0));
                    write_words(
                        output,
                        &[target.0.to_bits(), target.1.to_bits(), target.2.to_bits()],
                    )
                }
                3 => {
                    let projected = bubble.projected();
                    write_words(
                        output,
                        &[
                            bubble.depth().to_bits(),
                            bubble.scale().to_bits(),
                            bubble.opacity().to_bits(),
                            projected.x.to_bits(),
                            projected.y.to_bits(),
                            bubble.radius().to_bits(),
                            u64::from(bubble.is_calm()),
                        ],
                    )
                }
                _ => false,
            };
            apply_props(&mut bubble, saved);
            ok
        }
        _ => false,
    }
}

loom_bridge::border! {
    answer telegram_assistant_bubble_open = bubble_open;
}

loom_bridge::border! {
    fill telegram_assistant_bubble_step = bubble_step;
    fill telegram_assistant_bubble_members = bubble_members;
    fill telegram_assistant_bubble_query = bubble_query;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bytes(words: &[u64]) -> Vec<u8> {
        words.iter().flat_map(|w| w.to_ne_bytes()).collect()
    }

    fn kept(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        text.ends_with("state: 0 }").then_some(id)
    }

    #[test]
    fn bad_lengths_ops_and_handles_are_refused() {
        assert!(kept(bubble_open(0, &[])).is_none());
        assert!(kept(bubble_open(0, &bytes(&[0; 8]))).is_none());
        assert!(kept(bubble_open(0, &bytes(&[0, 0, 0, 0, 0, 0, 0, 2, 0]))).is_none());
        assert!(kept(bubble_open(0, &bytes(&[0, 0, 0, 0, 0, 0, 0, 0, 1]))).is_none());
        assert!(
            kept(bubble_open(
                0,
                &bytes(&[0, 0, 0, 0, 0, 0, 0, 0, MAX_MEMBERS as u64 + 1])
            ))
            .is_none()
        );
        assert!(kept(bubble_open(u64::MAX, &[])).is_none());

        let open_input = bytes(&[
            700.0_f64.to_bits(),
            400.0_f64.to_bits(),
            26.0_f64.to_bits(),
            0.0_f64.to_bits(),
            0.0_f64.to_bits(),
            1512.0_f64.to_bits(),
            945.0_f64.to_bits(),
            0,
            2,
            1,
            2,
        ]);
        let id = kept(bubble_open(0, &open_input)).unwrap();
        assert!(kept(bubble_open(id, &[0])).is_none());
        let cloned = kept(bubble_open(id, &[])).unwrap();
        assert_ne!(id, cloned);

        let mut snap = vec![0u8; (SNAPSHOT_FIXED_WORDS + 2 * AVATAR_WORDS) * 8];
        let step_input = bytes(&[
            700.0_f64.to_bits(),
            400.0_f64.to_bits(),
            26.0_f64.to_bits(),
            0.0_f64.to_bits(),
            0.0_f64.to_bits(),
            1512.0_f64.to_bits(),
            945.0_f64.to_bits(),
            0,
            0,
            (1.0_f64 / 120.0).to_bits(),
        ]);
        assert!(!bubble_step(u64::MAX, &step_input, &mut snap));
        assert!(!bubble_step(id, &step_input[..72], &mut snap));
        assert!(!bubble_step(id, &step_input, &mut snap[..784]));
        assert!(bubble_step(id, &step_input, &mut snap));
        let bad_op = bytes(&[0, 0, 0, 0, 0, 0, 0, 0, 9, 0]);
        assert!(!bubble_step(id, &bad_op, &mut snap));

        assert!(!bubble_members(u64::MAX, &open_input, &mut snap));
        assert!(!bubble_members(id, &open_input[..64], &mut snap));
        assert!(bubble_members(id, &open_input, &mut snap));

        let mut one = [0u8; 8];
        let mut three = [0u8; 24];
        let mut seven = [0u8; 56];
        assert!(!bubble_query(id, &bytes(&[0; 10]), &mut one));
        assert!(!bubble_query(
            0,
            &bytes(&[0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
            &mut one
        ));
        assert!(!bubble_query(
            id,
            &bytes(&[0, 0, 0, 0, 0, 0, 0, 0, 4, 3, 0]),
            &mut three
        ));
        assert!(bubble_query(
            0,
            &bytes(&[0, 0, 0, 0, 0, 0, 0, 0, 4, 3, 1]),
            &mut three
        ));
        assert!(!bubble_query(
            0,
            &bytes(&[0, 0, 0, 0, 0, 0, 0, 0, 4, 3, 2]),
            &mut three
        ));
        assert!(bubble_query(
            0,
            &bytes(&[0, 0, 0, 0, 0, 0, 0, 0, 5, 42, 0]),
            &mut one
        ));
        assert!(bubble_query(
            0,
            &bytes(&[0, 0, 0, 0, 0, 0, 0, 0, 6, 3, 0]),
            &mut one
        ));
        assert!(bubble_query(
            id,
            &bytes(&[0, 0, 0, 0, 0, 0, 0, 0, 3, 0, 0]),
            &mut seven
        ));
        assert!(!bubble_query(
            id,
            &bytes(&[0, 0, 0, 0, 0, 0, 0, 0, 3, 0, 0]),
            &mut three
        ));
    }
}
