use crate::avatar_video::{words, write};
use loom_bridge::{LoomBridgeAnswer, border, find, keep};
use std::sync::Mutex;
use telegram_isolated_frame::{FrameError, Header, Kind};
use telegram_isolated_session::{Effect, Limits, Operation, Priority, ServiceError, Session};

border! {
    answer telegram_isolated_session_open = open;
}
border! {
    fill telegram_isolated_session_step = step;
    fill telegram_isolated_session_admit = admit;
    fill telegram_isolated_session_effects = effects;
}

const FAILURES: [ServiceError; 10] = [
    ServiceError::Unavailable,
    ServiceError::UnsupportedOperation,
    ServiceError::InvalidRequest,
    ServiceError::Overloaded,
    ServiceError::Cancelled,
    ServiceError::DeadlineExceeded,
    ServiceError::TimeLimitExceeded,
    ServiceError::ConnectionLost,
    ServiceError::Crashed,
    ServiceError::InvalidReply,
];
const VIOLATION: u64 = FAILURES.len() as u64;
const REJECTION: u64 = VIOLATION + 1;

struct Port {
    session: Session,
    culprits: Vec<u64>,
}

struct Call {
    id: u64,
    generation: u64,
    now: f64,
    timeout: f64,
    time_limit: f64,
    bytes: usize,
    maximum_reply_bytes: usize,
    operation: u32,
    detail: u32,
    kind: Option<Kind>,
    lane: Option<u32>,
    flag: bool,
    is_background: bool,
}

fn read(input: &[u8]) -> Option<(u64, Call)> {
    let [step, id, generation, now, timeout, time_limit, bytes, maximum_reply_bytes, operation, detail, kind, lane, flags] = words(input)?;
    let call = Call {
        id,
        generation,
        now: f64::from_bits(now),
        timeout: f64::from_bits(timeout),
        time_limit: f64::from_bits(time_limit),
        bytes: usize::try_from(bytes).ok()?,
        maximum_reply_bytes: usize::try_from(maximum_reply_bytes).ok()?,
        operation: u32::try_from(operation).ok()?,
        detail: u32::try_from(detail).ok()?,
        kind: Kind::new(u8::try_from(kind).ok()?),
        lane: if flags & 4 != 0 { Some(u32::try_from(lane).ok()?) } else { None },
        flag: flags & 1 != 0,
        is_background: flags & 2 != 0,
    };
    Some((step, call))
}

fn open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || {
        let values = words::<16>(input)?;
        let count = |index: usize| usize::try_from(values[index]).ok();
        let time = |index: usize| f64::from_bits(values[index]);
        let limits = Limits {
            maximum_requests: count(0)?,
            maximum_bytes: count(1)?,
            maximum_failed_starts: count(2)?,
            maximum_losses_per_minute: count(3).filter(|&losses| losses < isize::MAX as usize),
            user_requests_ahead_of_background: count(4)?,
            refuses_paused_requests: values[5] != 0,
            request_lifetime: time(6),
            startup_time: time(7),
            cancellation_grace: time(8),
            relaunch_delay: time(9),
            maximum_relaunch_delay: time(10),
            failed_start_delay: time(11),
            idle_time: time(12),
        };
        let maximum_message_bytes = count(15).filter(|&bytes| bytes != 0);
        let session = Session::new(limits, count(13)?, count(14)?, maximum_message_bytes);
        Some(Mutex::new(Port { session, culprits: Vec::new() }))
    })
}

fn with(id: u64, work: impl FnOnce(&mut Port) -> bool) -> bool {
    find::<Mutex<Port>>(id).is_some_and(|port| port.lock().is_ok_and(|mut port| work(&mut port)))
}

fn step(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((step, call)) = read(input) else { return false };
    with(id, |port| run(port, step, &call).is_some_and(|result| write(output, state(&port.session, result))))
}

fn run(Port { session, culprits }: &mut Port, step: u64, call: &Call) -> Option<u64> {
    let &Call { id, generation, now, flag, .. } = call;
    match step {
        0 => session.tick(now),
        1 => {
            let operation = Operation {
                id: call.operation,
                maximum_reply_bytes: call.maximum_reply_bytes,
                time_limit: call.time_limit,
                lane: call.lane,
                reports_progress: flag,
            };
            let priority = if call.is_background { Priority::Background } else { Priority::User };
            return Some(session.submit(operation, call.bytes, call.timeout, priority, now));
        }
        2 => return Some(session.refuse(*FAILURES.get(call.detail as usize)?)),
        3 => return Some(session.post(flag.then_some(call.bytes), id, now).into()),
        4 => session.refuse_message(now),
        5 => session.cancel(id, flag, now),
        6 => return Some(session.lease(now)),
        7 => session.release(id, now),
        8 => session.give_up(id, now),
        9 => session.end_if_idle(now),
        10 => return Some(session.arrive(call.kind?, id, call.detail, now).unwrap_or(0)),
        11 => session.violate(call.detail, now),
        12 => return Some(session.settle(generation, id, flag, now).into()),
        13 => culprits.push(id),
        14 => session.disconnect(generation, &std::mem::take(culprits), now),
        15 => session.invalidate(),
        _ => return None,
    }
    Some(0)
}

fn state(session: &Session, result: u64) -> [u64; 7] {
    let (requests, bytes) = session.usage();
    let wake = session.next_wake();
    let flags = u64::from(session.is_live(session.generation())) | u64::from(session.is_ready()) << 1 | u64::from(wake.is_some()) << 2;
    [
        result,
        session.generation(),
        requests as u64,
        bytes as u64,
        wake.unwrap_or(0.0).to_bits(),
        flags,
        session.effects() as u64,
    ]
}

fn admit(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((_, Call { id: request_id, generation, bytes, operation, detail, kind: Some(kind), .. })) = read(input) else {
        return false;
    };
    let header = Header { kind, generation, request_id, operation, detail, payload_bytes: bytes };
    with(id, |port| {
        let result = match port.session.admit(&header) {
            Ok(()) => 0,
            Err(FrameError::ExcessLength) => 1,
            Err(_) => 2,
        };
        write(output, [result])
    })
}

fn effects(id: u64, _: &[u8], output: &mut [u8]) -> bool {
    const SIZE: usize = 7 * 8;
    with(id, |port| {
        output.len() == port.session.effects() * SIZE
            && output.chunks_exact_mut(SIZE).zip(port.session.drain_effects()).all(|(output, effect)| write(output, record(effect)))
    })
}

fn record(effect: Effect) -> [u64; 7] {
    match effect {
        Effect::Launch(generation) => [0, 0, generation, 0, 0, 0, 0],
        Effect::Send(header, id) => [
            1,
            id,
            header.generation,
            header.request_id,
            header.operation.into(),
            header.detail.into(),
            header.kind as u64,
        ],
        Effect::Terminate(generation) => [2, 0, generation, 0, 0, 0, 0],
        Effect::Progress(id, detail) => [3, id, 0, 0, 0, detail.into(), 0],
        Effect::Message => [4, 0, 0, 0, 0, 0, 0],
        Effect::Complete(id, Ok(())) => [5, id, 0, 0, 0, 0, 0],
        Effect::Complete(id, Err(error)) => {
            let (code, detail) = failure(error);
            [6, id, 0, 0, 0, detail, code]
        }
        Effect::Lost(lease) => [7, lease, 0, 0, 0, 0, 0],
        Effect::DropPosts(count) => [8, count as u64, 0, 0, 0, 0, 0],
    }
}

fn failure(error: ServiceError) -> (u64, u64) {
    match error {
        ServiceError::ProtocolViolation(violation) => (VIOLATION, violation.into()),
        ServiceError::Rejected(code) => (REJECTION, code as u64),
        error => (FAILURES.iter().position(|&known| known == error).unwrap_or(0) as u64, 0),
    }
}
