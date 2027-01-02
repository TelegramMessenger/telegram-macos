#![forbid(unsafe_code)]

use telegram_duck_wire::{
    Add, ColorSpace, Framer, MAX_PAYLOAD, Message, RenderStatus, WelcomeStatus, decode, encode,
};

fn bytes(s: &str) -> Vec<u8> {
    (0..s.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&s[i..i + 2], 16).unwrap())
        .collect()
}

#[test]
fn same_frames_as_swift() {
    for line in include_str!("swift.txt").lines() {
        let f: Vec<_> = line.split('|').collect();
        let data = bytes(f[0]);
        let (a, b) = data.split_at(f[1].parse().unwrap());
        let mut framer = Framer::default();
        for (chunk, expected) in [(a, f[2]), (b, f[3])] {
            let mut messages = Vec::new();
            framer.feed(chunk, &mut messages);
            let frames: Vec<_> = messages.iter().flat_map(encode).collect();
            assert_eq!(frames, bytes(&expected[..expected.len() - 1]), "{line}");
            assert_eq!(framer.broken(), expected.ends_with('!'), "{line}");
        }
    }
}

fn render(pose: String, n: usize) -> Message {
    Message::Render {
        sequence: 7,
        slot: 1,
        width: 242,
        height: 243,
        style: 2,
        pose,
        sample: 12.5,
        dim: 0.25,
        look_x: 0.1,
        look_y: -0.1,
        adds: (0..n)
            .map(|i| Add {
                name: format!("eye.{i}"),
                value: i as f32 - 0.25,
            })
            .collect(),
    }
}

#[test]
fn fields_and_limits() {
    let answers = include_str!("swift.txt");
    let mut frames = answers.lines().map(|s| bytes(s.split('|').next().unwrap()));
    let messages = [
        Message::Hello {
            version: 1,
            width: 242,
            height: 243,
            slots: 3,
            color_space: ColorSpace::DisplayP3,
        },
        Message::Welcome {
            version: 1,
            oldest: 1,
            status: WelcomeStatus::Ok,
            slots: 3,
            width: 242,
            height: 243,
            slot_bytes: 235224,
            converts: true,
        },
        render("chat-🦆".into(), 2),
        Message::Rendered {
            sequence: 7,
            slot: 1,
            status: RenderStatus::Ok,
            width: 242,
            height: 243,
            converted: true,
            beak: Some([0.5, 0.25]),
            micros: 1234,
        },
    ];
    for message in &messages {
        let frame = frames.next().unwrap();
        assert_eq!(encode(message), frame);
        assert_eq!(decode(&frame[4..]).as_ref(), Some(message));
    }
    let stream = frames.next().unwrap();
    for split in 0..=stream.len() {
        let mut f = Framer::default();
        let mut result = Vec::new();
        f.feed(&stream[..split], &mut result);
        f.feed(&stream[split..], &mut result);
        assert_eq!(result, messages);
        assert!(!f.broken());
    }
    let mut framer = Framer::default();
    let mut result = Vec::new();
    for b in stream.chunks(1) {
        framer.feed(b, &mut result);
    }
    assert_eq!(result, messages);
    assert!(!framer.broken());

    let mut empty = encode(&render(String::new(), 0));
    *empty.last_mut().unwrap() = 33;
    empty.extend_from_slice(&[0; 33 * 5]);
    assert!(decode(&empty[4..]).is_none());
    let mut long = encode(&render("x".repeat(64), 0));
    let name = long.len() - 66;
    long[name] = 65;
    long.push(0);
    assert!(decode(&long[4..]).is_none());
    let limited = frames.next().unwrap();
    assert_eq!(encode(&render("x".repeat(63) + "🦆", 34)), limited);
    assert_eq!(decode(&limited[4..]), Some(render("x".repeat(63), 32)));
    assert_eq!(
        encode(&Message::Hello {
            version: 1,
            width: -2,
            height: 70000,
            slots: 300,
            color_space: ColorSpace::Srgb
        }),
        frames.next().unwrap()
    );
    for (length, broken) in [(0, true), (MAX_PAYLOAD, false), (MAX_PAYLOAD + 1, true)] {
        let mut f = Framer::default();
        let mut out = Vec::new();
        f.feed(&(length as u32).to_le_bytes(), &mut out);
        f.feed(&stream, &mut out);
        assert_eq!(f.broken(), broken);
        assert!(out.is_empty());
    }
}

fn ordinary_messages() -> [Message; 4] {
    [
        Message::Hello {
            version: 1,
            width: 242,
            height: 242,
            slots: 3,
            color_space: ColorSpace::DisplayP3,
        },
        Message::Welcome {
            version: 1,
            oldest: 1,
            status: WelcomeStatus::Ok,
            slots: 3,
            width: 242,
            height: 242,
            slot_bytes: 242 * 242 * 4,
            converts: true,
        },
        Message::Render {
            sequence: 7,
            slot: 1,
            width: 242,
            height: 242,
            style: 2,
            pose: "chat-🦆".into(),
            sample: 12.5,
            dim: 0.25,
            look_x: 0.1,
            look_y: -0.1,
            adds: vec![
                Add {
                    name: "beak:closed".into(),
                    value: -1.0,
                },
                Add {
                    name: "eye.L:closed_t".into(),
                    value: 0.5,
                },
            ],
        },
        Message::Rendered {
            sequence: 7,
            slot: 1,
            status: RenderStatus::Ok,
            width: 242,
            height: 242,
            converted: true,
            beak: Some([0.5, 0.25]),
            micros: 1234,
        },
    ]
}

#[test]
fn validates_the_ordinary_stream_split_at_every_offset() {
    let messages = ordinary_messages();
    for message in &messages {
        assert_eq!(decode(&encode(message)[4..]).as_ref(), Some(message));
    }
    let stream: Vec<_> = messages.iter().flat_map(encode).collect();
    for split in 0..=stream.len() {
        let mut framer = Framer::default();
        let mut out = Vec::new();
        framer.feed_validated(&stream[..split], &mut out);
        framer.feed_validated(&stream[split..], &mut out);
        assert_eq!(out, stream, "split at {split}");
        assert!(!framer.broken());
    }
}

#[test]
fn validates_the_ordinary_stream_one_byte_at_a_time() {
    let stream: Vec<_> = ordinary_messages().iter().flat_map(encode).collect();
    let mut framer = Framer::default();
    let mut out = Vec::new();
    for byte in stream.chunks(1) {
        framer.feed_validated(byte, &mut out);
    }
    assert_eq!(out, stream);
    assert!(!framer.broken());
}

#[test]
fn a_valid_render_waits_until_its_last_byte() {
    let frame = encode(&ordinary_messages()[2]);
    let mut framer = Framer::default();
    let mut out = Vec::new();
    for chunk in [&frame[..0], &frame[..3], &frame[3..frame.len() - 1]] {
        framer.feed_validated(chunk, &mut out);
        assert!(out.is_empty());
        assert!(!framer.broken());
    }
    framer.feed_validated(&frame[frame.len() - 1..], &mut out);
    assert_eq!(out, frame);
    assert!(!framer.broken());
}
