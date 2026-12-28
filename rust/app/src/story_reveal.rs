use loom_bridge::{LoomBridgeAnswer, border, find, keep};
use std::sync::Mutex;
use telegram_story_reveal::{Axis, Decision, Input, Momentum, Phase, Presentation, StoryReveal};

border! {
    answer telegram_story_reveal_open = open_reveal;
}

border! {
    fill telegram_story_reveal_step = step_reveal;
}

fn read_f64(bytes: &[u8], index: usize) -> Option<f64> {
    let start = index.checked_mul(8)?;
    let chunk: [u8; 8] = bytes.get(start..start.checked_add(8)?)?.try_into().ok()?;
    Some(f64::from_le_bytes(chunk))
}

fn write_f64(bytes: &mut [u8], index: usize, value: f64) -> Option<()> {
    let start = index.checked_mul(8)?;
    let chunk = bytes.get_mut(start..start.checked_add(8)?)?;
    chunk.copy_from_slice(&value.to_le_bytes());
    Some(())
}

fn decode_phase(code: i32) -> Option<Phase> {
    Some(match code {
        0 => Phase::None,
        1 => Phase::MayBegin,
        2 => Phase::Began,
        3 => Phase::Changed,
        4 => Phase::Stationary,
        5 => Phase::Ended,
        6 => Phase::Cancelled,
        _ => return None,
    })
}

fn decode_momentum(code: i32) -> Option<Momentum> {
    Some(match code {
        0 => Momentum::None,
        1 => Momentum::Began,
        2 => Momentum::Changed,
        3 => Momentum::Ended,
        _ => return None,
    })
}

pub fn open_reveal(flags: u64, _: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_: &Mutex<StoryReveal>| 0,
        || {
            let revealed = (flags & 1) != 0;
            let opens_after_scroll = (flags & 2) != 0;
            Some(Mutex::new(StoryReveal::new(revealed, opens_after_scroll)))
        },
    )
}

pub fn step_reveal(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if input.len() != 64 || output.len() != 96 {
        return false;
    }
    let Some(handle) = find::<Mutex<StoryReveal>>(id) else {
        return false;
    };
    let (Some(op), Some(a0), Some(a1), Some(a2), Some(a3), Some(a4), Some(a5), Some(a6)) = (
        read_f64(input, 0),
        read_f64(input, 1),
        read_f64(input, 2),
        read_f64(input, 3),
        read_f64(input, 4),
        read_f64(input, 5),
        read_f64(input, 6),
        read_f64(input, 7),
    ) else {
        return false;
    };
    let mut model = handle.lock().unwrap_or_else(|e| e.into_inner());
    let mut action_flag = false;
    let mut extra_value: Option<f64> = None;
    match op as i32 {
        0 => model.set_enabled(a0 != 0.0),
        1 => {
            let (Some(phase), Some(momentum)) = (decode_phase(a0 as i32), decode_momentum(a1 as i32)) else {
                return false;
            };
            let decision = model.handle(
                Input {
                    phase,
                    momentum,
                    delta_x: a2,
                    delta_y: a3,
                    precise: a4 != 0.0,
                    time: a5,
                },
                a6,
            );
            action_flag = decision == Decision::Consumed;
        }
        2 => model.table_did_scroll(a0, a1),
        3 => model.set_revealed(a0 != 0.0, a1 != 0.0, a2),
        4 => model.finish_if_partial(a0),
        5 => action_flag = model.advance(a0),
        6 => model.stop_glide(),
        7 => {
            if let Some(delta) = model.take_table_delta() {
                action_flag = true;
                extra_value = Some(delta);
            }
        }
        _ => return false,
    }

    let spring = model.spring();
    let glide = model.glide();
    let axis_bits: u32 = match model.axis() {
        Axis::Undecided => 0,
        Axis::Vertical => 1,
        Axis::Horizontal => 2,
    };
    let (pres_bits, moving_fraction, moving_opening, moving_tracking): (u32, f64, bool, bool) =
        match model.presentation() {
            Presentation::Revealed => (0, 1.0, false, false),
            Presentation::Concealed => (1, 0.0, false, false),
            Presentation::Moving {
                fraction,
                opening,
                tracking,
            } => (2, fraction, opening, tracking),
        };
    let mut flags: u32 = 0;
    if spring.is_some() { flags |= 1 << 0; }
    if glide.is_some() { flags |= 1 << 1; }
    if model.is_animating() { flags |= 1 << 2; }
    if model.is_tracking() { flags |= 1 << 3; }
    if model.is_settled_revealed() { flags |= 1 << 4; }
    if model.drives_header() { flags |= 1 << 5; }
    flags |= axis_bits << 6;
    flags |= pres_bits << 8;
    if moving_opening { flags |= 1 << 10; }
    if moving_tracking { flags |= 1 << 11; }
    if action_flag { flags |= 1 << 12; }

    let s = spring.unwrap_or(telegram_story_reveal::Spring {
        omega: 0.0,
        target: 0.0,
        from: 0.0,
        velocity: 0.0,
        start: 0.0,
    });
    let g = glide.unwrap_or(telegram_story_reveal::Glide {
        start: 0.0,
        from_fraction: 0.0,
        from_offset: 0.0,
        speed: 0.0,
    });
    let values = [
        model.fraction(),
        f64::from(flags),
        extra_value.unwrap_or(moving_fraction),
        s.omega,
        s.target,
        s.from,
        s.velocity,
        s.start,
        g.start,
        g.from_fraction,
        g.from_offset,
        g.speed,
    ];
    for (i, v) in values.into_iter().enumerate() {
        if write_f64(output, i, v).is_none() {
            return false;
        }
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    fn answer_id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        if !text.ends_with("state: 0 }") {
            return None;
        }
        text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()
    }

    #[test]
    fn story_reveal_border_tracks_and_snaps() {
        let id = answer_id(open_reveal(0, &[])).unwrap();
        let step = |words: [f64; 8]| -> [f64; 12] {
            let input: Vec<u8> = words.into_iter().flat_map(f64::to_le_bytes).collect();
            let mut out = [0u8; 96];
            assert!(step_reveal(id, &input, &mut out));
            std::array::from_fn(|i| read_f64(&out, i).unwrap())
        };
        let r1 = step([1.0, 2.0, 0.0, 0.0, 45.0, 1.0, 100.0, 0.0]);
        assert!((r1[0] - 45.0 / 75.0).abs() < 1e-9);
        assert_ne!(r1[1] as u32 & (1 << 12), 0);
        let r2 = step([1.0, 5.0, 0.0, 0.0, 0.0, 1.0, 100.05, 0.0]);
        assert_ne!(r2[1] as u32 & 1, 0);
        assert_eq!(r2[4], 1.0);
    }
}
