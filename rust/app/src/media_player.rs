mod pcm;

use crate::avatar_video::{words, write};
use crate::chunk_playback::ENDS;
use loom_bridge::{border, find, keep};
use std::sync::Mutex;
use telegram_chunk_playback::decoded::{Event, Frame, Order, Player, Reply, Track, Transfer};

border! {
    fill telegram_player_step = step;
}

const ORDER_WORDS: usize = 22;

fn step(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if id == 0 && input.len() == pcm::CALL_SIZE {
        return pcm::step(input, output);
    }
    if output.len() != ORDER_WORDS * 8 {
        return false;
    }
    let Some((id, order)) = next(id, input) else {
        return false;
    };
    let (transfer, slot) = match order.transfer {
        Transfer::None => (0, 0),
        Transfer::Slot(slot) => (1, slot as u64),
        Transfer::Reset => (2, 0),
        Transfer::Finished => (3, 0),
    };
    write(
        output,
        [
            id,
            order.generation,
            order.seek_id,
            order.action as u64,
            order.report as u64,
            order.end as u64,
            order.decode.audio as u64,
            order.decode.video as u64,
            transfer,
            slot,
            u64::from(order.request_audio),
            u64::from(order.show_video),
            Track::Audio.capacity() as u64,
            Track::Video.capacity() as u64,
            order.position.to_bits(),
            order.duration.to_bits(),
            order.base_rate.to_bits(),
            f64::from(order.volume).to_bits(),
            order.rate.to_bits(),
            order.timer.unwrap_or(-1.0).to_bits(),
            order.decode.delay.to_bits(),
            u64::from(order.set_audio_rate),
        ],
    )
}

fn next(id: u64, input: &[u8]) -> Option<(u64, Order)> {
    let [
        event,
        generation,
        track,
        flags,
        time,
        value,
        end,
        duration,
        on_end,
    ] = words(input)?;
    let [time, value, end, duration] = [time, value, end, duration].map(f64::from_bits);
    let at_end = *ENDS.get(usize::try_from(on_end).ok()?)?;
    let track = match track {
        0 => Track::Audio,
        1 => Track::Video,
        _ => return None,
    };
    let yes = flags & 1 != 0;
    let also = flags & 2 != 0;
    if id == 0 {
        if event != 0 {
            return None;
        }
        let mut player = Player::new(yes, also, flags & 4 != 0, value, end as f32);
        let order = player.step(Event::Tick, time, at_end);
        let kept = keep(|_| 0, || Some(Mutex::new(player)));
        return (kept.id != 0).then_some((kept.id, order));
    }
    let event = match event {
        1 => Event::Play,
        2 => Event::Pause,
        3 => Event::Toggle,
        4 => Event::Visible(yes),
        5 => Event::Sleep,
        6 => Event::Seek {
            to: value,
            play: yes.then_some(also),
        },
        7 => Event::Sound(yes),
        8 => Event::PlayOnceWithSound,
        9 => Event::Rate(value),
        10 => Event::Volume(value as f32),
        11 => Event::Tick,
        12 => Event::Flushed { generation },
        13 => Event::Take { generation, track },
        21 => Event::Finish { generation },
        _ => {
            let reply = match event {
                14 => Reply::Opened { duration },
                15 => Reply::Missing,
                16 => Reply::Sought,
                17 => Reply::Busy,
                18 => Reply::Frame(Frame {
                    start: value,
                    end,
                    duration,
                }),
                19 => Reply::End,
                20 => Reply::Failed,
                _ => return None,
            };
            Event::Decoded {
                generation,
                track,
                reply,
            }
        }
    };
    let player = find::<Mutex<Player>>(id)?;
    let order = player.lock().ok()?.step(event, time, at_end);
    Some((id, order))
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::loom_bridge_free;

    fn pack(input: [u64; 9]) -> Vec<u8> {
        input.into_iter().flat_map(u64::to_ne_bytes).collect()
    }

    fn send(id: u64, input: [u64; 9]) -> [u64; ORDER_WORDS] {
        let mut output = [0; ORDER_WORDS * 8];
        assert!(step(id, &pack(input), &mut output));
        words(&output).unwrap()
    }

    #[test]
    fn only_a_complete_call_creates_or_advances_a_player() {
        let mut output = [0; ORDER_WORDS * 8];
        let create = [0, 0, 0, 1, 0, 1.25_f64.to_bits(), 0.5_f64.to_bits(), 0, 0];
        let play = [1, 0, 0, 0, 0, 0, 0, 0, 0];
        assert!(!step(0, &pack(play), &mut output));
        assert!(!step(0, &pack(create)[..71], &mut output));
        assert!(!step(0, &pack(create), &mut output[..8]));
        let first = send(0, create);
        let id = first[0];
        assert_ne!(id, 0);
        assert_eq!(&first[12..14], &[256, 4]);
        assert_eq!(&first[16..18], &create[5..7]);
        assert!(!step(id, &pack(create), &mut output));
        assert!(!step(id, &pack(play), &mut output[..8]));
        let open = send(id, play);
        assert_eq!(&open[..8], &[id, 1, 0, 1, 4, 0, 0, 1]);
        let read = send(id, [14, 1, 1, 0, 0, 0, 0, 6.0_f64.to_bits(), 0]);
        assert_eq!(read[7], 3);
        let packet = [18, 1, 1, 0, 0, 0, 0.5_f64.to_bits(), 0.5_f64.to_bits(), 0];
        let clock = send(id, packet);
        assert_eq!((clock[3], clock[8], clock[9]), (4, 1, 0));
        let flushed = send(id, [12, 1, 0, 0, 0, 0, 0, 0, 0]);
        assert_eq!((flushed[3], flushed[4], flushed[11]), (6, 2, 1));
        assert_eq!(flushed[18], 1.25_f64.to_bits());
        assert_eq!(flushed[21], 0);
        let take = [13, 1, 1, 0, 0, 0, 0, 0, 0];
        assert_eq!(&send(id, take)[8..10], &[1, 0]);
        assert_eq!(send(id, take)[8], 0);
        assert!(loom_bridge_free(id));
        assert!(!step(id, &pack(play), &mut output));
    }
}
