use loom_bridge::{LoomBridgeAnswer, find, keep};
use std::f64::consts::PI;
use std::io::Write;
use std::sync::Mutex;
use telegram_assistant_motion::{AIDuckBubblePhysics, Layout, NODE_COUNT, Point, Rect, SoapBubble};

type Bubble = Mutex<SoapBubble>;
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

fn decode_rect(raw: &[u64]) -> Option<Rect> {
    let &[x, y, width, height] = raw else {
        return None;
    };
    Some(Rect::new(
        f64::from_bits(x),
        f64::from_bits(y),
        f64::from_bits(width),
        f64::from_bits(height),
    ))
}

fn decode_place(raw: &[u64]) -> Option<Option<Rect>> {
    let (&shown, rect) = raw.split_first()?;
    let rect = decode_rect(rect)?;
    Some(decode_bool(shown)?.then_some(rect))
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

fn put(output: &mut &mut [u8], numbers: impl IntoIterator<Item = f64>) -> Option<()> {
    let mut numbers = numbers.into_iter();
    numbers.try_for_each(|number| output.write_all(&number.to_le_bytes()).ok())
}

fn put_count(output: &mut &mut [u8], count: usize) -> Option<()> {
    output
        .write_all(&u32::try_from(count).ok()?.to_le_bytes())
        .ok()
}

fn write_picture(bubble: &SoapBubble, mut output: &mut [u8]) -> Option<()> {
    let output = &mut output;
    let (core, portraits) = (bubble.core(), bubble.portraits());
    let (membrane, droplets) = (bubble.membrane.as_ref(), bubble.droplets.iter());
    let drawn = usize::from(membrane.is_some()) << 1 | usize::from(core.is_some()) << 2;
    put_count(output, usize::from(bubble.popped()) | drawn)?;
    put(output, [bubble.physics.opacity(), bubble.gathered])?;
    if let Some((place, opacity)) = core {
        put(output, [place.x, place.y, opacity])?;
    }
    put_count(output, portraits.len())?;
    for one in portraits {
        output.write_all(&one.id.to_le_bytes()).ok()?;
        put(
            output,
            [one.center.x, one.center.y, one.scale, one.turn, one.opacity],
        )?;
    }
    put_count(output, droplets.len())?;
    put(
        output,
        droplets.flatten().flat_map(|point| [point.x, point.y]),
    )?;
    if let Some(shown) = membrane {
        let (frame, middle, reach) = (shown.frame, shown.middle, shown.reach);
        put(output, [frame.x, frame.y, frame.width, frame.height])?;
        put(output, [middle.x, middle.y, reach.dx, reach.dy])?;
        put(output, [shown.opacity, shown.thinning, shown.turn])?;
        put_count(output, shown.path.len())?;
        output.write_all(shown.path.as_bytes()).ok()?;
    }
    Some(())
}

fn change_scene(
    bubble: &mut SoapBubble,
    op: u64,
    args: [u64; 2],
    rest: &[u64],
    output: &mut [u8],
) -> Option<bool> {
    let first = f64::from_bits(args[0]);
    Some(match op {
        7 => write_picture(bubble, output).is_some(),
        8 => {
            bubble.advance_morph(first, decode_place(rest)?);
            write_picture(bubble, output).is_some()
        }
        9 => {
            let (&opening, capsule) = rest.split_first()?;
            bubble.morph(
                decode_bool(opening)?,
                decode_rect(capsule)?,
                first,
                f64::from_bits(args[1]),
            );
            write_words(output, &[1])
        }
        10 => {
            let &[duration, holds, reports, ref rects @ ..] = rest else {
                return None;
            };
            let (from, landing) = rects.split_at_checked(4)?;
            let flew = bubble.fly(
                args[0] as i64,
                decode_rect(from)?,
                decode_rect(landing)?,
                f64::from_bits(args[1]),
                f64::from_bits(duration),
                decode_bool(holds)?,
                decode_bool(reports)?,
            );
            write_words(output, &[u64::from(flew)])
        }
        11 => {
            let (rows, []) = rest.as_chunks::<6>() else {
                return None;
            };
            let landings = rows
                .iter()
                .map(|row| Some((row[0] as i64, decode_place(&row[1..])?)));
            let answers = bubble.advance_flights(first, &landings.collect::<Option<Vec<_>>>()?);
            let answers = answers
                .iter()
                .map(|one| u64::from(one.finished) | u64::from(one.gone) << 1);
            write_words(output, &answers.collect::<Vec<_>>())
        }
        12 => write_words(output, &[u64::from(bubble.pop())]),
        13 => {
            bubble.clear_flights();
            write_words(output, &[1])
        }
        14 => {
            let frames = bubble.avatar_frames();
            let numbers = frames.flat_map(|frame| [frame.x, frame.y, frame.width, frame.height]);
            write_words(output, &numbers.map(f64::to_bits).collect::<Vec<_>>())
        }
        _ => return None,
    })
}

fn write_snapshot(scene: &SoapBubble, output: &mut [u8]) -> bool {
    let bubble = &scene.physics;
    let (chunks, []) = output.as_chunks_mut::<8>() else {
        return false;
    };
    if chunks.len() < SNAPSHOT_FIXED_WORDS {
        return false;
    }
    let projected = bubble.projected();
    let flags = u64::from(bubble.front) | (u64::from(scene.is_calm()) << 1);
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
                SoapBubble::new(AIDuckBubblePhysics::new(
                    props.0, props.1, &ids, props.2, props.3,
                ))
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
    apply_props(&mut bubble.physics, props);
    match op {
        0 => bubble.advance(arg),
        2 => bubble.physics.hide_core(),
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
    apply_props(&mut bubble.physics, props);
    bubble.set_members(&ids);
    write_snapshot(&bubble, output)
}

fn bubble_query(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((head, tail)) = input.split_at_checked(88) else {
        return false;
    };
    let (Some(raw), (rest, [])) = (words::<11>(head), tail.as_chunks::<8>()) else {
        return false;
    };
    let op = raw[8];
    if op < 7 && !rest.is_empty() {
        return false;
    }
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
        0 | 3 | 7.. => {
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
            let physics = &bubble.physics;
            let saved = (
                physics.duck_center,
                physics.duck_radius,
                physics.bounds,
                physics.busy,
            );
            apply_props(&mut bubble.physics, props);
            let ok = match op {
                0 => {
                    let point = Point::new(f64::from_bits(arg0), f64::from_bits(arg1));
                    let hit = bubble.physics.contains(point);
                    write_words(output, &[u64::from(hit)])
                }
                3 => {
                    let physics = &bubble.physics;
                    let projected = physics.projected();
                    write_words(
                        output,
                        &[
                            physics.depth().to_bits(),
                            physics.scale().to_bits(),
                            physics.opacity().to_bits(),
                            projected.x.to_bits(),
                            projected.y.to_bits(),
                            physics.radius().to_bits(),
                            u64::from(bubble.is_calm()),
                        ],
                    )
                }
                _ => {
                    let rest: Vec<u64> = rest.iter().copied().map(u64::from_ne_bytes).collect();
                    change_scene(&mut bubble, op, [arg0, arg1], &rest, output).unwrap_or(false)
                }
            };
            apply_props(&mut bubble.physics, saved);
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
        (answer.state == 0).then_some(id)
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

    #[test]
    fn a_scene_refuses_damaged_input_and_answers_with_its_picture() {
        let number = f64::to_bits;
        let props = [
            number(700.0),
            number(400.0),
            number(26.0),
            0,
            0,
            number(1512.0),
            number(945.0),
            0,
        ];
        let id = kept(bubble_open(0, &bytes(&[&props[..], &[2, 1, 2]].concat()))).unwrap();
        let ask = |op: u64, args: &[u64], length: usize| {
            let mut output = vec![0; length];
            let input = bytes(&[&props[..], &[op], args].concat());
            bubble_query(id, &input, &mut output).then_some(output)
        };
        let rect = [number(600.0), number(500.0), number(58.0), number(26.0)];
        let place = [&[1][..], &rect].concat();
        let picture = ask(7, &[0, 0], 8192).unwrap();
        assert_eq!(picture[0], 2);
        assert!(
            picture
                .windows(2)
                .any(|pair| pair == b"ZM" || pair == b"Z\0")
        );
        assert!(ask(7, &[0, 0], 64).is_none());
        assert!(ask(0, &[0, 0, 0], 8).is_none());
        for op in [1, 2, 15, u64::MAX] {
            assert!(ask(op, &[0, 0], 8).is_none());
        }
        assert!(ask(9, &[0, number(0.5), 2, 0, 0, 0, 0], 8).is_none());
        assert!(ask(9, &[&[0, number(0.5), 1][..], &rect[..3]].concat(), 8).is_none());
        assert!(ask(9, &[&[0, number(0.5), 1][..], &rect].concat(), 8).is_some());
        assert!(ask(8, &[0, 0, 2, 0, 0, 0, 0], 8192).is_none());
        assert!(ask(8, &[&[0, 0][..], &place].concat(), 8192).is_some());
        let flight = |id: u64| [&[id, 0, number(0.5), 1, 1][..], &rect, &rect].concat();
        assert_eq!(ask(10, &flight(9), 8), Some(bytes(&[0])));
        assert_eq!(ask(10, &flight(1), 8), Some(bytes(&[1])));
        assert!(ask(10, &flight(1)[..12], 8).is_none());
        assert!(ask(11, &[number(2.0), 0, 1], 8).is_none());
        let landed = [&[number(2.0), 0, 1][..], &place].concat();
        let states: Vec<_> = (0..3).map(|_| ask(11, &landed, 8).unwrap()[0]).collect();
        assert_eq!(states, [0, 1, 0]);
        assert_eq!(ask(12, &[0, 0], 8), Some(bytes(&[1])));
        assert_eq!(ask(12, &[0, 0], 8), Some(bytes(&[0])));
        assert_eq!(ask(7, &[0, 0], 8192).unwrap()[0], 1);
        assert!(ask(13, &[0, 0], 8).is_some());
        assert_eq!(ask(14, &[0, 0], 64).unwrap().len(), 64);
        assert!(ask(14, &[0, 0], 32).is_none());
    }
}
