use telegram_caption_wire::{
    Call, ModelPart, Operation, Request, MAXIMUM_APPEND_SAMPLES, MAXIMUM_LANGUAGES_LENGTH, MAXIMUM_MODEL_BYTES,
    MAXIMUM_PART_BYTES,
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
