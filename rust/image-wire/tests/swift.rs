#![forbid(unsafe_code)]

mod line;

#[test]
fn recorded_swift_answers() {
    let mut checked = 0;
    for (number, row) in include_str!("swift.txt").lines().enumerate() {
        let (input, answer) = row.split_once('\t').unwrap();
        assert_eq!(line::answer(input), answer, "line {}", number + 1);
        checked += 1;
    }
    assert!(checked > 100);
}

#[test]
fn counts_that_promise_more_and_deep_trees_are_refused() {
    use telegram_image_wire::*;
    let mut head = vec![0; 57];
    head.extend([0, 0, 0, 0]);
    for _ in 0..1_000_000 {
        head.extend([5, 0, 0, 0, 1]);
    }
    assert_eq!(Reply::decode(&head), None);
    head.truncate(61);
    head.extend([4, 0xff, 0xff, 0xff, 0xff]);
    assert_eq!(Reply::decode(&head), None);
    assert_eq!(Request::decode(&vec![0xff; 2 << 20]), None);
}

#[test]
fn the_largest_scale_is_four() {
    use telegram_image_wire::*;
    let mut head = Vec::new();
    head.extend(1024_i64.to_be_bytes());
    head.extend([0; 8 + 1 + 10 + 2]);
    head.extend(1.0_f64.to_bits().to_be_bytes());
    head.extend([0; 3 + 8 + 4 + 4]);
    let mut request = Request::decode(&head).unwrap();
    request.scale = 4.0;
    assert!(request.has_valid_options());
    request.scale = 4.000_001;
    assert!(!request.has_valid_options());
}

#[test]
fn properties_are_read_to_depth_six() {
    use telegram_image_wire::*;
    let reply = |arrays: usize| {
        let mut head = vec![0; 7 * 8 + 1 + 4];
        head.extend([4, 0, 0, 0, 1, 0, 0, 0, 1, b'a']);
        for _ in 0..arrays {
            head.extend([5, 0, 0, 0, 1]);
        }
        head.extend([0, 1]);
        head
    };
    assert!(Reply::decode(&reply(5)).is_some());
    assert_eq!(Reply::decode(&reply(6)), None);
}

#[test]
fn reply_prefix_and_stripped_decode() {
    use telegram_image_wire::*;
    let cs = vec![0x3C; 8192];
    let make = |color_space: Option<&[u8]>| {
        Reply {
            width: 64,
            height: 64,
            count: 1,
            orientation: 1,
            pixel_width: 0,
            pixel_height: 0,
            row_bytes: 0,
            opaque: true,
            type_name: Some("public.png"),
            color_space,
            named_color_space: Some(1),
            source_bits_per_component: Some(8),
            properties: vec![("k", Property::Integer(9))],
        }
        .encode()
    };
    let full = make(Some(&cs));
    let (meta_len, cs_len) = Reply::read_prefix_header(&full).unwrap();
    assert_eq!(cs_len as usize, cs.len());
    let stripped = [&full[..meta_len], &full[meta_len + cs.len()..]].concat();
    let (reply, span) = Reply::decode_stripped(&stripped).unwrap();
    assert_eq!((reply.type_name, span), (Some("public.png"), Some((meta_len as u64, cs.len() as u64))));

    let empty = make(Some(&[]));
    assert_eq!(Reply::decode_stripped(&empty).unwrap().1, Some((0, 0)));
    let absent = make(None);
    assert_eq!(Reply::decode_stripped(&absent).unwrap().1, None);
    let oversized = make(Some(&vec![0; MAXIMUM_COLOR_SPACE_BYTES + 1]));
    assert_eq!(Reply::read_prefix_header(&oversized), None);
}
