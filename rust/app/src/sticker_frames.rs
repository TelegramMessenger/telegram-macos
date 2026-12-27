use loom_bridge::{LoomBridgeAnswer, keep};
use telegram_sticker_frames::{Index, decode, decode_stream, encode, encode_stream};

fn encode_frame(frame_size: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(Vec::len, || {
        let size = usize::try_from(frame_size).ok()?;
        encode(input, size)
    })
}

fn decode_frame(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    id == 0 && decode(input, output)
}

fn encode_pixel_stream(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(Vec::len, || {
        (id == 0).then(|| encode_stream(input)).flatten()
    })
}

fn decode_pixel_stream(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    id == 0 && decode_stream(input, output)
}

fn decode_index(frame_size: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(Vec::len, || {
        let size = usize::try_from(frame_size).ok()?;
        let index = Index::decode(input, size)?;
        let count = u32::try_from(index.frames.len()).ok()?;
        let mut out = Vec::with_capacity(16 + index.frames.len() * 32);
        out.extend_from_slice(&index.fps.to_le_bytes());
        out.extend_from_slice(&index.start_frame.to_le_bytes());
        out.extend_from_slice(&index.end_frame.to_le_bytes());
        out.extend_from_slice(&count.to_le_bytes());
        for (frame, entry) in index.frames {
            out.extend_from_slice(&frame.to_le_bytes());
            out.extend_from_slice(&entry.offset.to_le_bytes());
            out.extend_from_slice(&entry.length.to_le_bytes());
            out.extend_from_slice(&i64::from(entry.finished).to_le_bytes());
        }
        Some(out)
    })
}

loom_bridge::border! {
    answer telegram_sticker_encode = encode_frame;
    answer telegram_sticker_encode_stream = encode_pixel_stream;
    answer telegram_sticker_index_decode = decode_index;
}

loom_bridge::border! {
    fill telegram_sticker_decode = decode_frame;
    fill telegram_sticker_decode_stream = decode_pixel_stream;
}

#[cfg(test)]
mod tests {
    use super::*;
    use telegram_sticker_frames::Entry;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok();
        id.filter(|_| text.ends_with("state: 0 }"))
    }

    #[test]
    fn sticker_frames_border_round_trips_and_validates() {
        let frame = vec![0u8; 256];
        assert!(id(encode_frame(1, &frame)).is_none());
        assert!(id(encode_frame(257, &frame)).is_none());
        let encoded_id = id(encode_frame(256, &frame)).unwrap();
        let stored = encode(&frame, 256).unwrap();
        let _ = encoded_id;
        let mut decoded = vec![1u8; 256];
        assert!(decode_frame(0, &stored, &mut decoded));
        assert_eq!(decoded, frame);
        assert!(!decode_frame(1, &stored, &mut decoded));
        assert!(id(encode_pixel_stream(0, &[1, 2, 3])).is_none());
        let stream = encode_stream(&frame).unwrap();
        let mut pixels = vec![1u8; 256];
        assert!(decode_pixel_stream(0, &stream, &mut pixels));
        assert_eq!(pixels, frame);

        let mut index = Index {
            fps: 60,
            start_frame: 0,
            end_frame: 10,
            frames: Default::default(),
        };
        index.frames.insert(
            2,
            Entry {
                offset: 0,
                length: 64,
                finished: true,
            },
        );
        let bytes = index.encode();
        assert!(id(decode_index(256, &bytes)).is_some());
        assert!(id(decode_index(32, &bytes)).is_none());
    }
}
