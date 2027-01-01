use super::{words, write};
use telegram_chunk_playback::pcm::{Clock, Event, Renderer};

pub(super) const CALL_SIZE: usize = 20 * 8;

pub(super) fn step(input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 26 * 8 {
        return false;
    }
    let Some(
        [
            event,
            state @ ..,
            count,
            limit,
            sample,
            value,
            volume,
            overflow,
            flags,
        ],
    ) = words::<20>(input)
    else {
        return false;
    };
    let (Ok(count), Ok(limit), Ok(overflow)) = (
        usize::try_from(count),
        usize::try_from(limit),
        usize::try_from(overflow),
    ) else {
        return false;
    };
    if [count, limit, overflow]
        .into_iter()
        .any(|n| n > isize::MAX as usize)
    {
        return false;
    }
    let value = f64::from_bits(value);
    let mut player = if event == 0 {
        Renderer::new(value, f64::from_bits(volume) as f32)
    } else if let Some(player) = Renderer::restore(state) {
        player
    } else {
        return false;
    };
    let yes = flags & 1 != 0;
    let also = flags & 2 != 0;
    let event = match event {
        0 => Event::Setup,
        1 => Event::Render {
            requested: count,
            writable: limit,
            time: yes.then_some(value),
        },
        2 => Event::Silent,
        3 => Event::Start,
        4 => Event::Play {
            output: yes,
            silent: also,
        },
        5 => Event::Running,
        6 => Event::Pause { output: yes },
        7 => Event::Stop { output: yes },
        8 => Event::Idle,
        9 => Event::Speed(value),
        10 => Event::Retimed(value),
        11 => Event::Volume(value as f32),
        12 => Event::Opened {
            now: value,
            started: yes,
        },
        13 => Event::Restarted(yes),
        14 => Event::Retry(value),
        15 => Event::Changed {
            silent: yes,
            stopped_at: also.then_some(value),
        },
        16 => Event::Lost { wait: yes },
        17 => Event::Silence { output: yes },
        18 => Event::Flush,
        19 => Event::Begin,
        20 => Event::End,
        21 => Event::Request,
        22 => Event::Samples {
            bytes: count,
            index: yes.then_some(sample as i64),
            tapping: also,
        },
        23 => Event::Enqueue {
            bytes: count,
            index: sample as i64,
        },
        24 => Event::Skip,
        25 => Event::Finished,
        26 => Event::Prime(sample as i64),
        _ => return false,
    };
    let out = player.step(event, overflow);
    let (clock, time) = match out.clock {
        Clock::None => (0, 0.0),
        Clock::Anchor(t) => (1, t),
        Clock::Correct(t) => (2, t),
        Clock::Pause => (3, 0.0),
        Clock::Resume => (4, 0.0),
        Clock::Reset => (5, 0.0),
        Clock::ResetPaused => (6, 0.0),
    };
    let (state, reply) = output.split_at_mut(12 * 8);
    write(state, player.store())
        && write(
            reply,
            [
                out.action as u64,
                clock,
                out.span.offset as u64,
                out.span.first as u64,
                out.span.count as u64,
                out.sample as u64,
                out.end as u64,
                out.rate.to_bits(),
                f64::from(out.volume).to_bits(),
                out.delay.to_bits(),
                time.to_bits(),
                out.hold.unwrap_or_default().to_bits(),
                u64::from(out.hold.is_some()),
                u64::from(out.low),
            ],
        )
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::media_player::step as player_step;

    fn call(state: &mut [u64; 12], event: u64, count: u64, limit: u64) -> [u64; 14] {
        let mut input = [0; 20];
        input[0] = event;
        input[1..13].copy_from_slice(state);
        input[13] = count;
        input[14] = limit;
        if event == 0 {
            input[16] = 1.5_f64.to_bits();
            input[17] = 0.25_f64.to_bits();
        }
        let bytes: Vec<_> = input.into_iter().flat_map(u64::to_ne_bytes).collect();
        let mut output = [0; 26 * 8];
        assert!(!player_step(1, &bytes, &mut output));
        assert!(!player_step(0, &bytes[..CALL_SIZE - 1], &mut output));
        assert!(!player_step(0, &bytes, &mut output[..25 * 8]));
        assert!(player_step(0, &bytes, &mut output));
        *state = words(&output[..12 * 8]).unwrap();
        words(&output[12 * 8..]).unwrap()
    }

    #[test]
    fn pcm_uses_the_same_entry_point_without_a_retained_player() {
        let mut state = [0; 12];
        let setup = call(&mut state, 0, 0, 0);
        assert_eq!(setup[4], 5 * 44100 * 4);
        assert_eq!(setup[7], 1.5_f64.to_bits());
        assert_eq!(setup[8], 0.25_f64.to_bits());
        call(&mut state, 5, 0, 0);
        call(&mut state, 19, 0, 0);
        assert_eq!(call(&mut state, 21, 0, 0)[0], 13);
        assert_eq!(call(&mut state, 23, 16, 0)[4], 16);
        let short = call(&mut state, 1, 24, 24);
        assert_eq!(&short[1..5], &[1, 0, 16, 16]);
        assert_eq!(&short[10..], &[0, (4.0_f64 / 44100.0).to_bits(), 1, 1]);
        assert_eq!(call(&mut state, 1, 24, 24)[4], 0);
    }
}
