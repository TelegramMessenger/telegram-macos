use telegram_widget_render_wire::*;

#[test]
fn payload_and_input_wire_boundaries() {
    assert!(!valid_payload_length(0));
    assert!(valid_payload_length(1));
    assert!(valid_payload_length(PAYLOAD));
    assert!(!valid_payload_length(PAYLOAD + 1));

    let max_payload = vec![b'x'; PAYLOAD];
    let (op, body) = Request::Decode { payload: &max_payload, gzip_only: true }.encode().unwrap();
    assert_eq!(op, 1);
    assert_eq!(body.len(), PAYLOAD + 5);
    assert_eq!(Request::decode(1, &body), Ok(Request::Decode { payload: &max_payload, gzip_only: true }));
    let mut over_body = body.clone();
    over_body.push(0);
    assert_eq!(Request::decode(1, &over_body), Err(InvalidMessage));
    assert_eq!(Request::decode(1, &body[..body.len() - 1]), Err(InvalidMessage));

    let over_payload = vec![b'x'; PAYLOAD + 1];
    assert_eq!(Request::Decode { payload: &over_payload, gzip_only: false }.encode(), Err(InvalidMessage));
    assert_eq!(Request::Decode { payload: &[], gzip_only: false }.encode(), Err(InvalidMessage));

    let html = "a".repeat(PAYLOAD);
    let encoded_page = encode_page(&html).unwrap();
    assert_eq!(encoded_page.len(), PAYLOAD + 4);
    let req = Request::Decode { payload: b"1", gzip_only: false };
    assert_eq!(req.reply(&encoded_page), Ok(html.as_str()));
    let mut over_page = encoded_page.clone();
    over_page.push(b'a');
    assert_eq!(req.reply(&over_page), Err(InvalidMessage));
    assert_eq!(encode_page(""), Err(InvalidMessage));
    assert_eq!(encode_page(&format!("{html}a")), Err(InvalidMessage));

    for kind in [Kind::Down, Kind::Drag, Kind::Up, Kind::Move, Kind::Exit, Kind::Scroll] {
        let input = Input { kind, precise: true, x: 1.0, y: 2.0, clicks: 0, modifiers: 0, dx: 0.0, dy: 0.0, phase: 0, momentum: 0 };
        let (op, bytes) = Request::Input(input).encode().unwrap();
        assert_eq!(op, 4);
        assert_eq!(bytes.len(), 62);
        assert_eq!(Request::decode(4, &bytes), Ok(Request::Input(input)));
        assert_eq!(Request::decode(4, &bytes[..61]), Err(InvalidMessage));
        let mut extra = bytes.clone();
        extra.push(0);
        assert_eq!(Request::decode(4, &extra), Err(InvalidMessage));
        for bad_kind in [0u8, 7, 255] {
            let mut mutated = bytes.clone();
            mutated[0] = bad_kind;
            assert_eq!(Request::decode(4, &mutated), Err(InvalidMessage));
        }
    }
    let bad_clicks = Input { kind: Kind::Down, precise: false, x: 0.0, y: 0.0, clicks: -1, modifiers: 0, dx: 0.0, dy: 0.0, phase: 0, momentum: 0 };
    assert_eq!(Request::Input(bad_clicks).encode(), Err(InvalidMessage));
}

#[test]
fn channel_and_reply_boundaries() {
    let exact_body = vec![b'a'; MESSAGE];
    let (h, b) = Service::Ask(&exact_body).encode().unwrap();
    assert_eq!(b.len(), MESSAGE);
    assert_eq!(Service::decode(h, &b), Ok(Service::Ask(&exact_body)));
    let over_body = vec![b'a'; MESSAGE + 1];
    assert_eq!(Service::Ask(&over_body).encode(), Err(InvalidMessage));
    assert_eq!(Service::decode(h, &over_body), Err(InvalidMessage));

    let (ch, cb) = Client::Menu(&exact_body).encode().unwrap();
    assert_eq!(Client::decode(ch, &cb), Ok(Client::Menu(&exact_body)));
    assert_eq!(Client::Menu(&over_body).encode(), Err(InvalidMessage));
    assert_eq!(Client::decode(ch, &over_body), Err(InvalidMessage));

    let exact_err = "e".repeat(4096);
    let encoded_err = encode_open_reply(Some(&exact_err)).unwrap();
    assert_eq!(open_reply(&encoded_err), Ok(Some(exact_err.as_str())));
    let over_err = "e".repeat(4097);
    assert_eq!(encode_open_reply(Some(&over_err)), Err(InvalidMessage));

    let mut raw_over_err = vec![1u8];
    raw_over_err.extend_from_slice(&(4097u32).to_be_bytes());
    raw_over_err.extend_from_slice(over_err.as_bytes());
    assert_eq!(open_reply(&raw_over_err), Err(InvalidMessage));

    assert_eq!(menu_reply(&encode_menu_reply(7)), Ok(7));
    assert_eq!(menu_reply(&[0, 0, 0]), Err(InvalidMessage));
    assert_eq!(menu_reply(&[0, 0, 0, 0, 0]), Err(InvalidMessage));

    assert_eq!(open_reply_header(1, &[0]), Ok(None));
    assert_eq!(open_reply_header(2, &[0, 0]), Err(InvalidMessage));
    assert_eq!(open_reply_header(encoded_err.len(), &encoded_err[..5]), Ok(Some(4096)));
    assert_eq!(open_reply_header(raw_over_err.len(), &raw_over_err[..5]), Err(InvalidMessage));
    assert_eq!(open_reply_header(5, &[1, 0, 0, 0, 1]), Err(InvalidMessage));

    assert_eq!(ServiceFrame::decode(h, b.len(), &[]), Ok(ServiceFrame::Ask));
    assert_eq!(ServiceFrame::decode(h, MESSAGE + 1, &[]), Err(InvalidMessage));
    assert_eq!(ClientFrame::decode(ch, cb.len(), &[]), Ok(ClientFrame::Menu));
    assert_eq!(ClientFrame::decode(ch, MESSAGE + 1, &[]), Err(InvalidMessage));

    let (fh, fb) = Client::Frame { number: 7, slot: 2, width: 300.0, height: 400.0, top: 10.0, sizes: 3 }.encode().unwrap();
    assert_eq!(
        ClientFrame::decode(fh, fb.len(), &fb),
        Ok(ClientFrame::Frame { number: 7, slot: 2, width: 300.0, height: 400.0, top: 10.0, sizes: 3 })
    );
    assert_eq!(ClientFrame::decode(fh, fb.len() - 1, &fb[..43]), Err(InvalidMessage));

    assert_eq!(encode_decode_header(true, PAYLOAD), Ok([1, 0, 0x40, 0, 0]));
    assert_eq!(encode_decode_header(false, 0), Err(InvalidMessage));
    assert_eq!(encode_decode_header(false, PAYLOAD + 1), Err(InvalidMessage));
    assert_eq!(encode_page_header(PAYLOAD), Ok([0, 0x40, 0, 0]));
    assert_eq!(encode_page_header(0), Err(InvalidMessage));
    assert!(valid_page_reply_header(4 + PAYLOAD, [0, 0x40, 0, 0]));
    assert!(!valid_page_reply_header(5 + PAYLOAD, [0, 0x40, 0, 0]));
    assert!(!valid_page_reply_header(4, [0, 0, 0, 0]));
}

#[test]
fn size_viewport_slot_and_surface_boundaries() {
    for slot in [-1, 4, i64::MIN, i64::MAX] {
        assert!(!accepts_slot(slot));
    }
    for slot in 0..4 {
        assert!(accepts_slot(slot));
    }

    assert!(accepts_size(f64::MIN_POSITIVE, f64::MIN_POSITIVE, 1.0));
    assert!(accepts_size(4096.0, 16384.0, 4.0));
    assert!(!accepts_size(0.0, 100.0, 1.0));
    assert!(!accepts_size(4096.0_f64.next_up(), 100.0, 1.0));
    assert!(!accepts_size(100.0, 0.0, 1.0));
    assert!(!accepts_size(100.0, 16384.0_f64.next_up(), 1.0));
    assert!(!accepts_size(100.0, 100.0, 1.0_f64.next_down()));
    assert!(!accepts_size(100.0, 100.0, 4.0_f64.next_up()));
    assert!(!accepts_size(f64::NAN, 100.0, 1.0));
    assert!(!accepts_size(100.0, f64::INFINITY, 1.0));

    assert!(accepts_viewport((-16384.0_f64).next_up(), 16384.0));
    assert!(accepts_viewport(16384.0, f64::MIN_POSITIVE));
    assert!(!accepts_viewport(-16384.0, 100.0));
    assert!(!accepts_viewport(16384.0_f64.next_up(), 100.0));
    assert!(!accepts_viewport(0.0, 0.0));
    assert!(!accepts_viewport(0.0, 16384.0_f64.next_up()));
    assert!(!accepts_viewport(f64::NAN, 100.0));

    assert!(acceptable_dimensions(16384, 1));
    assert!(!acceptable_dimensions(16385, 1));
    assert!(acceptable_dimensions(1, 16384));
    assert!(!acceptable_dimensions(1, 16385));
    assert!(acceptable_dimensions(4096, 16384));
    assert!(!acceptable_dimensions(4097, 16384));
    assert!(acceptable_dimensions(8192, 8192));
    assert!(!acceptable_dimensions(8193, 8192));
    assert!(acceptable_dimensions(16384, 4096));
    assert!(!acceptable_dimensions(16384, 4097));
    assert!(!acceptable_dimensions(0, 1));
    assert!(!acceptable_dimensions(usize::MAX, 2));

    assert!(acceptable_surface(4096, 16384, 16384, 256 << 20));
    assert!(!acceptable_surface(4096, 16384, 16385, (256 << 20) + 16384));
    assert!(!acceptable_surface(4097, 16384, 4097 * 4, 4097 * 4 * 16384));
    assert!(acceptable_surface(32, 32, 128, 4096));
    assert!(acceptable_surface(32, 32, 128 + 4096, (128 + 4096) * 32));
    assert!(!acceptable_surface(32, 32, 128 + 4097, (128 + 4097) * 32));
    assert!(!acceptable_surface(32, 32, 127, 4096));
    assert!(acceptable_surface(32, 32, 128, 4096 + 16384));
    assert!(!acceptable_surface(32, 32, 128, 4096 + 16385));
    assert!(!acceptable_surface(32, 32, 128, 4095));
    assert!(!acceptable_surface(usize::MAX, usize::MAX, usize::MAX, usize::MAX));

    assert_eq!(pixel_size(300.5, 200.5, 2.0), Some((601, 401)));
    assert_eq!(pixel_size(4096.0, 16384.0, 1.0), Some((4096, 16384)));
    assert_eq!(pixel_size(4096.0, 16384.0, 2.0), None);
    assert_eq!(pixel_size(f64::INFINITY, 100.0, 2.0), None);
    assert_eq!(pixel_size(1e300, 100.0, 2.0), None);
    assert_eq!(pixel_size(100.0, 100.0, 0.0), None);
    assert_eq!(pixel_size(100.0, 100.0, 4.5), None);
}

#[test]
fn geometry_snapshot_frames_and_bounded_text_boundaries() {
    let frame = Geometry::compute(300.0, 1000.0, 900.0, 600, 400).unwrap();
    assert_eq!(frame.scale, 2.0);
    assert_eq!(frame.surface, [300.0, 200.0]);
    assert_eq!(frame.shown, [300.0, 100.0]);
    assert_eq!(Geometry::compute(1.0, 100.0, 0.0, 600, 400).unwrap().scale, 4.0);
    let wide = Geometry::compute(5000.0, 100.0, 0.0, 600, 400).unwrap();
    assert_eq!(wide.scale, 1.0);
    assert_eq!(wide.shown[0], 600.0);
    for (w, h, top) in [
        (f64::NAN, 100.0, 0.0),
        (300.0, f64::INFINITY, 0.0),
        (300.0, 100.0, f64::NAN),
        (1.0_f64.next_down(), 100.0, 0.0),
        (300.0, 0.0, 0.0),
        (300.0, 16384.0_f64.next_up(), 0.0),
        (300.0, 100.0, (-0.0_f64).next_down()),
        (300.0, 100.0, 100.0),
    ] {
        assert_eq!(Geometry::compute(w, h, top, 600, 400), None);
    }

    let mut client = ClientFrames::default();
    assert!(!client.register(0, 4097, 16384, 4097 * 4, 4097 * 4 * 16384));
    assert!(client.register(0, 4096, 16384, 4096 * 4, 256 << 20));
    assert!(client.accept(1, 0, 4096.0_f64.next_up(), 100.0, 0.0, 0).is_none());
    assert!(client.accept(1, 0, 4096.0, 16384.0, 0.0, 0).is_some());
    assert!(client.accept(1, 0, 4096.0, 16384.0, 0.0, 0).is_none());

    assert_eq!(snapshot_rows(300, 200, 1280, 150.0, 0.1, 0.0, 0.1, 2.0), Some(1));
    assert_eq!(snapshot_rows(300, 200, 1280, 150.0, 10.25, 0.0, 10.25, 2.0), Some(21));
    assert_eq!(snapshot_rows(300, 200, 1280, 150.0, 100.0, 0.0, 101.0, 2.0), Some(200));
    assert_eq!(snapshot_rows(300, 200, 1280, 150.0, 100.0, 0.0, 101.0_f64.next_up(), 2.0), None);
    assert_eq!(snapshot_rows(300, 200, 1280, 150.0, 100.0, 0.25, 100.0, 2.0), None);
    assert_eq!(snapshot_rows(2048, 2048, 8192, 2048.0, 2048.0, 0.0, 2048.0, 1.0), Some(2048));
    assert_eq!(snapshot_rows(2048, 2048, 8193, 2048.0, 2048.0, 0.0, 2048.0, 1.0), None);
    assert_eq!(snapshot_rows(2049, 2048, 2049 * 4, 2049.0, 2048.0, 0.0, 2048.0, 1.0), None);
    assert_eq!(snapshot_rows(-1, 200, 1280, 150.0, 100.0, 0.0, 100.0, 2.0), None);
    assert_eq!(snapshot_rows(300, 0, 1280, 150.0, 100.0, 0.0, 100.0, 2.0), None);

    assert_eq!(bounded_text_len("é🎁!".as_bytes(), 6), 6);
    assert_eq!(bounded_text_len("é🎁!".as_bytes(), 5), 2);
    assert_eq!(bounded_text_len("é🎁!".as_bytes(), 1), 0);
    assert_eq!(bounded_text_len("é🎁!".as_bytes(), 0), 0);
    assert_eq!(bounded_text_len("é🎁!".as_bytes(), -5), 0);
}
