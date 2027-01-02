use crate::avatar_video::{words, write};
use loom_bridge::{border, find, keep};
use std::sync::Mutex;
use telegram_chunk_playback::{
    Part,
    player::{EndAction, Event, File, Look, Order, Player},
};

border! {
    fill telegram_chunk_step = step;
}

pub(super) const ENDS: [EndAction; 4] = [
    EndAction::Stop,
    EndAction::Act,
    EndAction::Loop,
    EndAction::LoopWithoutSound,
];
const START: u64 = 1;
const YES: u64 = 1;
const ALSO: u64 = 2;

fn step(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    stepped(id, input).is_some_and(|(id, order)| {
        let flags = u64::from(order.is_on) | u64::from(order.is_buffering) << 1;
        let numbers = [
            order.time,
            order.rate,
            order.volume.into(),
            order.since,
            order.duration,
        ];
        let [time, rate, volume, since, duration] = numbers.map(f64::to_bits);
        write(
            output,
            [
                id,
                order.kind as u64,
                order.id,
                flags,
                time,
                rate,
                volume,
                since,
                duration,
            ],
        )
    })
}

fn stepped(id: u64, input: &[u8]) -> Option<(u64, Order)> {
    let call = words(input)?;
    let (event, look) = read(call)?;
    if id != 0 {
        let player = find::<Mutex<Player>>(id)?;
        return Some((id, player.lock().ok()?.step(event, look)));
    }
    let [START, _, flags, minimum, rate, volume, ..] = call else {
        return None;
    };
    let [minimum, rate, volume] = [minimum, rate, volume].map(f64::from_bits);
    let mut player = Player::new(minimum, flags & YES != 0, rate, volume as f32);
    let order = player.step(event, look);
    let kept = keep(|_| 0, || Some(Mutex::new(player)));
    (kept.id != 0).then_some((kept.id, order))
}

fn read(call: [u64; 10]) -> Option<(Event, Look)> {
    let [step, id, flags, value, limit, _, now, time, rate, end] = call;
    let (value, limit) = (f64::from_bits(value), f64::from_bits(limit));
    let (yes, also) = (flags & YES != 0, flags & ALSO != 0);
    let event = match step {
        0 => Event::Continue { done: yes },
        START => Event::Start,
        2 => Event::Tick,
        3 => Event::Part(File {
            id,
            part: Part {
                start: value,
                clipped_start: None,
                end: limit,
            },
        }),
        4 => Event::Parts {
            duration: yes.then_some(value),
            start_not_before: also.then_some(limit),
        },
        5 => Event::Play,
        6 => Event::Pause,
        7 => Event::Toggle,
        8 => Event::Sleep,
        9 => Event::Seek {
            to: value,
            play: yes.then_some(also),
        },
        10 => Event::Settled { seek: id },
        11 => Event::Rate(value),
        12 => Event::Volume(value as f32),
        13 => Event::SoundFound(yes),
        14 => Event::DataAvailable,
        15 => Event::FramePresented,
        16 => Event::VideoStarved { enqueued: yes },
        17 => Event::AudioStarved { enqueued: yes },
        18 => Event::Fail { seek: id },
        _ => return None,
    };
    let look = Look {
        now: f64::from_bits(now),
        time: f64::from_bits(time),
        rate: f64::from_bits(rate),
        end: *ENDS.get(usize::try_from(end).ok()?)?,
    };
    Some((event, look))
}

#[cfg(test)]
mod tests {
    use super::*;

    const HALF: u64 = 0.5_f64.to_bits();

    fn pack(words: &[u64]) -> Vec<u8> {
        words.iter().flat_map(|word| word.to_ne_bytes()).collect()
    }

    fn called(id: u64, event: u64, flags: u64, [value, limit]: [f64; 2]) -> [u64; 9] {
        let mut order = [0; 72];
        let (value, limit) = (value.to_bits(), limit.to_bits());
        assert!(step(
            id,
            &pack(&[event, 4, flags, value, limit, HALF, 0, 0, 0, 0]),
            &mut order
        ));
        words(&order).expect("nine words")
    }

    fn opened() -> u64 {
        called(0, START, 0, [1.0, 1.5])[0]
    }

    fn stepped(id: u64, event: u64, flags: u64, values: [f64; 2]) -> [u64; 8] {
        let [same, order @ ..] = called(id, event, flags, values);
        assert_eq!(same, id);
        order
    }

    fn kinds(id: u64, event: u64, flags: u64, values: [f64; 2]) -> Vec<u64> {
        let mut kinds = vec![stepped(id, event, flags, values)[0]];
        while kinds.last() != Some(&0) {
            kinds.push(stepped(id, 0, 1, [0.0; 2])[0]);
        }
        kinds
    }

    #[test]
    fn the_app_is_told_what_to_do_one_order_at_a_time() {
        let [id, first @ ..] = called(0, START, 0, [1.0, 1.5]);
        assert_eq!(first[..3], [1, 0, 1]);
        assert_eq!(stepped(id, 3, 0, [0.0, 9.0])[0], 0);
        assert_eq!(kinds(id, 4, 1, [9.0, 0.0]), [16, 5, 7, 8, 9, 11, 12, 0]);
        let halt = stepped(id, 9, 3, [4.0, 0.0]);
        assert_eq!((halt[0], halt[1], f64::from_bits(halt[3])), (15, 1, 4.0));
        assert_eq!(kinds(id, 0, 0, [0.0; 2]), [5, 16, 17, 0]);
    }

    #[test]
    fn the_first_call_makes_a_player_with_the_rate_and_volume_it_named() {
        let (one, two) = (opened(), opened());
        assert!(one != 0 && two != 0 && one != two);
        stepped(one, 3, 0, [0.0, 9.0]);
        let mut order = stepped(one, 4, 1, [9.0, 0.0]);
        while order[0] != 11 {
            assert_ne!(order[0], 0);
            order = stepped(one, 0, 1, [0.0; 2]);
        }
        assert_eq!(order[4..6], [1.5_f64.to_bits(), HALF]);
    }

    #[test]
    fn the_time_to_start_at_crosses_with_the_parts() {
        for (flags, limit, plays) in [(1, 5.0, true), (3, 5.0, false), (3, -5.0, true)] {
            let id = opened();
            stepped(id, 3, 0, [0.0, 9.0]);
            kinds(id, 4, flags, [30.0, limit]);
            kinds(id, 15, 0, [0.0; 2]);
            assert_eq!(
                kinds(id, 5, 0, [0.0; 2]).contains(&6),
                plays,
                "{flags} {limit}"
            );
        }
    }

    #[test]
    fn a_call_the_app_never_makes_is_refused() {
        let id = opened();
        let mut order = [0; 72];
        let call = |event, end| pack(&[event, 0, 0, 0, 0, 0, 0, 0, 0, end]);
        assert!(!step(id, &call(19, 0), &mut order));
        assert!(!step(id, &call(2, 4), &mut order));
        assert!(!step(id, &call(2, 0)[8..], &mut order));
        assert!(!step(id, &call(2, 0), &mut order[8..]));
        assert!(!step(0, &call(2, 0), &mut order));
        assert!(step(id, &call(2, 0), &mut order));
    }
}
