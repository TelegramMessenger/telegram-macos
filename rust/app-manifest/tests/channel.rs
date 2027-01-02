use loom_asset_values::{self as codec, Limits};
use telegram_app_manifest::*;

fn json_store(json: &str) -> Vec<u8> {
    let payload = codec::json(json.as_bytes(), Limits::STORE_REGISTRY, true, true).unwrap();
    codec::save(codec::decode(&payload, Limits::STORE_REGISTRY).unwrap(), MAX_HEADER_BYTES).unwrap()
}

fn empty_fields() -> Vec<u8> {
    vec![7, 0]
}

#[test]
fn start_only_succeeds_once_and_fails_after_close() {
    let mut channel = Channel::new();
    assert!(channel.is_open());
    assert!(!channel.is_started());
    assert!(channel.start());
    assert!(channel.is_started());
    assert!(!channel.start());

    let mut closed = Channel::new();
    assert_eq!(
        closed.finish(ChannelEnd::Closed),
        Some(ChannelFinish { reason: ChannelEnd::Closed, close_read_descriptor: true })
    );
    assert!(!closed.is_open());
    assert!(!closed.start());
    assert!(!closed.is_started());
}

#[test]
fn close_before_start_requests_closing_read_descriptor_once() {
    let mut channel = Channel::new();
    assert_eq!(
        channel.finish(ChannelEnd::Closed),
        Some(ChannelFinish { reason: ChannelEnd::Closed, close_read_descriptor: true })
    );
    assert!(!channel.is_open());
    assert_eq!(channel.finish(ChannelEnd::Closed), None);
    assert_eq!(channel.finish(ChannelEnd::Malformed), None);
}

#[test]
fn close_after_start_defers_read_descriptor_close_to_source() {
    let mut channel = Channel::new();
    assert!(channel.start());
    assert_eq!(
        channel.finish(ChannelEnd::Closed),
        Some(ChannelFinish { reason: ChannelEnd::Closed, close_read_descriptor: false })
    );
    assert!(!channel.is_open());
    assert_eq!(channel.finish(ChannelEnd::Closed), None);
}

#[test]
fn send_encodes_tracks_queued_bytes_and_flushed_releases_budget() {
    let mut channel = Channel::new();
    let fields = json_store(r#"{"version":1}"#);
    let blob = vec![7u8, 8, 9];
    let SendAction::Send(encoded) = channel.send(Message::named("hello").unwrap(), &fields, &blob) else {
        panic!("expected send");
    };
    assert_eq!(channel.queued_bytes(), encoded.len());
    let decoded = Reader::default().append(&encoded).unwrap();
    assert_eq!(decoded.len(), 1);
    assert_eq!(decoded[0].message.name(), "hello");
    assert_eq!(decoded[0].fields().unwrap().int("version"), Some(1));
    assert_eq!(decoded[0].blob, blob);

    channel.flushed(encoded.len());
    assert_eq!(channel.queued_bytes(), 0);
    channel.flushed(100);
    assert_eq!(channel.queued_bytes(), 0);
}

#[test]
fn send_overloads_at_24_mib_limit_and_ends_channel() {
    let mut channel = Channel::new();
    let fields = empty_fields();
    let blob = vec![0u8; MAX_BLOB_BYTES];
    let document = Message::named("document").unwrap();
    let expected_fit = MAX_QUEUED_BYTES / MAX_BLOB_BYTES - 1;
    let mut sent = 0;
    let mut last_size = 0;
    for _ in 0..10 {
        match channel.send(document, &fields, &blob) {
            SendAction::Send(bytes) => {
                sent += 1;
                last_size = bytes.len();
            }
            SendAction::Overloaded(done) => {
                assert_eq!(done, ChannelFinish { reason: ChannelEnd::Overloaded, close_read_descriptor: true });
                break;
            }
            other => panic!("unexpected action: {other:?}"),
        }
    }
    assert_eq!(sent, expected_fit);
    assert_eq!(channel.queued_bytes(), expected_fit * last_size);
    assert!(!channel.is_open());
    assert_eq!(channel.send(document, &fields, &[]), SendAction::Closed);
}

#[test]
fn send_flushing_prevents_overload_and_started_overload_keeps_source_cleanup() {
    let mut channel = Channel::new();
    assert!(channel.start());
    let fields = empty_fields();
    let blob = vec![1u8; MAX_BLOB_BYTES];
    let document = Message::named("document").unwrap();
    for _ in 0..8 {
        let SendAction::Send(bytes) = channel.send(document, &fields, &blob) else {
            panic!("expected send after flushing");
        };
        channel.flushed(bytes.len());
    }
    assert!(channel.is_open());
    assert_eq!(channel.queued_bytes(), 0);

    for _ in 0..5 {
        assert!(matches!(channel.send(document, &fields, &blob), SendAction::Send(_)));
    }
    assert_eq!(
        channel.send(document, &fields, &blob),
        SendAction::Overloaded(ChannelFinish { reason: ChannelEnd::Overloaded, close_read_descriptor: false })
    );
    assert!(!channel.is_open());
}

#[test]
fn send_invalid_frame_does_not_end_channel() {
    let mut channel = Channel::new();
    let oversized_blob = vec![0u8; MAX_BLOB_BYTES + 1];
    assert_eq!(channel.send(Message::named("document").unwrap(), &empty_fields(), &oversized_blob), SendAction::InvalidFrame);
    assert!(channel.is_open());
    assert_eq!(channel.queued_bytes(), 0);

    let mut keys = Vec::new();
    for i in 0..=MAX_FIELDS {
        keys.push(format!(r#""k{i}":{i}"#));
    }
    let too_many = json_store(&format!("{{{}}}", keys.join(",")));
    assert_eq!(channel.send(Message::named("log").unwrap(), &too_many, &[]), SendAction::InvalidFrame);
    assert!(channel.is_open());

    assert_eq!(channel.send(Message::named("quit").unwrap(), &[0xff], &[]), SendAction::InvalidFrame);
    assert!(channel.is_open());
    assert!(matches!(channel.send(Message::named("quit").unwrap(), &empty_fields(), &[]), SendAction::Send(_)));
}

#[test]
fn send_after_end_returns_closed_without_ending_again() {
    let mut channel = Channel::new();
    assert!(channel.finish(ChannelEnd::Closed).is_some());
    assert_eq!(channel.send(Message::named("hello").unwrap(), &empty_fields(), &[]), SendAction::Closed);
    assert_eq!(channel.finish(ChannelEnd::Closed), None);
}

#[test]
fn receive_multi_chunk_delivery_and_multiple_frames_per_chunk() {
    let mut channel = Channel::new();
    assert!(channel.start());
    let first = encode_fields(Message::named("hello").unwrap(), &json_store(r#"{"app":"chats","n":4}"#), &[1, 2, 3]).unwrap();
    let second = encode_fields(Message::named("quit").unwrap(), &empty_fields(), &[]).unwrap();
    let combined = [first.as_slice(), second.as_slice()].concat();

    let mut delivered = Vec::new();
    for chunk in combined.chunks(5) {
        match channel.receive(chunk) {
            ReceiveAction::Frames(frames) => delivered.extend(frames),
            other => panic!("unexpected receive action: {other:?}"),
        }
    }
    assert_eq!(delivered.len(), 2);
    assert_eq!(delivered[0].message.name(), "hello");
    assert_eq!(delivered[0].fields().unwrap().string("app"), Some("chats"));
    assert_eq!(delivered[0].fields().unwrap().int("n"), Some(4));
    assert_eq!(delivered[0].blob, [1, 2, 3]);
    assert_eq!(delivered[1].message.name(), "quit");

    let ReceiveAction::Frames(both) = channel.receive(&combined) else {
        panic!("expected both frames in single chunk");
    };
    assert_eq!(both.len(), 2);
    assert!(channel.is_open());
}

#[test]
fn receive_malformed_or_oversized_frame_ends_channel_with_malformed() {
    for bad in [vec![0xff; 8], vec![0; 8], vec![4, 0, 0, 0, 0, 0, 0, 0, 9, 9, 9, 9]] {
        let mut channel = Channel::new();
        assert!(channel.start());
        let ReceiveAction::End(done) = channel.receive(&bad) else {
            panic!("expected malformed end");
        };
        assert_eq!(done, ChannelFinish { reason: ChannelEnd::Malformed, close_read_descriptor: false });
        assert!(!channel.is_open());
        assert!(matches!(channel.receive(&[]), ReceiveAction::Ignore));
    }
}

#[test]
fn receive_eof_ends_channel_with_closed_and_ignores_subsequent_chunks() {
    let mut channel = Channel::new();
    assert!(channel.start());
    let partial = encode_fields(Message::named("hello").unwrap(), &empty_fields(), &[4, 5]).unwrap();
    let ReceiveAction::Frames(none) = channel.receive(&partial[..4]) else {
        panic!("expected partial buffering");
    };
    assert!(none.is_empty());

    let ReceiveAction::End(done) = channel.receive(&[]) else {
        panic!("expected closed end on eof");
    };
    assert_eq!(done, ChannelFinish { reason: ChannelEnd::Closed, close_read_descriptor: false });
    assert!(!channel.is_open());
    assert!(matches!(channel.receive(&partial[4..]), ReceiveAction::Ignore));
    assert!(matches!(channel.receive(&[]), ReceiveAction::Ignore));
}

#[test]
fn receive_after_close_is_ignored() {
    let mut channel = Channel::new();
    assert!(channel.finish(ChannelEnd::Closed).is_some());
    let frame = encode_fields(Message::named("quit").unwrap(), &empty_fields(), &[]).unwrap();
    assert!(matches!(channel.receive(&frame), ReceiveAction::Ignore));
    assert!(matches!(channel.receive(&[]), ReceiveAction::Ignore));
}

#[test]
fn reader_resets_after_malformed_and_reassembles_trailing_partial_frame() {
    let mut reader = Reader::default();
    let first = encode_fields(Message::named("hello").unwrap(), &json_store(r#"{"app":"a"}"#), &[7, 8]).unwrap();
    let second = encode_fields(Message::named("quit").unwrap(), &empty_fields(), &[]).unwrap();
    let combined = [first.as_slice(), second.as_slice()].concat();
    let malformed = [4u8, 0, 0, 0, 0, 0, 0, 0, 9, 9, 9, 9];
    assert_eq!(reader.append(&[malformed.as_slice(), combined.as_slice()].concat()).unwrap_err(), WireError::Malformed);

    let split = combined.len() - 2;
    let part1 = reader.append(&combined[..split]).unwrap();
    assert_eq!(part1.len(), 1);
    assert_eq!(part1[0].message.name(), "hello");
    assert_eq!(part1[0].blob, [7, 8]);
    let part2 = reader.append(&combined[split..]).unwrap();
    assert_eq!(part2.len(), 1);
    assert_eq!(part2[0].message.name(), "quit");
}

#[test]
fn message_directions_cover_all_seventeen_messages() {
    assert_eq!(Message::ALL.len(), 17);
    for (index, &message) in Message::ALL.iter().enumerate() {
        assert_eq!(message.index(), Some(index as u8));
        assert_eq!(Message::from_index(index as u8), Some(message));
        assert_eq!(message.from_telegram(), index < 10);
    }
    assert_eq!(Message::from_index(17), None);
}

#[test]
fn frame_fields_bytes_roundtrips_canonical_store_record() {
    let fields = json_store(r#"{"app":"chats-glance","dark":true,"grants":["chats.read"]}"#);
    let encoded = encode_fields(Message::named("hello").unwrap(), &fields, &[1, 2, 3]).unwrap();
    let header_len = u32::from_le_bytes(encoded[0..4].try_into().unwrap()) as usize;
    let frame = Frame::decode(&encoded[8..8 + header_len], &encoded[8 + header_len..]).unwrap();
    assert_eq!(frame.fields_bytes(), Some(fields));

    let non_minimal_header = [7u8, 0x82, 0x00, 1, b'f', 7, 0, 1, b'm', 5, 4, b'q', b'u', b'i', b't'];
    let decoded = Frame::decode(&non_minimal_header, &[]).unwrap();
    assert_eq!(decoded.message.name(), "quit");
    assert_eq!(decoded.fields_bytes(), Some(vec![7, 0]));
}
