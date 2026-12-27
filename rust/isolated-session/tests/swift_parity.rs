use std::fmt::Write as _;
use telegram_isolated_session::{
    AttachmentCounts, Attachments, Effect, FailureCode, Limits, Message, MessageLimits, Operation, Priority,
    ProtocolError, ServiceError, Session,
};

#[derive(Clone)]
struct TestAttachments(AttachmentCounts);

impl Attachments for TestAttachments {
    fn counts(&self) -> AttachmentCounts { self.0 }
}

fn operation(id: u32) -> Operation {
    Operation {
        id,
        maximum_reply_bytes: if id == 1 { 4096 } else { 65_536 },
        time_limit: 2.0,
        lane: (id == 2).then_some(17),
        reports_progress: id == 2,
    }
}

fn bits(value: f64) -> String { format!("{:x}", value.to_bits()) }

fn number(hex: &str) -> f64 { f64::from_bits(u64::from_str_radix(hex, 16).unwrap()) }

fn bytes(hex: &str) -> Vec<u8> {
    assert_eq!(hex.len() % 2, 0);
    hex.as_bytes().chunks_exact(2)
        .map(|pair| u8::from_str_radix(std::str::from_utf8(pair).unwrap(), 16).unwrap())
        .collect()
}

fn message(value: &Message<TestAttachments>) -> String {
    let mut text = String::new();
    for b in value.bytes() { write!(text, "{b:02x}").unwrap(); }
    let counts = value.counts();
    write!(text, "/{}/{}", counts.files, counts.surfaces).unwrap();
    text
}

fn frame_error(error: ProtocolError) -> String {
    match error {
        ProtocolError::ShortLength => "shortLength".into(),
        ProtocolError::ExcessLength => "excessLength".into(),
        ProtocolError::WrongMagic => "wrongMagic".into(),
        ProtocolError::UnknownVersion(version) => format!("unknownVersion({version})"),
        ProtocolError::UnknownKind(kind) => format!("unknownKind({kind})"),
        ProtocolError::InvalidHeader => "invalidHeader".into(),
        ProtocolError::UnexpectedFrame => "unexpectedFrame".into(),
        ProtocolError::Truncated => "truncated".into(),
    }
}

fn error(value: ServiceError) -> String {
    match value {
        ServiceError::Unavailable => "unavailable".into(),
        ServiceError::UnsupportedOperation => "unsupportedOperation".into(),
        ServiceError::InvalidRequest => "invalidRequest".into(),
        ServiceError::Overloaded => "overloaded".into(),
        ServiceError::Cancelled => "cancelled".into(),
        ServiceError::DeadlineExceeded => "deadlineExceeded".into(),
        ServiceError::TimeLimitExceeded => "timeLimitExceeded".into(),
        ServiceError::ConnectionLost => "connectionLost".into(),
        ServiceError::Crashed => "crashed".into(),
        ServiceError::ProtocolViolation(error) => format!("protocolViolation(main.IsolatedFrameError.{})", frame_error(error)),
        ServiceError::InvalidReply => "invalidReply".into(),
        ServiceError::Rejected(code) => {
            let code = match code {
                FailureCode::MalformedInput => "malformedInput",
                FailureCode::UnsupportedInput => "unsupportedInput",
                FailureCode::ResourceLimit => "resourceLimit",
                FailureCode::Cancelled => "cancelled",
                FailureCode::InternalError => "internalError",
            };
            format!("rejected(main.IsolatedFailureCode.{code})")
        }
    }
}

fn effect(value: Effect<TestAttachments>) -> String {
    match value {
        Effect::Launch(g) => format!("launch:{g}"),
        Effect::Send(data, g) => format!("send:{g}:{}", message(&data)),
        Effect::Terminate(g) => format!("terminate:{g}"),
        Effect::Progress(id, value) => format!("progress:{id}:{}", bits(value)),
        Effect::Message(data) => format!("message:{}", message(&data)),
        Effect::Complete(id, Ok(data)) => format!("ok:{id}:{}", message(&data)),
        Effect::Complete(id, Err(failure)) => format!("error:{id}:{}", error(failure)),
        Effect::Lost(id) => format!("lost:{id}"),
    }
}

fn exercise(session: &mut Session<TestAttachments>, input: &str, now: f64) -> Option<u64> {
    let fields = input.split(':').collect::<Vec<_>>();
    let int = |i: usize| fields[i].parse::<u64>().unwrap();
    match fields[0] {
        "submit" => return Some(session.submit(
            operation(int(1).try_into().unwrap()),
            Message::new(bytes(fields[4]), None),
            number(fields[2]),
            if fields[3] == "u" { Priority::User } else { Priority::Background },
            now,
        )),
        "receive" => {
            let generation = int(1);
            let surfaces = int(2).try_into().unwrap();
            session.receive(bytes(fields[3]), Some(TestAttachments(AttachmentCounts { surfaces, files: 0 })), generation, now);
            while let Some(candidate) = session.next_candidate(generation, now) {
                let valid = candidate.reply().bytes() == candidate.request().bytes()
                    && candidate.reply().counts().is_empty()
                    && candidate.request().counts().is_empty();
                session.settle(candidate, valid, now);
            }
        }
        "cancel" => session.cancel(int(1), fields[2] == "1", now),
        "tick" => session.tick(now),
        "disconnect" => {
            let culprits: Vec<u64> = fields[2].split(',').filter(|v| !v.is_empty()).map(|v| v.parse().unwrap()).collect();
            session.disconnect(int(1), &culprits, now);
        }
        "lease" => return Some(session.lease(now)),
        "release" => session.release(int(1), now),
        "post" => session.post(Message::new(bytes(fields[2]), None), int(1), now),
        "give-up" => session.give_up(int(1), now),
        "invalidate" => session.invalidate(),
        "end-if-idle" => session.end_if_idle(now),
        "refuse-message" => session.refuse_message(now),
        other => panic!("unknown trace operation: {other}"),
    }
    None
}

#[test]
fn canonical_swift_ordered_trace_parity() {
    replay(include_str!("fixtures/swift-order.tsv"), 36, 554);
}

#[test]
#[ignore = "set ISOLATED_SWIFT_TRACES to the generated Swift TSV, then run with --ignored"]
fn full_swift_ordered_trace_parity() {
    let path = std::env::var("ISOLATED_SWIFT_TRACES").expect("Swift trace TSV path");
    replay(&std::fs::read_to_string(path).unwrap(), 290, 25_192);
}

fn replay(source: &str, expected_cases: usize, expected_events: usize) {
    let mut state = None;
    let (mut cases, mut events) = (0, 0);
    for line in source.lines() {
        let fields = line.split('\t').collect::<Vec<_>>();
        let count = |index: usize| fields[index].parse::<usize>().unwrap();
        if fields[0] == "case" {
            let limits = Limits {
                maximum_bytes: count(4),
                maximum_requests: count(5),
                startup_time: number(fields[6]),
                idle_time: 8.0,
                maximum_failed_starts: count(7),
                refuses_paused_requests: fields[8] == "1",
                ..Limits::default()
            };
            let messages = (fields[9] == "1").then_some(MessageLimits { maximum_bytes: 16, surfaces: 1 });
            state = Some(Session::new(limits, count(2), count(3), messages));
            cases += 1;
            continue;
        }
        let session = state.as_mut().expect("case header before event");
        let result = exercise(session, fields[3], number(fields[2]));
        let result = result.map_or("-".to_owned(), |id| id.to_string());
        let next_wake = session.next_wake().map_or("-".to_owned(), bits);
        let (used_count, used_bytes) = session.usage();
        let actual = [
            result,
            session.generation().to_string(),
            u8::from(session.is_ready()).to_string(),
            used_count.to_string(),
            used_bytes.to_string(),
            next_wake,
            session.drain_effects().map(effect).collect::<Vec<_>>().join("|"),
        ];
        let mut expected = fields[4..].to_vec();
        if expected[6] == "-" { expected[6] = ""; }
        assert_eq!(&actual[..], &expected[..], "case {}, event {}, input {}", fields[0], fields[1], fields[3]);
        events += 1;
    }
    assert_eq!((cases, events), (expected_cases, expected_events), "trace corpus size");
    eprintln!("matched {events} ordered transition records across {cases} independent Swift traces");
}
