use telegram_caption_wire::{
    Call, MAXIMUM_APPEND_SAMPLES, MAXIMUM_LANGUAGES_LENGTH, MAXIMUM_MODEL_BYTES, MAXIMUM_PART_BYTES, MAXIMUM_THREADS,
    MAXIMUM_VOICE_DETECTOR_BYTES, ModelPart, Operation, Request, encode_samples,
};

fn both(operation: Operation, data: &[u8], expected: Option<Request>) {
    assert_eq!(Request::decode(operation, data), expected);
    let mut call = 1u64.to_be_bytes().to_vec();
    call.extend_from_slice(data);
    assert_eq!(Call::decode(operation, &call).map(|call| call.request), expected);
}

fn model(offset: usize, n: usize) -> Vec<u8> {
    let mut bytes = vec![1];
    bytes.extend_from_slice(&(offset as u32).to_be_bytes());
    bytes.extend_from_slice(&(n as u32).to_be_bytes());
    bytes.resize(9 + n, 42);
    bytes
}

fn stream(id: i64, data: &[u8], sequence: Option<u32>) -> Vec<u8> {
    let mut bytes = id.to_be_bytes().to_vec();
    if let Some(sequence) = sequence {
        bytes.extend_from_slice(&sequence.to_be_bytes());
    }
    bytes.extend_from_slice(&(data.len() as u32).to_be_bytes());
    bytes.extend_from_slice(data);
    bytes
}

#[test]
fn model_lengths_offsets_and_trailing_bytes() {
    let n = MAXIMUM_PART_BYTES;
    both(Operation::ModelPart, &model(MAXIMUM_MODEL_BYTES, n), Some(Request::ModelPart {
        part: ModelPart::Recognizer, offset: MAXIMUM_MODEL_BYTES, bytes: vec![42; n],
    }));
    both(Operation::ModelPart, &model(MAXIMUM_MODEL_BYTES + 1, n), None);
    both(Operation::ModelPart, &model(0, 0), None);
    both(Operation::ModelPart, &model(0, n + 1), None);
    let mut trailing = model(0, n - 1);
    trailing.push(1);
    both(Operation::ModelPart, &trailing, None);
    trailing.truncate(8);
    both(Operation::ModelPart, &trailing, None);
}

#[test]
fn append_and_open_validation_keeps_exact_payloads() {
    let samples = vec![42; MAXIMUM_APPEND_SAMPLES * 4];
    both(Operation::Append, &stream(3, &samples, Some(7)), Some(Request::Append {
        stream: 3, sequence: 7, samples: samples.clone(),
    }));
    for stream_id in [0, -1, i64::MIN] {
        both(Operation::Append, &stream(stream_id, &samples, Some(7)), None);
        both(Operation::Open, &stream(stream_id, b"en", None), None);
    }
    for n in [0, 1, 3, samples.len() - 1] {
        both(Operation::Append, &stream(3, &samples[..n], Some(7)), None);
    }
    let mut trailing = stream(3, &samples[..samples.len() - 4], Some(7));
    trailing.push(1);
    both(Operation::Append, &trailing, None);
    let text = "a".repeat(MAXIMUM_LANGUAGES_LENGTH);
    both(Operation::Open, &stream(3, text.as_bytes(), None), Some(Request::Open {
        stream: 3, languages: text,
    }));
    let mut trailing = stream(3, b"en", None);
    trailing.push(1);
    both(Operation::Open, &trailing, None);
    both(Operation::Open, &stream(3, b"", None), None);
    both(Operation::Open, &stream(3, &[0xff], None), None);
}

#[test]
fn requests_outside_the_budgets_are_never_written() {
    let load = |recognizer_bytes, voice_detector_bytes, threads| Request::BeginLoad { recognizer_bytes, voice_detector_bytes, threads };
    let part = |count| Request::ModelPart { part: ModelPart::Recognizer, offset: 0, bytes: vec![0; count] };
    let open = |stream, count| Request::Open { stream, languages: "e".repeat(count) };
    let append = |stream, count| Request::Append { stream, sequence: 0, samples: vec![0; count] };
    let limit = MAXIMUM_APPEND_SAMPLES * 4;
    for request in [
        load(0, 1, 1),
        load(MAXIMUM_MODEL_BYTES + 1, 1, 1),
        load(1, MAXIMUM_VOICE_DETECTOR_BYTES + 1, 1),
        load(1, 1, 0),
        load(1, 1, 9),
        part(0),
        part(MAXIMUM_PART_BYTES + 1),
        Request::ModelPart { part: ModelPart::Recognizer, offset: MAXIMUM_MODEL_BYTES + 1, bytes: encode_samples(&[0.5]) },
        open(0, 2),
        open(1, 0),
        open(1, 257),
        append(1, 0),
        append(1, 5),
        append(1, limit + 4),
        append(-1, 4),
        Request::Finish { stream: 0, sequence: 0 },
        Request::Close { stream: -5 },
    ] {
        assert!(!request.is_valid() && request.encode().is_none(), "{:?}", request.operation());
    }
    assert!(append(1, limit).encode().is_some());
}

#[test]
fn forged_requests_are_rejected() {
    let part = Request::ModelPart { part: ModelPart::Recognizer, offset: 0, bytes: vec![1] };
    let open = Request::Open { stream: 1, languages: "en".into() };
    for (request, index, byte) in [(&part, 0, 3), (&part, 5, 255), (&open, 12, 0xff), (&open, 0, 0x80)] {
        let mut forged = request.encode().unwrap();
        both(request.operation(), &forged, Some(request.clone()));
        forged[index] = byte;
        both(request.operation(), &forged, None);
    }
}

#[test]
fn requests_keep_their_values_and_reject_every_truncation() {
    let half = encode_samples(&[0.5]);
    let requests = [
        Request::BeginLoad { recognizer_bytes: MAXIMUM_MODEL_BYTES, voice_detector_bytes: 1, threads: 8 },
        Request::ModelPart { part: ModelPart::VoiceDetector, offset: 7, bytes: vec![1, 2, 3] },
        Request::FinishLoad,
        Request::Open { stream: 1, languages: "ru,en".into() },
        Request::Append { stream: i64::MAX, sequence: 3, samples: half.clone() },
        Request::Finish { stream: 2, sequence: u32::MAX },
        Request::Close { stream: 9 },
        Request::Release,
    ];
    let ops: Vec<_> = requests.iter().map(Request::operation).collect();
    assert_eq!(ops.len(), 8);
    for (index, op) in ops.iter().enumerate() {
        assert!(!ops[..index].contains(op));
    }
    for request in &requests {
        let data = request.encode().unwrap();
        assert!(data.len() <= request.operation().maximum_request_bytes());
        assert_eq!(Request::decode(request.operation(), &data), Some(request.clone()));
        for count in 0..data.len() {
            assert_eq!(Request::decode(request.operation(), &data[..count]), None, "{request:?} {count}");
        }
        let mut extended = data;
        extended.push(0);
        assert_eq!(Request::decode(request.operation(), &extended), None);
    }
    let append = Request::Append { stream: 258, sequence: 1, samples: half };
    assert_eq!(append.encode().unwrap(), [0, 0, 0, 0, 0, 0, 1, 2, 0, 0, 0, 1, 0, 0, 0, 4, 0, 0, 0, 0x3f]);
}

#[test]
fn a_call_carries_its_session_and_rejects_a_forged_one() {
    let call = Call { session: 0x0102_0304_0506_0708, request: Request::Close { stream: 9 } };
    let data = call.encode().unwrap();
    assert_eq!(data, [1, 2, 3, 4, 5, 6, 7, 8, 0, 0, 0, 0, 0, 0, 0, 9]);
    assert_eq!(Call::decode(Operation::Close, &data), Some(call));
    for count in 0..data.len() {
        assert_eq!(Call::decode(Operation::Close, &data[..count]), None);
    }
    let mut extended = data.clone();
    extended.push(0);
    assert_eq!(Call::decode(Operation::Close, &extended), None);
    let mut zeroed = data;
    zeroed[..8].fill(0);
    assert_eq!(Call::decode(Operation::Close, &zeroed), None);
    assert_eq!(Call { session: 1, request: Request::Close { stream: -1 } }.encode(), None);
}

#[test]
fn exact_budget_requests_roundtrip() {
    for request in [
        Request::BeginLoad {
            recognizer_bytes: MAXIMUM_MODEL_BYTES,
            voice_detector_bytes: MAXIMUM_VOICE_DETECTOR_BYTES,
            threads: MAXIMUM_THREADS,
        },
        Request::ModelPart { part: ModelPart::Recognizer, offset: MAXIMUM_MODEL_BYTES, bytes: encode_samples(&[0.5]) },
        Request::Open { stream: 1, languages: "e".repeat(MAXIMUM_LANGUAGES_LENGTH) },
    ] {
        let data = request.encode().unwrap();
        assert_eq!(Request::decode(request.operation(), &data), Some(request));
    }
}
