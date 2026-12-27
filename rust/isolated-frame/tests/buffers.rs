use telegram_isolated_frame::{Decoder, Frame, FrameError, Header, Kind, MAXIMUM_PAYLOAD_BYTES, Refusal, encoded_head};

fn reply() -> Header {
    Header { kind: Kind::Reply, generation: 1, request_id: 2, operation: 3, detail: 0, payload_bytes: 0 }
}

#[test]
fn one_frame_reuses_its_buffer_only_after_admission() {
    let frame = Frame::<()>::new(reply(), vec![7; 4096]);
    let bytes = frame.encoded().unwrap();
    let address = bytes.as_ptr();
    let mut decoder = Decoder::<()>::new();
    decoder.append(bytes);
    assert_eq!(decoder.next_frame(|_| Err(42)), Err(Refusal::NotAdmitted(42)));
    let received = decoder.next_frame(|_| Ok::<_, ()>(())).unwrap().unwrap();
    assert_eq!(received, frame);
    assert_eq!(received.payload.as_ptr(), address);
    decoder.finish().unwrap();
}

#[test]
fn the_next_chunk_can_be_the_exact_payload() {
    let mut decoder = Decoder::<()>::new();
    let bytes = vec![3; 4096];
    let address = bytes.as_ptr();
    decoder.append(encoded_head(&reply(), bytes.len()).unwrap().to_vec());
    assert_eq!(decoder.next_frame(|_| Ok::<_, ()>(())), Ok(None));
    decoder.append(bytes);
    let next = Frame::<()>::new(reply(), vec![4]);
    decoder.append(next.encoded().unwrap());
    let first = decoder.next_frame::<()>(|_| panic!("already admitted")).unwrap().unwrap();
    assert_eq!(first.payload.as_ptr(), address);
    assert_eq!(first.payload, vec![3; 4096]);
    assert_eq!(decoder.next_frame(|_| Ok::<_, ()>(())), Ok(Some(next)));
    decoder.finish().unwrap();
}

#[test]
fn a_small_frame_does_not_keep_a_large_allocation() {
    let frame = Frame::<()>::new(reply(), vec![8]);
    let mut decoder = Decoder::<()>::new();
    for split in [false, true] {
        let mut bytes = Vec::with_capacity(1 << 20);
        if split {
            decoder.append(encoded_head(&reply(), 1).unwrap().to_vec());
            assert_eq!(decoder.next_frame(|_| Ok::<_, ()>(())), Ok(None));
            bytes.push(8);
        } else {
            bytes.extend(frame.encoded().unwrap());
        }
        decoder.append(bytes);
        let received = decoder.next_frame(|_| Ok::<_, ()>(())).unwrap().unwrap();
        assert_eq!(received, frame);
        assert_eq!(received.payload.capacity(), 1);
    }
}

#[test]
fn rejects_an_excessive_length_before_admission() {
    let mut decoder = Decoder::<()>::new();
    decoder.append(encoded_head(&reply(), MAXIMUM_PAYLOAD_BYTES + 1).unwrap().to_vec());
    assert_eq!(decoder.next_frame::<()>(|_| panic!("too long")), Err(Refusal::Frame(FrameError::ExcessLength)));
}
