use std::collections::HashMap;

use telegram_isolated_frame::{Frame, FrameError, Header, Kind};
use telegram_isolated_session::{FailureCode, Limits, Operation, Priority, ServiceError};

#[allow(dead_code)]
mod framed;
use framed::{Effect, Message, MessageLimits, Session};

const ECHO: Operation =
    Operation { id: 1, maximum_reply_bytes: 4096, time_limit: 2.0, lane: None, reports_progress: false };
const LONG: Operation = Operation { maximum_reply_bytes: 64, time_limit: 60.0, ..ECHO };
const PAYLOAD: &[u8] = &[0, 1, 0x7f, 0x80, 0xff];
const START: [u8; 36] = *b"\0\0\0\x20TGIS\0\x01\x01\0\0\0\0\0\0\0\0\x01\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0";
const READY: [u8; 36] = *b"\0\0\0\x20TGIS\0\x01\x02\0\0\0\0\0\0\0\0\x01\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0";
const REQUEST: [u8; 41] =
    *b"\0\0\0\x25TGIS\0\x01\x03\0\0\0\0\0\0\0\0\x01\0\0\0\0\0\0\0\x01\0\0\0\x01\0\0\x07\xd0\0\x01\x7f\x80\xff";
const REPLY: [u8; 41] =
    *b"\0\0\0\x25TGIS\0\x01\x04\0\0\0\0\0\0\0\0\x01\0\0\0\0\0\0\0\x01\0\0\0\x01\0\0\0\0\0\x01\x7f\x80\xff";
const SECOND_REQUEST: [u8; 41] =
    *b"\0\0\0\x25TGIS\0\x01\x03\0\0\0\0\0\0\0\0\x01\0\0\0\0\0\0\0\x02\0\0\0\x01\0\0\x07\xd0\0\x01\x7f\x80\xff";
const MALFORMED_INPUT: [u8; 36] =
    *b"\0\0\0\x20TGIS\0\x01\x05\0\0\0\0\0\0\0\0\x01\0\0\0\0\0\0\0\x02\0\0\0\x01\0\0\0\x01";
const THIRD_REQUEST: [u8; 41] =
    *b"\0\0\0\x25TGIS\0\x01\x03\0\0\0\0\0\0\0\0\x01\0\0\0\0\0\0\0\x03\0\0\0\x01\0\0\x07\xd0\0\x01\x7f\x80\xff";
const CANCEL: [u8; 36] =
    *b"\0\0\0\x20TGIS\0\x01\x06\0\0\0\0\0\0\0\0\x01\0\0\0\0\0\0\0\x03\0\0\0\x01\0\0\0\0";
const CANCELLED: [u8; 36] =
    *b"\0\0\0\x20TGIS\0\x01\x05\0\0\0\0\0\0\0\0\x01\0\0\0\0\0\0\0\x03\0\0\0\x01\0\0\0\x04";
const BYTE_ORDER: [u8; 38] =
    *b"\0\0\0\x22TGIS\0\x01\x04\0\x01\x02\x03\x04\x05\x06\x07\x08\x11\x12\x13\x14\x15\x16\x17\x18\x21\x22\x23\x24\0\0\0\0\xa1\xb2";
const UNKNOWN_VERSION: [u8; 41] =
    *b"\0\0\0\x25TGIS\0\x02\x04\0\0\0\0\0\0\0\0\x01\0\0\0\0\0\0\0\x01\0\0\0\x01\0\0\0\0\0\x01\x7f\x80\xff";
const WRONG_MAGIC: [u8; 41] =
    *b"\0\0\0\x25TGIT\0\x01\x04\0\0\0\0\0\0\0\0\x01\0\0\0\0\0\0\0\x01\0\0\0\x01\0\0\0\0\0\x01\x7f\x80\xff";
const UNKNOWN_KIND: [u8; 41] =
    *b"\0\0\0\x25TGIS\0\x01\x09\0\0\0\0\0\0\0\0\x01\0\0\0\0\0\0\0\x01\0\0\0\x01\0\0\0\0\0\x01\x7f\x80\xff";
const SHORT_LENGTH: [u8; 4] = [0x00, 0x00, 0x00, 0x1f];
const EXCESS_LENGTH: [u8; 4] = [0x04, 0x00, 0x00, 0x21];
const EXCESS_OPERATION_LENGTH: [u8; 36] =
    *b"\0\0\x10\x21TGIS\0\x01\x04\0\0\0\0\0\0\0\0\x01\0\0\0\0\0\0\0\x01\0\0\0\x01\0\0\0\0";

fn wire(kind: Kind, generation: u64, request_id: u64, detail: u32, payload: &[u8]) -> Vec<u8> {
    let operation = if request_id == 0 { 0 } else { ECHO.id };
    let header = Header { kind, generation, request_id, operation, detail, payload_bytes: payload.len() };
    Frame::<()>::new(header, payload.to_vec()).encoded().unwrap()
}

fn progress(generation: u64, id: u64, detail: u32, payload: &[u8]) -> Vec<u8> {
    wire(Kind::Progress, generation, id, detail, payload)
}

struct Harness {
    session: Session<()>,
    now: f64,
    results: HashMap<u64, Vec<Result<(), ServiceError>>>,
    sent: Vec<Vec<u8>>,
    launched: Vec<u64>,
    terminated: Vec<u64>,
    lost: Vec<u64>,
    progress: Vec<f64>,
}

impl Harness {
    fn new(concurrency: usize, waiting: usize, limits: Limits) -> Self {
        Self::with_messages(concurrency, waiting, limits, None)
    }

    fn with_messages(concurrency: usize, waiting: usize, limits: Limits, messages: Option<MessageLimits>) -> Self {
        Self {
            session: Session::new(limits, concurrency, waiting, messages),
            now: 100.0,
            results: HashMap::new(),
            sent: Vec::new(),
            launched: Vec::new(),
            terminated: Vec::new(),
            lost: Vec::new(),
            progress: Vec::new(),
        }
    }

    fn started(limits: Limits) -> Self {
        let mut harness = Self::new(1, 0, limits);
        harness.echo(PAYLOAD);
        harness.ready();
        harness
    }

    fn filled(concurrency: usize, waiting: usize, requests: u8) -> Self {
        let mut harness = Self::new(concurrency, waiting, Limits::default());
        for value in 1..=requests {
            harness.echo(&[value]);
        }
        harness.ready();
        harness
    }

    fn collect(&mut self) {
        for effect in self.session.take_effects() {
            match effect {
                Effect::Launch(generation) => self.launched.push(generation),
                Effect::Send(frame, _) => self.sent.push(frame.bytes().to_vec()),
                Effect::Terminate(generation) => self.terminated.push(generation),
                Effect::Complete(id, result) => self.results.entry(id).or_default().push(result.map(drop)),
                Effect::Progress(_, fraction) => self.progress.push(fraction),
                Effect::Lost(lease) => self.lost.push(lease),
                Effect::Message(_) => unreachable!(),
            }
        }
    }

    fn submit(&mut self, operation: Operation, payload: &[u8], timeout: f64, priority: Priority) -> u64 {
        let message = Message::new(payload.to_vec(), None);
        let id = self.session.submit(operation, message, timeout, priority, self.now);
        self.collect();
        id
    }

    fn echo(&mut self, payload: &[u8]) -> u64 {
        self.submit(ECHO, payload, f64::INFINITY, Priority::User)
    }

    fn behind(&mut self, payload: &[u8]) -> u64 {
        self.submit(ECHO, payload, f64::INFINITY, Priority::Background)
    }

    fn cancel(&mut self, id: u64) {
        self.session.scheduler().cancel(id, false, self.now);
        self.collect();
    }

    fn cancel_waiting(&mut self, id: u64) {
        self.session.scheduler().cancel(id, true, self.now);
        self.collect();
    }

    fn disconnect(&mut self, generation: u64, culprits: &[u64]) {
        self.session.scheduler().disconnect(generation, culprits, self.now);
        self.collect();
    }

    fn advance(&mut self, interval: f64) {
        self.now += interval;
        self.session.scheduler().tick(self.now);
        self.collect();
    }

    fn receive(&mut self, bytes: Vec<u8>, generation: u64) {
        self.session.receive(bytes, None, generation, self.now);
        while let Some(candidate) = self.session.next_candidate(generation, self.now) {
            let is_valid = candidate.operation.time_limit == LONG.time_limit
                || candidate.reply.bytes() == candidate.request.bytes();
            self.session.settle(candidate, is_valid, self.now);
        }
        self.collect();
    }

    fn generation(&mut self) -> u64 {
        self.session.scheduler().generation()
    }

    fn ready(&mut self) {
        let generation = self.generation();
        self.receive(wire(Kind::Ready, generation, 0, 0, &[]), generation);
    }

    fn reply(&mut self, id: u64, payload: &[u8]) {
        let generation = self.generation();
        self.reply_from(generation, id, payload);
    }

    fn reply_from(&mut self, generation: u64, id: u64, payload: &[u8]) {
        self.receive(wire(Kind::Reply, generation, id, 0, payload), generation);
    }

    fn error(&self, id: u64) -> Option<ServiceError> {
        match self.results.get(&id)?[..] {
            [Err(error)] => Some(error),
            _ => None,
        }
    }

    fn errors<const N: usize>(&self, ids: [u64; N]) -> [Option<ServiceError>; N] {
        ids.map(|id| self.error(id))
    }

    fn succeeded(&self, id: u64) -> bool {
        self.results.get(&id).is_some_and(|results| results[..] == [Ok(())])
    }

    fn all_succeeded(&self, ids: impl IntoIterator<Item = u64>) -> bool {
        ids.into_iter().all(|id| self.succeeded(id))
    }

    fn is_released(&mut self) -> bool {
        self.session.scheduler().usage() == (0, 0)
    }

    fn next_wake(&mut self) -> Option<f64> {
        self.session.scheduler().next_wake()
    }

    fn requests(&self) -> impl Iterator<Item = &Vec<u8>> {
        self.sent.iter().filter(|frame| frame[10] == 3)
    }

    fn request_ids(&self) -> Vec<u64> {
        self.requests().map(|frame| u64::from_be_bytes(frame[20..28].try_into().unwrap())).collect()
    }

    fn sent_payloads(&self) -> Vec<u8> {
        self.requests().map(|frame| frame[36]).collect()
    }

    fn violation(&self, id: u64) -> Option<FrameError> {
        match self.error(id)? {
            ServiceError::ProtocolViolation(index) => Some(self.session.violation(index)),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum Step {
    Reply,
    Cancel,
    Timeout,
    Crash,
}

fn orders(steps: &[Step]) -> Vec<Vec<Step>> {
    if steps.is_empty() {
        return vec![Vec::new()];
    }
    let mut result = Vec::new();
    for step in steps {
        let rest: Vec<_> = steps.iter().copied().filter(|other| other != step).collect();
        result.extend(orders(&rest).into_iter().map(|order| [vec![*step], order].concat()));
    }
    result
}

#[test]
fn every_order_of_reply_cancel_timeout_and_crash_completes_once_and_never_replays() {
    let orders = orders(&[Step::Reply, Step::Cancel, Step::Timeout, Step::Crash]);
    assert_eq!(orders.len(), 24);
    for order in orders {
        let mut harness = Harness::started(Limits::default());
        let next = harness.echo(&[7]);
        for step in &order {
            match step {
                Step::Reply => harness.reply_from(1, 1, PAYLOAD),
                Step::Cancel => harness.cancel(1),
                Step::Timeout => harness.advance(ECHO.time_limit),
                Step::Crash => harness.disconnect(1, &[]),
            }
        }
        let expected = match order[0] {
            Step::Reply => None,
            Step::Cancel => Some(ServiceError::Cancelled),
            Step::Timeout => Some(ServiceError::TimeLimitExceeded),
            Step::Crash => Some(ServiceError::ConnectionLost),
        };
        assert_eq!(harness.results[&1].len(), 1, "{order:?}");
        assert_eq!(harness.error(1), expected, "{order:?}");
        let launched: &[u64] = if harness.results.contains_key(&next) { &[1] } else { &[1, 2] };
        assert_eq!(harness.launched, launched, "{order:?}");
        assert_eq!(harness.terminated[0], 1, "{order:?}");
        harness.reply_from(1, 1, PAYLOAD);
        harness.ready();
        if !harness.results.contains_key(&next) {
            harness.reply(next, &[7]);
        }
        assert_eq!(harness.results[&next].len(), 1, "{order:?}");
        assert_eq!(harness.request_ids().iter().filter(|id| **id == 1).count(), 1, "{order:?}");
        let launches = harness.launched.len();
        let fresh = harness.echo(&[8]);
        if harness.launched.len() > launches {
            harness.ready();
        }
        harness.reply(fresh, &[8]);
        assert!(harness.succeeded(fresh), "{order:?}");
        assert_eq!(harness.launched, [1, 2], "{order:?}");
        assert!(harness.is_released(), "{order:?}");
        assert!(harness.request_ids().is_sorted(), "{order:?}");
    }
}

#[test]
fn a_late_reply_after_cancel_frees_the_helper_without_a_second_completion() {
    let mut harness = Harness::started(Limits::default());
    let next = harness.echo(&[7]);
    harness.cancel(1);
    assert_eq!(harness.session.scheduler().usage().0, 1);
    assert_eq!(harness.request_ids(), [1]);
    harness.reply(1, PAYLOAD);
    assert_eq!(harness.error(1), Some(ServiceError::Cancelled));
    assert_eq!(harness.request_ids(), [1, next]);
    assert_eq!(harness.launched, [1]);
}

#[test]
fn a_helper_that_ignores_a_cancel_is_replaced_after_the_grace_period() {
    let mut harness = Harness::started(Limits::default());
    let next = harness.echo(&[7]);
    harness.cancel(1);
    harness.advance(0.25);
    assert_eq!(harness.terminated, [1]);
    assert_eq!(harness.launched, [1, 2]);
    harness.ready();
    harness.reply(next, &[7]);
    assert!(harness.succeeded(next));
}

#[test]
fn deadlines_cover_queued_active_and_starting_requests() {
    let mut harness = Harness::started(Limits { startup_time: 3.0, ..Limits::default() });
    let queued = harness.submit(ECHO, PAYLOAD, 0.5, Priority::User);
    let patient = harness.echo(PAYLOAD);
    harness.advance(0.5);
    assert_eq!(harness.error(queued), Some(ServiceError::DeadlineExceeded));
    assert!(!harness.results.contains_key(&1));
    assert!(harness.terminated.is_empty());
    harness.advance(1.5);
    assert_eq!(harness.error(1), Some(ServiceError::TimeLimitExceeded));
    assert_eq!(harness.terminated, [1]);
    harness.advance(3.0);
    assert_eq!(harness.error(patient), Some(ServiceError::Unavailable));
    assert_eq!(harness.terminated, [1, 2]);
    assert!(harness.is_released());
    for timeout in [0.0, -1.0, f64::NAN] {
        let id = harness.submit(ECHO, PAYLOAD, timeout, Priority::User);
        assert_eq!(harness.error(id), Some(ServiceError::DeadlineExceeded));
    }
}

#[test]
fn a_short_deadline_reaches_the_helper_and_drains_instead_of_killing_it() {
    let mut harness = Harness::new(1, 0, Limits::default());
    let id = harness.submit(ECHO, PAYLOAD, 0.1, Priority::User);
    harness.ready();
    assert_eq!(harness.sent.last().unwrap()[32..36], [0, 0, 0, 100]);
    harness.advance(0.1);
    assert_eq!(harness.error(id), Some(ServiceError::DeadlineExceeded));
    assert!(harness.terminated.is_empty());
    harness.reply(id, PAYLOAD);
    assert_eq!(harness.next_wake(), Some(harness.now + Limits::default().idle_time));
    assert_eq!(harness.results[&id].len(), 1);
}

#[test]
fn only_an_idle_helper_ends_on_request() {
    let mut harness = Harness::new(1, 0, Limits::default());
    let end_if_idle = |harness: &mut Harness| {
        harness.session.scheduler().end_if_idle(harness.now);
        harness.collect();
    };
    let first = harness.echo(PAYLOAD);
    end_if_idle(&mut harness);
    harness.ready();
    end_if_idle(&mut harness);
    harness.reply(1, PAYLOAD);
    assert!(harness.succeeded(first));
    let lease = harness.session.scheduler().lease(harness.now);
    end_if_idle(&mut harness);
    assert!(harness.terminated.is_empty());
    harness.session.scheduler().release(lease, harness.now);
    end_if_idle(&mut harness);
    assert_eq!(harness.terminated, [1]);
    assert!(harness.lost.is_empty());
    let second = harness.echo(PAYLOAD);
    harness.ready();
    harness.reply(2, PAYLOAD);
    assert!(harness.succeeded(second));
}

#[test]
fn an_idle_helper_stops_and_the_next_request_starts_a_fresh_one_at_once() {
    let mut harness = Harness::started(Limits { idle_time: 5.0, ..Limits::default() });
    harness.reply(1, PAYLOAD);
    harness.advance(4.9);
    assert!(harness.terminated.is_empty());
    let id = harness.echo(PAYLOAD);
    harness.advance(1.0);
    harness.reply(id, PAYLOAD);
    harness.advance(4.9);
    assert!(harness.terminated.is_empty());
    harness.advance(0.1);
    assert_eq!(harness.terminated, [1]);
    assert_eq!(harness.next_wake(), None);
    let next = harness.echo(PAYLOAD);
    assert_eq!(harness.launched, [1, 2]);
    harness.ready();
    harness.reply(next, PAYLOAD);
    assert!(harness.succeeded(next));
}

#[test]
fn a_truncated_reply_fails_when_the_helper_closes() {
    for count in 1..REPLY.len() {
        let mut harness = Harness::started(Limits::default());
        harness.receive(REPLY[..count].to_vec(), 1);
        assert!(!harness.results.contains_key(&1));
        harness.disconnect(1, &[]);
        assert_eq!(harness.error(1), Some(ServiceError::ConnectionLost));
        assert!(harness.is_released());
    }
}

#[test]
fn no_input_leaves_before_the_helper_is_ready_and_a_failed_start_fails_closed() {
    let mut unknown_version = REPLY;
    unknown_version[9] = 2;
    for bytes in [REPLY, unknown_version] {
        let mut harness = Harness::new(1, 0, Limits::default());
        harness.echo(PAYLOAD);
        harness.echo(PAYLOAD);
        harness.receive(bytes.to_vec(), 1);
        assert_eq!(harness.sent, [START]);
        assert_eq!(harness.errors([1, 2]), [Some(ServiceError::Unavailable); 2]);
        assert_eq!(harness.terminated, [1]);
        assert!(harness.is_released());
    }
}

#[test]
fn a_helper_that_a_disk_starts_slowly_still_answers() {
    let mut harness = Harness::new(1, 0, Limits::default());
    let id = harness.echo(PAYLOAD);
    harness.advance(20.0);
    assert!(!harness.results.contains_key(&id));
    harness.ready();
    harness.reply(1, PAYLOAD);
    assert!(harness.succeeded(id));
    assert_eq!(harness.launched, [1]);
}

#[test]
fn repeated_crashes_slow_the_relaunch_and_a_success_resets_it() {
    let mut harness = Harness::started(Limits::default());
    harness.disconnect(1, &[]);
    for (generation, delay) in [(2, 0.25), (3, 0.5), (4, 1.0), (5, 2.0), (6, 2.0)] {
        let id = harness.echo(PAYLOAD);
        assert_eq!(harness.launched.last(), Some(&generation));
        harness.ready();
        harness.disconnect(generation, &[]);
        assert_eq!(harness.error(id), Some(ServiceError::ConnectionLost));
        let waiting = harness.echo(PAYLOAD);
        assert_eq!(harness.launched.last(), Some(&generation));
        assert!((harness.next_wake().unwrap() - harness.now - delay).abs() <= 0.001);
        harness.cancel(waiting);
        harness.now += delay;
    }
    let recovered = harness.echo(PAYLOAD);
    harness.ready();
    harness.reply(*harness.request_ids().last().unwrap(), PAYLOAD);
    assert!(harness.succeeded(recovered));
    harness.disconnect(7, &[]);
    harness.echo(PAYLOAD);
    assert_eq!(harness.launched.last(), Some(&8));
}

#[test]
fn a_helper_that_never_starts_is_tried_once_a_minute_and_requests_fail_at_once() {
    let mut harness = Harness::new(1, 0, Limits::default());
    for (generation, delay) in [(1, 0.0), (2, 0.25), (3, 0.5), (4, 1.0), (5, 60.0), (6, 60.0)] {
        let id = harness.echo(PAYLOAD);
        assert_eq!(harness.launched.last(), Some(&generation));
        harness.disconnect(generation, &[]);
        assert_eq!(harness.error(id), Some(ServiceError::Unavailable));
        if delay > 0.0 {
            harness.now += delay / 2.0;
            let paused = harness.echo(PAYLOAD);
            assert_eq!(harness.error(paused), (delay == 60.0).then_some(ServiceError::Unavailable));
            harness.cancel(paused);
            assert_eq!(harness.launched.last(), Some(&generation));
            harness.now += delay / 2.0;
        }
    }
    harness.echo(PAYLOAD);
    harness.ready();
    harness.disconnect(7, &[]);
    harness.now += 2.0;
    harness.echo(PAYLOAD);
    assert_eq!(harness.launched.last(), Some(&8));
}

#[test]
fn replies_arrive_in_any_order_up_to_the_concurrency_of_the_helper() {
    let mut harness = Harness::filled(4, 0, 6);
    assert_eq!(harness.request_ids(), [1, 2, 3, 4]);
    harness.reply(3, &[3]);
    assert!(harness.succeeded(3));
    assert_eq!(harness.request_ids(), [1, 2, 3, 4, 5]);
    for id in [5, 1, 4, 2, 6] {
        harness.reply(id.into(), &[id]);
    }
    assert!(harness.all_succeeded(1..=6));
    assert_eq!(harness.launched, [1]);
    assert!(harness.is_released());
    assert_eq!(harness.next_wake(), Some(harness.now + Limits::default().idle_time));
}

#[test]
fn user_requests_overtake_background_ones_and_keep_a_slot() {
    let mut harness = Harness::new(3, 0, Limits::default());
    for value in 1..=5 {
        harness.behind(&[value]);
    }
    harness.ready();
    assert_eq!(harness.sent_payloads(), [1, 2]);
    let (user, second) = (harness.echo(&[9]), harness.echo(&[10]));
    assert_eq!(harness.sent_payloads(), [1, 2, 9]);
    harness.reply(1, &[1]);
    assert_eq!(harness.sent_payloads(), [1, 2, 9, 10]);
    assert_eq!(harness.request_ids(), [1, 2, 3, 4]);
    harness.reply(3, &[9]);
    harness.reply(4, &[10]);
    assert!(harness.all_succeeded([user, second]));
    assert_eq!(harness.sent_payloads(), [1, 2, 9, 10, 3]);
}

#[test]
fn waiting_requests_reach_the_helper_and_their_time_limit_starts_with_their_turn() {
    let mut harness = Harness::filled(2, 2, 5);
    assert_eq!(harness.request_ids(), [1, 2, 3, 4]);
    harness.advance(1.5);
    harness.reply(2, &[2]);
    assert_eq!(harness.request_ids(), [1, 2, 3, 4, 5]);
    harness.reply(1, &[1]);
    harness.advance(1.5);
    assert!(harness.terminated.is_empty());
    harness.reply(4, &[4]);
    harness.advance(0.5);
    assert_eq!(harness.terminated, [1]);
    assert_eq!(harness.errors([3, 5]), [Some(ServiceError::TimeLimitExceeded), Some(ServiceError::ConnectionLost)]);
    assert!(harness.all_succeeded([1, 2, 4]));
}

#[test]
fn a_waiting_request_is_withdrawn_without_replacing_the_helper() {
    let mut harness = Harness::filled(2, 2, 4);
    harness.cancel(4);
    harness.receive(wire(Kind::Failure, 1, 4, FailureCode::Cancelled as u32, &[]), 1);
    for id in 1..=3 {
        harness.reply(id.into(), &[id]);
    }
    assert_eq!(harness.error(4), Some(ServiceError::Cancelled));
    assert!(harness.all_succeeded(1..=3) && harness.is_released() && harness.terminated.is_empty());
}

#[test]
fn cancel_if_waiting_does_not_replay_a_discarded_decode_after_helper_loss() {
    let mut harness = Harness::filled(1, 2, 4);
    harness.session.scheduler().cancel(2, true, harness.now);
    harness.collect();
    assert!(!harness.results.contains_key(&2));
    harness.disconnect(1, &[]);
    harness.ready();
    assert_eq!(harness.sent_payloads(), [1, 2, 3, 3, 4]);
    assert_eq!(harness.errors([1, 2]), [Some(ServiceError::ConnectionLost); 2]);
    harness.reply(4, &[3]);
    harness.reply(5, &[4]);
    assert!(harness.all_succeeded([3, 4]) && harness.is_released());

    let mut live = Harness::filled(1, 1, 2);
    live.session.scheduler().cancel(2, true, live.now);
    live.reply(1, &[1]);
    live.reply(2, &[2]);
    assert!(live.all_succeeded([1, 2]) && live.is_released());
}

#[test]
fn a_lost_helper_returns_its_waiting_requests_to_the_next_one_once() {
    let mut harness = Harness::filled(2, 2, 5);
    harness.disconnect(1, &[]);
    assert_eq!(harness.errors([1, 2]), [Some(ServiceError::ConnectionLost); 2]);
    assert!((3..=5).all(|id| !harness.results.contains_key(&id)));
    harness.ready();
    assert_eq!(harness.sent_payloads(), [1, 2, 3, 4, 3, 4, 5]);
    harness = Harness::filled(1, 2, 3);
    harness.disconnect(1, &[]);
    harness.ready();
    assert_eq!(harness.sent_payloads(), [1, 2, 3, 2, 3]);
    harness.disconnect(2, &[]);
    assert_eq!(harness.errors([1, 2, 3]), [Some(ServiceError::ConnectionLost); 3]);
    assert!(harness.is_released());
}

#[test]
fn a_waiting_request_named_for_a_crash_is_not_returned() {
    let mut harness = Harness::filled(2, 2, 4);
    harness.disconnect(1, &[3]);
    let lost = Some(ServiceError::ConnectionLost);
    assert_eq!(harness.errors([1, 2, 3]), [lost, lost, Some(ServiceError::Crashed)]);
    harness.ready();
    assert_eq!(harness.sent_payloads(), [1, 2, 3, 4, 4]);
}

#[test]
fn nothing_waits_in_the_helper_while_a_background_request_is_queued() {
    let mut harness = Harness::new(2, 2, Limits { user_requests_ahead_of_background: 2, ..Limits::default() });
    harness.echo(&[1]);
    harness.echo(&[2]);
    harness.behind(&[100]);
    harness.echo(&[3]);
    harness.echo(&[4]);
    harness.ready();
    assert_eq!(harness.sent_payloads(), [1, 2]);
    harness.reply(1, &[1]);
    assert_eq!(harness.sent_payloads(), [1, 2, 100, 3, 4]);
}

#[test]
fn background_requests_leave_budget_for_the_user() {
    let mut harness = Harness::new(1, 0, Limits { maximum_requests: 4, maximum_bytes: 40, ..Limits::default() });
    let overloaded = Some(ServiceError::Overloaded);
    let first = harness.behind(&[0; 35]);
    assert_eq!(harness.error(first), None);
    let refusal = |harness: &mut Harness, priority| {
        let id = harness.submit(ECHO, &[0], f64::INFINITY, priority);
        harness.error(id)
    };
    assert_eq!(refusal(&mut harness, Priority::Background), overloaded);
    assert_eq!(refusal(&mut harness, Priority::User), None);
    harness.cancel(first);
    assert_eq!(refusal(&mut harness, Priority::Background), None);
    assert_eq!(refusal(&mut harness, Priority::Background), None);
    assert_eq!(refusal(&mut harness, Priority::Background), overloaded);
    assert_eq!(refusal(&mut harness, Priority::User), None);
    assert_eq!(refusal(&mut harness, Priority::User), overloaded);
}

#[test]
fn a_lost_helper_fails_only_the_requests_it_was_running() {
    let mut harness = Harness::filled(4, 0, 6);
    harness.disconnect(1, &[]);
    assert_eq!(harness.errors([1, 2, 3, 4]), [Some(ServiceError::ConnectionLost); 4]);
    assert!(!harness.results.contains_key(&5));
    assert_eq!(harness.launched, [1, 2]);
    harness.ready();
    for id in [5, 6] {
        harness.reply(id, &[id as u8]);
        assert!(harness.succeeded(id));
    }
    assert_eq!(harness.request_ids(), [1, 2, 3, 4, 5, 6]);
}

#[test]
fn a_helper_that_keeps_ending_waits_out_the_minute() {
    let mut harness = Harness::new(1, 0, Limits { maximum_losses_per_minute: Some(3), ..Limits::default() });
    for generation in 1..=3 {
        harness.now += 5.0;
        let id = harness.echo(PAYLOAD);
        assert_eq!(harness.launched.len() as u64, generation);
        harness.ready();
        harness.reply(*harness.request_ids().last().unwrap(), PAYLOAD);
        assert!(harness.succeeded(id));
        harness.disconnect(generation, &[]);
    }
    let waiting = harness.submit(ECHO, PAYLOAD, 200.0, Priority::User);
    harness.advance(29.0);
    assert_eq!(harness.launched.len(), 3);
    assert!(!harness.results.contains_key(&waiting));
    harness.advance(22.0);
    assert_eq!(harness.error(waiting), Some(ServiceError::DeadlineExceeded));
    let next = harness.echo(PAYLOAD);
    assert_eq!(harness.launched.len(), 4);
    harness.ready();
    harness.reply(*harness.request_ids().last().unwrap(), PAYLOAD);
    assert!(harness.succeeded(next));
}

#[test]
fn an_invalid_reply_and_an_expired_time_limit_blame_their_own_request() {
    let lost = Some(ServiceError::ConnectionLost);
    let mut harness = Harness::filled(4, 0, 2);
    harness.reply(2, &[99]);
    assert_eq!(harness.errors([1, 2]), [lost, Some(ServiceError::InvalidReply)]);
    assert_eq!(harness.terminated, [1]);
    harness = Harness::filled(4, 0, 1);
    harness.now += 1.0;
    let late = harness.echo(&[7]);
    harness.advance(1.0);
    assert_eq!(harness.errors([1, late]), [Some(ServiceError::TimeLimitExceeded), lost]);
    assert_eq!(harness.terminated, [1]);
}

#[test]
fn a_reply_to_an_unknown_or_answered_request_ends_the_helper() {
    for id in [2, 9] {
        let mut harness = Harness::filled(4, 0, 3);
        harness.reply(2, &[2]);
        harness.reply(id, &[2]);
        assert_eq!(harness.violation(1), Some(FrameError::UnexpectedFrame));
        assert!(harness.succeeded(2));
        assert_eq!(harness.terminated, [1]);
    }
}

#[test]
fn an_ignored_cancel_waits_for_the_other_requests_before_the_helper_is_replaced() {
    let mut harness = Harness::filled(4, 0, 2);
    harness.cancel(1);
    harness.advance(0.25);
    assert!(harness.terminated.is_empty());
    assert_eq!(harness.next_wake(), Some(102.0));
    let next = harness.echo(&[7]);
    assert_eq!(harness.request_ids(), [1, 2]);
    harness.reply(2, &[2]);
    assert!(harness.succeeded(2));
    harness.advance(0.0);
    assert_eq!(harness.terminated, [1]);
    assert_eq!(harness.launched, [1, 2]);
    harness.ready();
    harness.reply(3, &[7]);
    assert!(harness.succeeded(next));
    assert_eq!(harness.error(1), Some(ServiceError::Cancelled));
}

#[test]
fn a_cancelled_request_that_answers_late_releases_its_slot_and_keeps_the_helper() {
    let mut harness = Harness::filled(4, 0, 2);
    harness.cancel(1);
    harness.advance(0.5);
    harness.reply(1, &[1]);
    let next = harness.echo(&[7]);
    harness.reply(3, &[7]);
    assert!(harness.succeeded(next));
    assert!(harness.terminated.is_empty());
    harness.advance(1.5);
    assert_eq!(harness.error(2), Some(ServiceError::TimeLimitExceeded));
}

#[test]
fn a_cancelled_request_keeps_its_lane_until_the_helper_answers() {
    let mut harness = Harness::new(2, 0, Limits { cancellation_grace: 60.0, ..Limits::default() });
    let lane = Operation { lane: Some(1), ..LONG };
    let [first, second] = [(); 2].map(|()| harness.submit(lane, PAYLOAD, f64::INFINITY, Priority::User));
    harness.ready();
    harness.cancel(first);
    assert_eq!(harness.request_ids(), [1]);
    harness.reply(1, PAYLOAD);
    assert_eq!(harness.request_ids(), [1, 2]);
    harness.reply(2, PAYLOAD);
    assert!(harness.succeeded(second));
}

#[test]
fn forged_progress_ends_the_helper() {
    let reporting = Operation { reports_progress: true, ..LONG };
    for (operation, bytes) in [
        (LONG, progress(1, 1, 1, &[])),
        (reporting, progress(1, 2, 1, &[])),
        (reporting, progress(1, 1, 1_000_001, &[])),
        (reporting, progress(2, 1, 1, &[])),
        (reporting, progress(1, 1, 1, &[1])),
    ] {
        let mut harness = Harness::new(1, 0, Limits::default());
        let id = harness.submit(operation, PAYLOAD, f64::INFINITY, Priority::User);
        harness.ready();
        harness.receive(bytes, 1);
        assert_eq!(harness.terminated, [1]);
        assert!(harness.progress.is_empty());
        assert!(harness.violation(id).is_some());
    }
}

#[test]
fn progress_before_the_helper_is_ready_ends_it() {
    let mut harness = Harness::new(1, 0, Limits::default());
    let reporting = Operation { reports_progress: true, ..LONG };
    harness.submit(reporting, PAYLOAD, f64::INFINITY, Priority::User);
    harness.receive(progress(1, 1, 1, &[]), 1);
    assert_eq!(harness.terminated, [1]);
}

#[test]
fn a_lease_keeps_an_idle_helper_and_ends_with_it() {
    let mut harness = Harness::new(1, 0, Limits::default());
    let lease = harness.session.scheduler().lease(harness.now);
    assert_eq!(harness.next_wake(), None);
    harness.echo(PAYLOAD);
    harness.ready();
    harness.reply(1, PAYLOAD);
    harness.advance(10_000.0);
    assert!(harness.terminated.is_empty());
    assert_eq!(harness.next_wake(), None);
    let other = harness.session.scheduler().lease(harness.now);
    harness.session.scheduler().release(other, harness.now);
    assert_eq!(harness.next_wake(), None);
    harness.disconnect(1, &[]);
    assert_eq!(harness.lost, [lease]);
    harness.disconnect(1, &[]);
    assert_eq!(harness.lost, [lease]);
    harness.echo(PAYLOAD);
    harness.advance(1.0);
    harness.ready();
    assert_eq!(harness.launched, [1, 2]);
    let next = harness.session.scheduler().lease(harness.now);
    harness.reply(2, PAYLOAD);
    harness.advance(10_000.0);
    assert_eq!(harness.terminated, [1]);
    harness.session.scheduler().release(next, harness.now);
    harness.advance(91.0);
    assert_eq!(harness.terminated, [1, 2]);
    assert_eq!(harness.lost, [lease]);
    let last = harness.session.scheduler().lease(harness.now);
    harness.session.scheduler().invalidate();
    harness.collect();
    assert_eq!(harness.lost, [lease, last]);
}

#[test]
fn withdrawing_leaves_a_running_request_alone() {
    let mut harness = Harness::started(Limits::default());
    let waiting = harness.echo(PAYLOAD);
    harness.cancel_waiting(1);
    harness.cancel_waiting(waiting);
    assert_eq!(harness.error(waiting), Some(ServiceError::Cancelled));
    assert!(!harness.results.contains_key(&1));
    harness.reply(1, PAYLOAD);
    assert!(harness.succeeded(1));
    assert_eq!(harness.request_ids(), [1]);
    assert!(harness.is_released());
}

#[test]
fn an_exchange_matches_the_golden_bytes() {
    let mut harness = Harness::new(1, 0, Limits::default());
    assert_eq!(harness.echo(PAYLOAD), 1);
    assert_eq!(harness.sent, [START.as_slice()]);
    harness.receive(READY.to_vec(), 1);
    harness.receive(REPLY.to_vec(), 1);
    assert!(harness.succeeded(1));
    harness.echo(PAYLOAD);
    harness.receive(MALFORMED_INPUT.to_vec(), 1);
    assert_eq!(harness.error(2), Some(ServiceError::Rejected(FailureCode::MalformedInput)));
    harness.echo(PAYLOAD);
    harness.cancel(3);
    harness.receive(CANCELLED.to_vec(), 1);
    assert_eq!(harness.error(3), Some(ServiceError::Cancelled));
    assert_eq!(
        harness.sent,
        [START.as_slice(), REQUEST.as_slice(), SECOND_REQUEST.as_slice(), THIRD_REQUEST.as_slice(), CANCEL.as_slice()]
    );
    assert!(harness.is_released());
    assert_eq!(harness.launched, [1]);
    assert_eq!(harness.next_wake(), Some(harness.now + Limits::default().idle_time));
}

#[test]
fn admission_caps_queued_requests_and_bytes_and_releases_them() {
    let limits = Limits { maximum_requests: 3, maximum_bytes: 10, ..Limits::default() };
    let mut harness = Harness::new(1, 0, limits);
    let first = harness.echo(&[0; 6]);
    let too_large = harness.echo(&[0; 5]);
    assert_eq!(harness.error(too_large), Some(ServiceError::Overloaded));
    harness.echo(&[0; 1]);
    harness.echo(&[0; 1]);
    let too_many = harness.echo(&[0; 1]);
    assert_eq!(harness.error(too_many), Some(ServiceError::Overloaded));
    harness.cancel(first);
    assert_eq!(harness.session.scheduler().usage(), (2, 2));
    harness.echo(&[0; 8]);
    assert_eq!(harness.session.scheduler().usage(), (3, 10));
    harness.session.scheduler().invalidate();
    harness.collect();
    assert!(harness.is_released());
    assert!(harness.results.values().all(|results| results.len() == 1));
    assert_eq!(harness.terminated, [1]);
}

#[test]
fn malformed_replies_fail_one_request_and_replace_the_helper() {
    let cases: [(&[u8], Option<FrameError>); 10] = [
        (&UNKNOWN_VERSION, Some(FrameError::UnknownVersion(2))),
        (&WRONG_MAGIC, Some(FrameError::WrongMagic)),
        (&UNKNOWN_KIND, Some(FrameError::UnknownKind(9))),
        (&SHORT_LENGTH, Some(FrameError::ShortLength)),
        (&EXCESS_LENGTH, Some(FrameError::ExcessLength)),
        (&EXCESS_OPERATION_LENGTH, Some(FrameError::ExcessLength)),
        (&BYTE_ORDER, Some(FrameError::UnexpectedFrame)),
        (&MALFORMED_INPUT, Some(FrameError::UnexpectedFrame)),
        (&READY, Some(FrameError::UnexpectedFrame)),
        (&REQUEST, Some(FrameError::UnexpectedFrame)),
    ];
    let mut invalid_reply = REPLY.to_vec();
    *invalid_reply.last_mut().unwrap() = 0;
    for (bytes, expected) in cases.into_iter().chain([(invalid_reply.as_slice(), None)]) {
        let mut harness = Harness::started(Limits::default());
        let next = harness.echo(&[7]);
        harness.receive(bytes.to_vec(), 1);
        match expected {
            Some(frame_error) => assert_eq!(harness.violation(1), Some(frame_error)),
            None => assert_eq!(harness.error(1), Some(ServiceError::InvalidReply)),
        }
        assert_eq!(harness.terminated, [1]);
        assert_eq!(harness.launched, [1, 2]);
        harness.ready();
        harness.reply(next, &[7]);
        assert!(harness.succeeded(next));
        assert_eq!(harness.request_ids(), [1, next]);
    }
}

#[test]
fn a_helper_that_a_disk_starts_slowly_is_not_given_up() {
    let messages = Some(MessageLimits { maximum_bytes: 1, surfaces: 0 });
    let mut harness = Harness::with_messages(1, 0, Limits::default(), messages);
    let lease = harness.session.scheduler().lease(harness.now);
    harness.session.post(Message::new(vec![1], None), lease, harness.now);
    harness.advance(20.0);
    harness.session.scheduler().give_up(lease, harness.now);
    harness.collect();
    assert!(harness.terminated.is_empty());
    harness.ready();
    harness.session.scheduler().give_up(lease, harness.now);
    harness.collect();
    assert_eq!(harness.terminated, [1]);
    assert_eq!(harness.lost, [lease]);
}

#[test]
fn background_requests_are_not_starved_by_a_stream_of_user_requests() {
    let limits = Limits { user_requests_ahead_of_background: 3, ..Limits::default() };
    let mut harness = Harness::new(1, 0, limits);
    harness.echo(&[1]);
    harness.ready();
    harness.behind(&[100]);
    for value in 2..=6 {
        harness.echo(&[value]);
    }
    for index in 0..7 {
        let payload = harness.sent_payloads()[index];
        harness.reply(index as u64 + 1, &[payload]);
    }
    assert_eq!(harness.sent_payloads(), [1, 2, 3, 4, 100, 5, 6]);
    assert!(harness.is_released());
}

#[test]
fn only_the_running_requests_a_helper_names_are_blamed_for_its_crash() {
    for (culprits, blamed) in [
        (&[3u64, 9][..], &[3u64][..]),
        (&[2][..], &[][..]),
        (&[1, 3][..], &[1, 3][..]),
    ] {
        let mut harness = Harness::filled(3, 0, 3);
        harness.cancel(2);
        harness.disconnect(1, culprits);
        for id in 1..=3 {
            let expected = if id == 2 {
                ServiceError::Cancelled
            } else if blamed.contains(&id) {
                ServiceError::Crashed
            } else {
                ServiceError::ConnectionLost
            };
            assert_eq!(harness.error(id), Some(expected));
        }
    }
}

#[test]
fn paused_requests_are_refused_only_when_the_helper_asks_for_it() {
    for refuses in [false, true] {
        let limits = Limits {
            maximum_losses_per_minute: Some(2),
            refuses_paused_requests: refuses,
            startup_time: 6.0,
            ..Limits::default()
        };
        let mut harness = Harness::new(1, 0, limits);
        for generation in 1..=2 {
            harness.advance(5.0);
            let id = harness.echo(PAYLOAD);
            harness.ready();
            harness.disconnect(generation, &[]);
            assert_eq!(harness.error(id), Some(ServiceError::ConnectionLost));
        }
        let brief = harness.submit(ECHO, PAYLOAD, 3.0, Priority::User);
        let patient = harness.echo(PAYLOAD);
        let expected = refuses.then_some(ServiceError::Unavailable);
        assert_eq!(harness.error(brief), expected);
        assert_eq!(harness.error(patient), expected);
        assert_eq!(harness.launched.len(), 2);
        harness.advance(50.0);
        let soon = harness.echo(PAYLOAD);
        let late = harness.submit(ECHO, PAYLOAD, 1.0, Priority::User);
        assert_eq!(harness.error(soon), None);
        assert_eq!(harness.error(late), expected);
        harness.advance(6.0);
        assert_eq!(harness.launched.len(), 3);
        harness.ready();
        let last_id = *harness.request_ids().last().unwrap();
        harness.reply(last_id, PAYLOAD);
        assert!(harness.succeeded(soon));
    }
}

#[test]
fn a_lane_runs_one_request_while_other_lanes_go_on() {
    for waiting in [0, 2] {
        let mut harness = Harness::new(2, waiting, Limits::default());
        let first = Operation { lane: Some(1), ..LONG };
        let second = Operation { lane: Some(2), ..LONG };
        let ids = [first, first, second, second, first].map(|op| harness.submit(op, PAYLOAD, f64::INFINITY, Priority::User));
        harness.ready();
        assert_eq!(harness.request_ids(), [1, 2]);
        harness.reply(2, PAYLOAD);
        assert!(harness.succeeded(ids[2]));
        harness.reply(3, PAYLOAD);
        assert!(harness.succeeded(ids[3]));
        assert_eq!(harness.request_ids(), [1, 2, 3]);
        for frame in [1, 4, 5] {
            harness.reply(frame, PAYLOAD);
        }
        assert!(harness.all_succeeded(ids));
        assert!(harness.is_released());
    }
}

#[test]
fn progress_reaches_its_request_until_it_ends() {
    let limits = Limits { cancellation_grace: 60.0, ..Limits::default() };
    let mut harness = Harness::new(1, 0, limits);
    let reporting = Operation { reports_progress: true, ..LONG };
    let first = harness.submit(reporting, PAYLOAD, f64::INFINITY, Priority::User);
    let second = harness.submit(reporting, PAYLOAD, f64::INFINITY, Priority::User);
    harness.ready();
    for detail in [0, 250_000, 1_000_000] {
        harness.receive(progress(1, 1, detail, &[]), 1);
    }
    assert_eq!(harness.progress, [0.0, 0.25, 1.0]);
    harness.reply(1, PAYLOAD);
    assert!(harness.succeeded(first));
    harness.cancel(second);
    harness.receive(progress(1, 2, 500_000, &[]), 1);
    assert_eq!(harness.progress.len(), 3);
    harness.reply(2, PAYLOAD);
    assert!(harness.is_released());
    assert!(harness.terminated.is_empty());
}
