use loom_bridge::{LoomBridgeAnswer, find, keep};
use portable_sound_queue::film::{Command, Effect, Player, Status};
use portable_sound_queue::{Follow, Render, Sound};
use std::sync::Mutex;

const WORD: usize = 8;
const HEADER: usize = 3 * WORD;
const OPEN: u64 = 1 << 0;
const ROOM: u64 = 1 << 1;
const ALIGNS: u64 = 1 << 2;
const DRIVING: u64 = 1 << 3;
const FOLLOW: u64 = 1 << 4;
const NOTIFY: u64 = 1 << 5;
const RELEASE_CLOCK: u64 = 1 << 6;
const HOLD_CLOCK: u64 = 1 << 7;
const DROP_AT_CLOCK: u64 = 1 << 8;
const PLAYING: u64 = 1 << 0;
const RUNNING: u64 = 1 << 1;

enum Pending {
    Follow(Follow),
    Tick,
}

struct Port {
    sound: Sound,
    pending: Option<Pending>,
}

fn words<const N: usize>(input: &[u8]) -> Option<[u64; N]> {
    let (words, []) = input.as_chunks::<WORD>() else { return None };
    <[[u8; WORD]; N]>::try_from(words).ok().map(|words| words.map(u64::from_le_bytes))
}

fn open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    if id != 0 { return keep(|_| 0, || None::<()>); }
    if input.is_empty() { return keep(|_| 0, || Some(Mutex::new(Player::default()))); }
    keep(|_| 0, || {
        let [sample_rate, frame] = words(input)?;
        let sound = Sound::new(i64::try_from(sample_rate).ok()?, usize::try_from(frame).ok()?)?;
        Some(Mutex::new(Port { sound, pending: None }))
    })
}

fn step(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if let Some(port) = find::<Mutex<Port>>(id) {
        return port.lock().is_ok_and(|mut port| plan(&mut port, input, output));
    }
    find::<Mutex<Player>>(id).is_some_and(|player| player.lock().is_ok_and(|mut player| film(&mut player, input, output)))
}

fn film(player: &mut Player, input: &[u8], output: &mut [u8]) -> bool {
    let Some([op, a, id, time]) = words(input) else { return false };
    let value = f64::from_bits(a);
    let command = match op {
        0 => Command::Load,
        1 => Command::Unload,
        2 => Command::Ready { duration: value },
        3 => Command::Ended,
        4 => Command::Failed,
        5 => Command::Play,
        6 => Command::Pause,
        7 => Command::End { at: value },
        8 => Command::Seek { to: value, id },
        9 => Command::Sought { done: value != 0.0 },
        10 => Command::Due,
        11 => Command::Volume(value as f32),
        12 => Command::Muted(value != 0.0),
        13 => Command::Mix(value as f32),
        14 => Command::Loop { start: value, end: f64::from_bits(id) },
        _ => return false,
    };
    let effects = player.step(command, f64::from_bits(time)).iter().map(|effect| match *effect {
        Effect::Play => (1, 0),
        Effect::Pause => (2, 0),
        Effect::Move { to } => (3, to.to_bits()),
        Effect::Wake { after } => (4, after.to_bits()),
        Effect::Cancel => (5, 0),
        Effect::Report(Status::Paused) => (6, 0),
        Effect::Report(Status::Playing) => (6, 1),
        Effect::Report(Status::Waiting) => (6, 2),
        Effect::Answer { id, done } => (7, id << 1 | u64::from(done)),
        Effect::Refuse { id } => (8, id),
        Effect::Tick => (9, 0),
        Effect::End => (10, 0),
        Effect::Volume(level) => (11, f64::from(level).to_bits()),
    }).collect::<Vec<(u64, u64)>>();
    let flags = if player.is_playing() { PLAYING } else { 0 } | if player.is_running() { RUNNING } else { 0 };
    let head = [flags, player.pinned().unwrap_or(f64::NAN).to_bits(), player.duration().unwrap_or(f64::INFINITY).to_bits()];
    let (words, []) = output.as_chunks_mut::<WORD>() else { return false };
    if words.len() < head.len() + effects.len() * 2 { return false; }
    words.fill([0; WORD]);
    let answer = head.into_iter().chain(effects.into_iter().flat_map(|(kind, value)| [kind, value]));
    for (word, value) in words.iter_mut().zip(answer) { *word = value.to_le_bytes(); }
    true
}

fn plan(port: &mut Port, input: &[u8], output: &mut [u8]) -> bool {
    let Some((request, bytes)) = input.split_at_checked(5 * WORD) else { return false };
    let Some([op, a, b, c, d]) = words(request) else { return false };
    let Some((header, space)) = output.split_first_chunk_mut::<HEADER>() else { return false };
    if op != 0 && !bytes.is_empty() { return false; }
    let Port { sound, pending } = port;
    let mut flags = 0;
    let mut result = 0;
    let mut filled = 0;
    match (op, &*pending, a, b, c, d) {
        (0, None, at, 0, 0, 0) => sound.append(bytes, f64::from_bits(at)),
        (1, None, time, rate, played, 0) => {
            match sound.render(space, f64::from_bits(time), f64::from_bits(rate), f64::from_bits(played)) {
                Render::Empty => {}
                Render::Starved { notify, release_clock } => {
                    if notify { flags |= NOTIFY; }
                    if release_clock { flags |= RELEASE_CLOCK; }
                }
                Render::Filled { frames, follow } => {
                    result = follow.until.to_bits();
                    flags |= FOLLOW;
                    if follow.starting { flags |= NOTIFY; }
                    filled = frames as u64;
                    *pending = Some(Pending::Follow(follow));
                }
            }
        }
        (2, Some(Pending::Follow(follow)), estimate, 0, 0, 0) => {
            result = sound.finish_follow(*follow, f64::from_bits(estimate)).to_bits();
            *pending = None;
        }
        (3, None, time, rate, 0, 0) => {
            let (released, drop) = sound.control().begin_tick(f64::from_bits(time), f64::from_bits(rate));
            if released { flags |= RELEASE_CLOCK | NOTIFY; }
            if drop {
                flags |= DROP_AT_CLOCK;
                *pending = Some(Pending::Tick);
            }
        }
        (4, Some(Pending::Tick), played, 0, 0, 0) => {
            sound.finish_tick(f64::from_bits(played));
            *pending = None;
        }
        (5, None, rate, time, 0, 0) => {
            if sound.flush(f64::from_bits(rate), f64::from_bits(time)) { flags |= HOLD_CLOCK; }
        }
        (6, None, time, 0, 0, 0) => sound.control().hold(Some(f64::from_bits(time))),
        (7, None, 0, 0, 0, 0) => sound.control().pause(),
        (8, None, 0, 0, 0, 0) => sound.control().forget(),
        (9, None, 0, 0, 0, 0) => sound.control().measure_again(),
        (10, None, 0, 0, 0, 0) => {
            if sound.control().play_silently() { flags |= RELEASE_CLOCK | NOTIFY; }
        }
        (11, None, 0, 0, 0, 0) => sound.close(),
        _ => return false,
    }
    let queue = sound.queue();
    for (is_set, flag) in [(queue.is_open(), OPEN), (queue.has_room(), ROOM), (queue.aligns_on_render(), ALIGNS), (queue.is_driving(), DRIVING)] {
        if is_set { flags |= flag; }
    }
    for (word, value) in header.as_chunks_mut::<WORD>().0.iter_mut().zip([flags, result, filled]) { *word = value.to_le_bytes(); }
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
    let mut port = Port { sound: Sound::new(1000, 1).unwrap(), pending: None };
    let mut send = |op: u64, a: f64, b: f64, c: f64, sound: &[u8], space: usize| {
        let input = [[op, a.to_bits(), b.to_bits(), c.to_bits(), 0].map(u64::to_le_bytes).as_flattened(), sound].concat();
        let mut output = vec![0xff; HEADER + space];
        assert!(plan(&mut port, &input, &mut output));
        let head: [u64; 3] = words(&output[..HEADER]).unwrap();
        (head, output.split_off(HEADER))
    };
    let held = OPEN | ROOM | ALIGNS;
    let playing = OPEN | ROOM | DRIVING;
    let start = held | FOLLOW | NOTIFY;
    assert_eq!(send(6, 0., 0., 0., &[], 0).0[0], held);
    assert_eq!(send(0, 0., 0., 0., &[1, 2, 3, 4, 5, 6, 7, 8], 0).0[0], held);
    assert_eq!(send(1, 0., 1., 0., &[], 4), ([start, 0.004f64.to_bits(), 4], vec![1, 2, 3, 4]));
    assert_eq!(send(2, 0., 0., 0., &[], 0).0[1], 0);
    assert_eq!(send(7, 0., 0., 0., &[], 0).0[0], held);
    assert_eq!(send(1, 0.004, 0., 0.004, &[], 4), ([held, 0, 0], vec![0; 4]));
    send(6, 0.004, 0., 0., &[], 0);
    assert_eq!(send(1, 0.004, 1., 0.004, &[], 4), ([start, 0.008f64.to_bits(), 4], vec![5, 6, 7, 8]));
    assert_eq!(send(2, 0.004, 0., 0., &[], 0).0[1], 0.004f64.to_bits());
    assert_eq!(send(5, 1., 0.004, 0., &[], 0).0[0], held | HOLD_CLOCK);
    send(8, 0., 0., 0., &[], 0);
    send(6, 0.004, 0., 0., &[], 0);
    send(0, 2., 0., 0., &[11, 12, 13, 14, 15, 16, 17, 18], 0);
    assert_eq!(send(1, 0.004, 1., 2., &[], 4), ([start, 2.004f64.to_bits(), 4], vec![11, 12, 13, 14]));
    assert_eq!(send(2, 2., 0., 0., &[], 0).0[1], 2f64.to_bits());
    send(8, 0., 0., 0., &[], 0);
    send(6, 0.008, 0., 0., &[], 0);
    assert_eq!(send(1, 0.008, 1., 2.004, &[], 4), ([start, 2.008f64.to_bits(), 4], vec![15, 16, 17, 18]));
    assert_eq!(send(2, 2.004, 0., 0., &[], 0).0[1], 2.004f64.to_bits());
    assert_eq!(send(1, 0.012, 1., 0., &[], 4), ([playing | ALIGNS | NOTIFY, 0, 0], vec![0; 4]));
    assert_eq!(send(3, 0.4, 1., 0., &[], 0).0[0], held | RELEASE_CLOCK | NOTIFY | DROP_AT_CLOCK);
    assert_eq!(send(4, 2.008, 0., 0., &[], 0).0[0], held);
}

#[test]
fn a_film_gets_its_answer_in_words_and_a_wrong_request_is_refused() {
    let mut player = Player::default();
    let mut send = |op: u64, value: f64, id: u64, length: usize| {
        let input = [op, value.to_bits(), id, 0].map(u64::to_le_bytes);
        let mut output = vec![0xff; length];
        film(&mut player, input.as_flattened(), &mut output).then(|| words::<9>(&output).unwrap())
    };
    let none = f64::NAN.to_bits();
    let endless = f64::INFINITY.to_bits();
    assert_eq!(send(0, 0., 0, 72), Some([0, none, endless, 11, 1f64.to_bits(), 0, 0, 0, 0]));
    assert_eq!(send(8, 3., 7, 72), Some([0, 3f64.to_bits(), endless, 0, 0, 0, 0, 0, 0]));
    assert_eq!(send(2, 2., 0, 72), Some([0, 3f64.to_bits(), 2f64.to_bits(), 2, 0, 3, 2f64.to_bits(), 0, 0]));
    assert_eq!(send(9, 1., 0, 72), Some([0, none, 2f64.to_bits(), 7, 15, 9, 0, 0, 0]));
    assert_eq!(send(5, 0., 0, 72), Some([PLAYING | RUNNING, none, 2f64.to_bits(), 1, 0, 6, 1, 9, 0]));
    assert_eq!(send(15, 0., 0, 72), None);
    assert_eq!(send(6, 0., 0, 64), None);
}
