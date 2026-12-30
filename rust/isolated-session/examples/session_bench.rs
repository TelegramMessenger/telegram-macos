use std::{env, time::Instant};
use telegram_isolated_frame::{Header, Kind};
use telegram_isolated_session::{Limits, Operation, Priority};

#[allow(dead_code)]
#[path = "../tests/framed/mod.rs"]
mod framed;
use framed::{Effect, Message, Session};

const ECHO: Operation = Operation { id: 1, maximum_reply_bytes: 4096, time_limit: 2.0, lane: None, reports_progress: false };
const TALK: Operation = Operation { id: 2, maximum_reply_bytes: 65_536, time_limit: 2.0, lane: Some(17), reports_progress: true };
const SEED: u64 = 0xcbf29ce484222325;

fn wire(kind: Kind, generation: u64, request_id: u64, operation: u32, payload: &[u8]) -> Vec<u8> {
    let header = Header { kind, generation, request_id, operation, detail: 0, payload_bytes: payload.len() };
    let head = telegram_isolated_frame::encoded_head(&header, payload.len()).unwrap();
    let mut bytes = Vec::with_capacity(head.len() + payload.len());
    bytes.extend_from_slice(&head);
    bytes.extend_from_slice(payload);
    bytes
}

fn receive(state: &mut Session<()>, bytes: Vec<u8>, generation: u64, now: f64) {
    state.receive(bytes, None, generation, now);
    while let Some(candidate) = state.next_candidate(generation, now) {
        let valid = candidate.reply.bytes() == candidate.request.bytes();
        state.settle(candidate, valid, now);
    }
}

fn submit(state: &mut Session<()>, operation: Operation, payload: &Message<()>, now: f64) -> u64 {
    state.submit(operation, payload.clone(), f64::INFINITY, Priority::User, now)
}

fn hash(x: u64, y: u64) -> u64 { (x ^ y).wrapping_mul(0x100000001b3) }

fn consume(state: &mut Session<()>, mut checksum: u64) -> u64 {
    for effect in state.take_effects() {
        checksum = match effect {
            Effect::Launch(generation) => hash(checksum, generation),
            Effect::Send(message, generation) => hash(hash(checksum, generation), message.bytes().len() as u64),
            Effect::Terminate(generation) => hash(checksum, generation ^ 0x20),
            Effect::Progress(id, fraction) => hash(hash(checksum, id), fraction.to_bits()),
            Effect::Message(message) => hash(checksum, message.bytes().len() as u64),
            Effect::Complete(id, Ok(message)) => hash(hash(checksum, id), message.bytes().len() as u64),
            Effect::Complete(id, Err(_)) => hash(hash(checksum, id), 0xdead),
            Effect::Lost(lease) => hash(checksum, lease ^ 0x80),
        }
    }
    checksum
}

fn steady(rounds: usize, payload: &Message<()>, operation: Operation) -> u64 {
    let mut state = Session::new(Limits::default(), 1, 0, None);
    let mut checksum = SEED;
    for i in 1..=rounds as u64 {
        let now = i as f64 / 128.0;
        let request = submit(&mut state, operation, payload, now);
        if i == 1 { receive(&mut state, wire(Kind::Ready, 1, 0, 0, &[]), 1, now); }
        receive(&mut state, wire(Kind::Reply, 1, i, operation.id, payload.bytes()), 1, now);
        assert_eq!(request, i);
        checksum = consume(&mut state, checksum);
    }
    assert!(state.scheduler().usage() == (0, 0) && state.scheduler().generation() == 1 && state.scheduler().is_ready());
    checksum
}

fn saturated(rounds: usize, payload: &Message<()>) -> u64 {
    let mut checksum = SEED;
    for round in 0..rounds {
        let now = round as f64;
        let mut state = Session::new(Limits::default(), 4, 8, None);
        for _ in 0..160 { submit(&mut state, ECHO, payload, now); }
        assert_eq!(state.scheduler().usage(), (128, 128 * payload.bytes().len()));
        receive(&mut state, wire(Kind::Ready, 1, 0, 0, &[]), 1, now);
        checksum = consume(&mut state, checksum);
        for i in 1..=128 {
            receive(&mut state, wire(Kind::Reply, 1, i, ECHO.id, payload.bytes()), 1, now);
            checksum = consume(&mut state, checksum);
        }
        assert!(state.scheduler().usage() == (0, 0) && state.scheduler().is_ready());
    }
    checksum
}

fn recovery(rounds: usize, payload: &Message<()>) -> u64 {
    let mut checksum = SEED;
    for round in 0..rounds {
        let now = round as f64;
        let mut state = Session::new(Limits::default(), 2, 2, None);
        let lease = state.scheduler().lease(now);
        for _ in 0..3 { submit(&mut state, ECHO, payload, now); }
        receive(&mut state, wire(Kind::Ready, 1, 0, 0, &[]), 1, now);
        state.scheduler().cancel(1, false, now);
        state.scheduler().disconnect(1, &[2], now);
        receive(&mut state, wire(Kind::Reply, 1, 1, ECHO.id, payload.bytes()), 1, now);
        receive(&mut state, wire(Kind::Ready, 2, 0, 0, &[]), 2, now);
        receive(&mut state, wire(Kind::Reply, 2, 4, ECHO.id, payload.bytes()), 2, now);
        state.scheduler().release(lease, now);
        state.scheduler().end_if_idle(now);
        assert!(state.scheduler().usage() == (0, 0) && state.scheduler().generation() == 2 && !state.scheduler().is_ready());
        checksum = consume(&mut state, checksum);
    }
    checksum
}

fn main() {
    let args: Vec<_> = env::args().skip(1).collect();
    let mode = args.first().map_or("steady", String::as_str);
    let integer = |index: usize, default| args.get(index).map_or(default, |arg| arg.parse::<usize>().unwrap());
    let (count, size, repetitions) = (integer(1, 10000), integer(2, 512), integer(3, 7));
    assert!(count > 0 && size > 0 && size <= 65_536 && (mode == "steady" || size <= ECHO.maximum_reply_bytes) && repetitions > 0);
    let payload = Message::new(vec![0x61; size], None);
    let mut checksum = 0;
    for index in 0..=repetitions {
        let start = Instant::now();
        let result = match mode {
            "steady" => steady(count, &payload, if size <= ECHO.maximum_reply_bytes { ECHO } else { TALK }),
            "saturated" => saturated(count, &payload),
            "recovery" => recovery(count, &payload),
            _ => panic!("unknown mode {mode}"),
        };
        let elapsed = start.elapsed().as_nanos();
        if index == 0 { checksum = result; }
        else {
            assert_eq!(checksum, result);
            println!("{mode}\t{count}\t{size}\t{index}\t{elapsed}\t{result:x}");
        }
    }
}
