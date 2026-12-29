use loom_bridge::{LoomBridgeAnswer, find, keep};
use portable_sound_queue::{CopySpan, Follow, Output, Queue, Render};
use std::sync::Mutex;

const WORD: usize = 8;
const HEADER: usize = 4 * WORD;
const SPAN: usize = 4 * WORD;
const OPEN: u64 = 1 << 0;
const ROOM: u64 = 1 << 1;
const ALIGNS: u64 = 1 << 2;
const DRIVING: u64 = 1 << 3;
const ACCEPTED: u64 = 1 << 4;
const FOLLOW: u64 = 1 << 5;
const NOTIFY: u64 = 1 << 6;
const RELEASE_CLOCK: u64 = 1 << 7;
const HOLD_CLOCK: u64 = 1 << 8;
const DROP_AT_CLOCK: u64 = 1 << 9;

enum Pending {
    Follow(Follow),
    Tick,
}

struct Port {
    queue: Queue<u64>,
    next: u64,
    pending: Option<Pending>,
}

fn open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || {
        if id != 0 { return None; }
        let sample_rate = i64::from_le_bytes(input.try_into().ok()?);
        Some(Mutex::new(Port {
            queue: Queue::new(sample_rate)?,
            next: 0,
            pending: None,
        }))
    })
}

struct Effects<'a> {
    tail: &'a mut [[u8; SPAN]],
    spans: usize,
    retired: usize,
}

impl Output for Effects<'_> {
    type Token = u64;

    fn copy(&mut self, span: CopySpan<u64>) {
        let target = &mut self.tail[self.spans];
        target[0..8].copy_from_slice(&span.token.to_le_bytes());
        target[8..16].copy_from_slice(&(span.source_frame as u64).to_le_bytes());
        target[16..24].copy_from_slice(&(span.destination_frame as u64).to_le_bytes());
        target[24..32].copy_from_slice(&(span.frames as u64).to_le_bytes());
        self.spans += 1;
    }

    fn retire(&mut self, _: u64) {
        self.retired += 1;
    }
}

fn step(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(kept) = find::<Mutex<Port>>(id) else { return false };
    let Ok(mut port) = kept.lock() else { return false };
    plan(&mut port, input, output)
}

fn plan(port: &mut Port, input: &[u8], output: &mut [u8]) -> bool {
    let (request, []) = input.as_chunks::<WORD>() else { return false };
    let Ok([op, a, b, c, d]) = <&[[u8; WORD]; 5]>::try_from(request).map(|p| p.map(u64::from_le_bytes)) else {
        return false;
    };
    let Some((header, tail)) = output.split_first_chunk_mut::<HEADER>() else { return false };
    let (tail, []) = tail.as_chunks_mut::<SPAN>() else { return false };
    let Port { queue, next, pending } = port;
    let mut effects = Effects { tail, spans: 0, retired: 0 };
    let mut flags = 0;
    let mut result = 0;
    let mut filled = 0u32;
    match (op, &*pending, a, b, c, d) {
        (0, None, frames, at, 0, 0) => {
            let (Ok(frames), Some(after)) = (usize::try_from(frames), next.checked_add(1)) else { return false };
            if queue.append(*next, frames, f64::from_bits(at)) {
                *next = after;
                flags |= ACCEPTED;
            }
        }
        (1, None, frames, time, rate, played) => {
            let Ok(frames) = u32::try_from(frames).map(|x| x as usize) else { return false };
            if frames.min(queue.chunk_count()) > effects.tail.len() { return false; }
            match queue.render(frames, f64::from_bits(time), f64::from_bits(rate), || f64::from_bits(played), &mut effects) {
                Render::Empty => {}
                Render::Starved { notify, release_clock } => {
                    if notify { flags |= NOTIFY; }
                    if release_clock { flags |= RELEASE_CLOCK; }
                }
                Render::Filled { frames, follow } => {
                    result = follow.until.to_bits();
                    flags |= FOLLOW;
                    if follow.starting { flags |= NOTIFY; }
                    filled = frames as u32;
                    *pending = Some(Pending::Follow(follow));
                }
            }
        }
        (2, Some(Pending::Follow(follow)), estimate, 0, 0, 0) => {
            result = queue.finish_follow(*follow, f64::from_bits(estimate)).to_bits();
            *pending = None;
        }
        (3, None, time, rate, 0, 0) => {
            let (released, drop) = queue.begin_tick(f64::from_bits(time), f64::from_bits(rate));
            if released { flags |= RELEASE_CLOCK | NOTIFY; }
            if drop {
                flags |= DROP_AT_CLOCK;
                *pending = Some(Pending::Tick);
            }
        }
        (4, Some(Pending::Tick), played, 0, 0, 0) => {
            queue.finish_tick(f64::from_bits(played), &mut effects);
            *pending = None;
        }
        (5, None, rate, time, 0, 0) => {
            if queue.flush(f64::from_bits(rate), || f64::from_bits(time), &mut effects) {
                flags |= HOLD_CLOCK;
            }
        }
        (6, None, time, 0, 0, 0) => queue.hold(Some(f64::from_bits(time))),
        (7, None, 0, 0, 0, 0) => queue.pause(),
        (8, None, 0, 0, 0, 0) => queue.forget(),
        (9, None, 0, 0, 0, 0) => queue.measure_again(),
        (10, None, 0, 0, 0, 0) => {
            if queue.play_silently() { flags |= RELEASE_CLOCK | NOTIFY; }
        }
        (11, None, 0, 0, 0, 0) => queue.close(&mut effects),
        _ => return false,
    }
    if queue.is_open() { flags |= OPEN; }
    if queue.has_room() { flags |= ROOM; }
    if queue.aligns_on_render() { flags |= ALIGNS; }
    if queue.is_driving() { flags |= DRIVING; }
    header[0..8].copy_from_slice(&flags.to_le_bytes());
    header[8..16].copy_from_slice(&result.to_le_bytes());
    header[16..24].copy_from_slice(&(effects.retired as u64).to_le_bytes());
    header[24..28].copy_from_slice(&filled.to_le_bytes());
    header[28..32].copy_from_slice(&(effects.spans as u32).to_le_bytes());
    true
}

loom_bridge::border! {
    answer telegram_sound_queue_open = open;
}
loom_bridge::border! {
    fill telegram_sound_queue_step = step;
}

#[test]
fn swift_play_pause_seek_device_change_and_stall() {
    let mut port = Port { queue: Queue::new(1000).unwrap(), next: 0, pending: None };
    let mut output = [0xff; HEADER + SPAN];
    let mut send = |op: u64, a: u64, b: f64, c: f64, d: f64| {
        let input = [op, a, b.to_bits(), c.to_bits(), d.to_bits()].map(u64::to_le_bytes);
        assert!(plan(&mut port, input.as_flattened(), &mut output));
        std::array::from_fn(|i| u64::from_le_bytes(output[i * WORD..][..WORD].try_into().unwrap()))
    };
    let one = 1f64.to_bits();
    let held = OPEN | ROOM | ALIGNS;
    let playing = OPEN | ROOM | DRIVING;
    let start = held | FOLLOW | NOTIFY;
    let four = (1u64 << 32) | 4;
    assert_eq!(send(6, 0, 0., 0., 0.)[0], held);
    assert_eq!(send(0, 8, 0., 0., 0.)[0], held | ACCEPTED);
    assert_eq!(send(1, 4, 0., 1., 0.), [start, 0.004f64.to_bits(), 0, four, 0, 0, 0, 4]);
    assert_eq!(send(2, 0, 0., 0., 0.)[1], 0);
    assert_eq!(send(7, 0, 0., 0., 0.)[0], held);
    assert_eq!(send(1, 4, 0.004, 0., 0.004)[3], 0);
    send(6, 0.004f64.to_bits(), 0., 0., 0.);
    assert_eq!(send(1, 4, 0.004, 1., 0.004), [start, 0.008f64.to_bits(), 1, four, 0, 4, 0, 4]);
    assert_eq!(send(2, 0.004f64.to_bits(), 0., 0., 0.)[1], 0.004f64.to_bits());
    assert_eq!(send(5, one, 0.004, 0., 0.)[0], held | HOLD_CLOCK);
    send(8, 0, 0., 0., 0.);
    send(6, 0.004f64.to_bits(), 0., 0., 0.);
    send(0, 8, 2., 0., 0.);
    assert_eq!(send(1, 4, 0.004, 1., 2.), [start, 2.004f64.to_bits(), 0, four, 1, 0, 0, 4]);
    assert_eq!(send(2, 2f64.to_bits(), 0., 0., 0.)[1], 2f64.to_bits());
    send(8, 0, 0., 0., 0.);
    send(6, 0.008f64.to_bits(), 0., 0., 0.);
    assert_eq!(send(1, 4, 0.008, 1., 2.004), [start, 2.008f64.to_bits(), 1, four, 1, 4, 0, 4]);
    assert_eq!(send(2, 2.004f64.to_bits(), 0., 0., 0.)[1], 2.004f64.to_bits());
    assert_eq!(&send(1, 4, 0.012, 1., 0.)[..4], &[playing | ALIGNS | NOTIFY, 0, 0, 0]);
    assert_eq!(send(3, 0.4f64.to_bits(), 1., 0., 0.)[0], held | RELEASE_CLOCK | NOTIFY | DROP_AT_CLOCK);
    assert_eq!(send(4, 2.008f64.to_bits(), 0., 0., 0.)[0], held);
}
