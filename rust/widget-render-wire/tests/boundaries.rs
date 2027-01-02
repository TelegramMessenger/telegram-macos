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

#[test]
fn admission_rate_budget_and_diag_boundaries() {
    let mut rate = InboundRate::default();
    for bad_now in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, -0.001, -1.0] {
        assert!(!rate.allows(1, bad_now));
    }
    for _ in 0..MAX_RATE_MESSAGES {
        assert!(rate.allows(1, 10.0));
    }
    assert!(!rate.allows(1, 10.0));
    assert!(!rate.allows(1, 10.999999));
    assert!(!rate.allows(1, 9.5));
    assert!(rate.allows(1, 11.0));
    assert!(!rate.allows(1, 10.999999));

    let mut byte_rate = InboundRate::default();
    assert!(byte_rate.allows(MAX_RATE_BYTES, 10.0));
    assert!(!byte_rate.allows(1, 10.0));
    assert!(byte_rate.allows(MAX_RATE_BYTES, 11.0));
    assert!(!byte_rate.allows(1, 11.5));
    assert!(!byte_rate.allows(MAX_RATE_BYTES + 1, 12.0));
    assert!(!byte_rate.allows(1, 12.5));
    assert!(byte_rate.allows(1, 13.0));

    let mut zero_rate = InboundRate::new(0, 0);
    assert!(!zero_rate.allows(0, 1.0));
    assert!(InboundRate::from_raw(-1, 10, 0.0, 0, 0).is_none());
    assert!(InboundRate::from_raw(10, -1, 0.0, 0, 0).is_none());
    assert!(InboundRate::from_raw(10, 10, f64::NAN, 0, 0).is_none());
    assert!(InboundRate::from_raw(10, 10, -1.0, 0, 0).is_none());

    let mut block_budget = MainBudgetState::default();
    for _ in 0..MAX_MAIN_BLOCKS {
        assert!(block_budget.take(0));
    }
    assert!(!block_budget.tripped());
    assert_eq!(block_budget.pending(), (MAX_MAIN_BLOCKS, 0));
    assert!(!block_budget.take(0));
    assert!(block_budget.tripped());
    assert!(block_budget.give(0));
    assert_eq!(block_budget.pending(), (MAX_MAIN_BLOCKS - 1, 0));
    assert!(!block_budget.take(0));

    let mut byte_budget = MainBudgetState::default();
    assert!(byte_budget.take(MAX_MAIN_BYTES));
    assert!(!byte_budget.tripped());
    assert!(!byte_budget.take(1));
    assert!(byte_budget.tripped());
    assert!(byte_budget.give(MAX_MAIN_BYTES));
    assert!(!byte_budget.give(1));
    assert_eq!(byte_budget.pending(), (0, 0));

    let mut over_byte_budget = MainBudgetState::default();
    assert!(!over_byte_budget.take(MAX_MAIN_BYTES + 1));
    assert!(over_byte_budget.tripped());
    assert!(!over_byte_budget.give(0));
    assert!(MainBudgetState::from_raw(-1, 0, 0).is_none());
    assert!(MainBudgetState::from_raw(0, -1, 0).is_none());
    assert!(MainBudgetState::from_raw((MAX_MAIN_BLOCKS + 1) as i64, 0, 0).is_none());
    assert!(MainBudgetState::from_raw(0, (MAX_MAIN_BYTES + 1) as i64, 0).is_none());
    assert!(MainBudgetState::from_raw(0, 0, 2).is_none());

    for kind in [b"event".as_slice(), b"resize", b"gesture", b"size"] {
        assert!(!allows_inbound_message(kind, false, 0));
        assert!(allows_inbound_message(kind, false, 1));
        assert!(allows_inbound_message(kind, false, MAX_EVENT_BYTES));
        assert!(!allows_inbound_message(kind, false, MAX_EVENT_BYTES + 1));
    }
    assert!(!allows_inbound_message(b"event", true, 0));
    assert!(allows_inbound_message(b"event", true, MAX_PLAIN_MESSAGE_BYTES));
    assert!(!allows_inbound_message(b"event", true, MAX_PLAIN_MESSAGE_BYTES + 1));
    assert!(!allows_inbound_message(b"other", false, 0));
    assert!(allows_inbound_message(b"other", false, MAX_PLAIN_MESSAGE_BYTES));
    assert!(!allows_inbound_message(b"other", false, MAX_PLAIN_MESSAGE_BYTES + 1));
    assert!(!allows_inbound_message(b"", false, 0));
    assert!(allows_inbound_message(b"", false, MAX_PLAIN_MESSAGE_BYTES));
    assert!(!allows_inbound_message(b"", false, MAX_PLAIN_MESSAGE_BYTES + 1));
    assert!(!allows_inbound_message(b"result", false, 0));
    assert!(allows_inbound_message(b"result", false, MAX_RESULT_MESSAGE_BYTES));
    assert!(!allows_inbound_message(b"result", false, MAX_RESULT_MESSAGE_BYTES + 1));

    assert_eq!(admitted_message_cost(0, 0, 0, 0), None);
    assert_eq!(admitted_message_cost(9, 0, 0, 10), None);
    assert_eq!(admitted_message_cost(10, 0, 0, 10), Some(40));
    assert_eq!(admitted_message_cost(10, 20, 3, 10), Some(20 * 4 + 3 * 64));
    assert_eq!(admitted_message_cost(16 << 20, 0, 0, 1), Some(MAX_MAIN_BYTES));
    assert_eq!(admitted_message_cost((16 << 20) + 1, 0, 0, 1), None);
    assert_eq!(admitted_message_cost(16 << 20, 0, 1, 1), None);
    assert_eq!(admitted_message_cost(1, 0, MAX_MAIN_BYTES / 64, 1), None);
    assert_eq!(admitted_message_cost(16, 0, (MAX_MAIN_BYTES / 64) - 1, 1), Some(MAX_MAIN_BYTES));
    assert_eq!(admitted_message_cost(17, 0, (MAX_MAIN_BYTES / 64) - 1, 1), None);
    assert_eq!(admitted_message_cost(usize::MAX, 0, 0, 1), None);
    assert_eq!(admitted_message_cost(1, 0, usize::MAX, 1), None);

    let mut diag = DiagGate::default();
    for bad_now in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, -1.0] {
        assert!(!diag.admit(bad_now));
    }
    for _ in 0..MAX_PENDING_DIAGS {
        assert!(diag.admit(10.0));
    }
    assert_eq!(diag.pending(), MAX_PENDING_DIAGS);
    assert!(!diag.admit(10.0));
    assert!(diag.finish());
    assert_eq!(diag.pending(), MAX_PENDING_DIAGS - 1);
    for _ in 0..(MAX_PENDING_DIAGS - 1) {
        assert!(diag.finish());
    }
    assert!(!diag.finish());

    let mut diag_rate = DiagGate::default();
    for _ in 0..MAX_DIAGS_PER_SECOND {
        assert!(diag_rate.admit(10.0));
        assert!(diag_rate.finish());
    }
    assert!(!diag_rate.admit(10.0));
    assert!(!diag_rate.admit(10.999999));
    assert!(!diag_rate.admit(9.5));
    assert!(diag_rate.admit(11.0));
    assert!(DiagGate::from_raw(0.0, 0, (MAX_PENDING_DIAGS + 1) as u64).is_none());

    let kind_exact = format!("{}{}", "a".repeat(MAX_DIAG_KIND_BYTES - 4), "🎁");
    assert_eq!(kind_exact.len(), MAX_DIAG_KIND_BYTES);
    assert_eq!(bounded_text_len(kind_exact.as_bytes(), MAX_DIAG_KIND_BYTES as i64), MAX_DIAG_KIND_BYTES);
    let kind_split = format!("{}{}", "a".repeat(MAX_DIAG_KIND_BYTES - 2), "🎁");
    assert_eq!(bounded_text_len(kind_split.as_bytes(), MAX_DIAG_KIND_BYTES as i64), MAX_DIAG_KIND_BYTES - 2);
    let ks = MAX_DIAG_KIND_BYTES - 3;
    assert_eq!(
        bounded_text_window(MAX_DIAG_KIND_BYTES as i64, ks as i64, &kind_split.as_bytes()[ks..=MAX_DIAG_KIND_BYTES]),
        Some(MAX_DIAG_KIND_BYTES - 2)
    );

    let detail_exact = format!("{}{}", "b".repeat(MAX_DIAG_DETAIL_BYTES - 4), "🎁");
    assert_eq!(detail_exact.len(), MAX_DIAG_DETAIL_BYTES);
    assert_eq!(bounded_text_len(detail_exact.as_bytes(), MAX_DIAG_DETAIL_BYTES as i64), MAX_DIAG_DETAIL_BYTES);
    let detail_split = format!("{}{}", "b".repeat(MAX_DIAG_DETAIL_BYTES - 2), "🎁");
    assert_eq!(bounded_text_len(detail_split.as_bytes(), MAX_DIAG_DETAIL_BYTES as i64), MAX_DIAG_DETAIL_BYTES - 2);
    let ds = MAX_DIAG_DETAIL_BYTES - 3;
    assert_eq!(
        bounded_text_window(
            MAX_DIAG_DETAIL_BYTES as i64,
            ds as i64,
            &detail_split.as_bytes()[ds..=MAX_DIAG_DETAIL_BYTES],
        ),
        Some(MAX_DIAG_DETAIL_BYTES - 2)
    );
    assert_eq!(bounded_text_window(10, 7, &[0x80, 0x80, 0x80, 0x80]), None);
    assert_eq!(bounded_text_window(10, 6, &[b'a'; 4]), None);
    assert_eq!(bounded_text_window(10, 7, &[b'a'; 3]), None);
}

#[test]
fn input_trust_boundaries() {
    use Verdict::*;
    let mut t = InputTrust::default();
    assert_eq!(t.admit(Some("event"), Some("pointerdown"), true, 10.0), Drop);
    assert_eq!(t.admit(Some("event"), Some("pointerdown"), false, 10.0), Drop);
    assert_eq!(t.admit(Some("gesture"), None, false, 10.0), Drop);
    assert_eq!(t.admit(Some("event"), Some("contextmenu"), true, 10.0), Drop);
    assert_eq!(t.admit(Some("event"), Some("keydown"), true, 10.0), Drop);
    assert_eq!(t.admit(Some("event"), Some("load"), false, 10.0), Deliver);
    assert_eq!(t.admit(Some("size"), None, false, 10.0), Deliver);
    assert!(!t.allows_menu(10.0));

    for bad in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, -0.001, -1.0] {
        t.receive(Kind::Down, bad);
        t.keys(bad);
        t.grant_menu(bad);
        assert!(!t.allows_menu(bad));
        assert!(!t.allows_menu(10.0));
        assert_eq!(t.admit(Some("event"), Some("keydown"), true, bad), Drop);
        assert_eq!(t.admit(Some("event"), Some("pointerdown"), true, bad), Drop);
        assert_eq!(t.admit(Some("event"), Some("contextmenu"), true, bad), Drop);
        assert_eq!(t.admit(Some("gesture"), None, false, bad), Drop);
    }

    t.receive(Kind::Down, 10.0);
    assert!(t.allows_menu(10.0));
    assert!(t.allows_menu(11.0));
    assert!(!t.allows_menu(11.0001));
    assert!(!t.allows_menu(9.9999));
    assert!(!t.allows_menu(f64::NAN));

    assert_eq!(t.admit(Some("gesture"), None, false, 9.9999), Drop);
    assert_eq!(t.admit(Some("gesture"), None, false, 11.0001), Drop);
    assert_eq!(t.admit(Some("gesture"), None, false, 11.0), Deliver);
    assert_eq!(t.admit(Some("gesture"), None, false, 11.0), Drop);

    for step in ["pointerdown", "mousedown", "pointerup", "mouseup", "click", "dblclick"] {
        assert_eq!(t.admit(Some("event"), Some(step), true, 11.0), Deliver, "{step}");
        if step == "pointerdown" {
            assert_eq!(t.admit(Some("event"), Some(step), true, 11.0), Drop);
        } else {
            assert_eq!(t.admit(Some("event"), Some(step), true, 11.0), DeliverUntrusted, "{step} replay");
        }
    }

    let mut no_click = InputTrust::default();
    no_click.receive(Kind::Down, 10.0);
    assert_eq!(no_click.admit(Some("event"), Some("pointerdown"), true, 10.0), Deliver);
    assert_eq!(no_click.admit(Some("gesture"), None, false, 10.0), Drop);
    assert_eq!(no_click.admit(Some("event"), Some("dblclick"), true, 10.0), DeliverUntrusted);
    assert_eq!(no_click.admit(Some("event"), Some("click"), true, 10.0), Deliver);
    assert_eq!(no_click.admit(Some("event"), Some("dblclick"), true, 10.0), Deliver);

    let mut exp = InputTrust::default();
    exp.receive(Kind::Down, 10.0);
    assert_eq!(exp.admit(Some("event"), Some("pointerdown"), true, 11.0001), Drop);
    assert_eq!(exp.admit(Some("event"), Some("keydown"), true, 11.0), Deliver);
    assert_eq!(exp.admit(Some("event"), Some("keydown"), true, 11.0001), Drop);
    assert_eq!(exp.admit(Some("event"), Some("keydown"), true, 9.9999), Drop);
    assert_eq!(exp.admit(Some("event"), Some("keydown"), true, f64::NAN), Drop);

    exp.receive(Kind::Down, 5.0);
    assert!(!exp.allows_menu(5.5));
    exp.keys(5.0);
    assert!(!exp.allows_menu(5.5));

    let mut menu = InputTrust::default();
    menu.grant_menu(10.0);
    assert_eq!(menu.admit(Some("event"), Some("contextmenu"), true, 9.9999), Drop);
    assert_eq!(menu.admit(Some("event"), Some("contextmenu"), true, 11.0001), Drop);
    assert_eq!(menu.admit(Some("event"), Some("contextmenu"), true, 11.0), Deliver);
    assert_eq!(menu.admit(Some("event"), Some("contextmenu"), true, 11.0), Drop);
    menu.grant_menu(10.0);
    menu.revoke_menu();
    assert_eq!(menu.admit(Some("event"), Some("contextmenu"), true, 10.0), Drop);

    assert!(InputTrust::from_raw(f64::NAN, 0.0, 0.0, f64::NEG_INFINITY, 0, 0xFF, 0).is_none());
    assert!(InputTrust::from_raw(-1.0, 0.0, 0.0, f64::NEG_INFINITY, 0, 0xFF, 0).is_none());
    assert!(InputTrust::from_raw(0.0, 0.0, 0.0, 0.0, 0, 0xFF, 0).is_none());
    assert!(InputTrust::from_raw(0.0, 0.0, 0.0, 0.0, 2, 0xFF, 0).is_none());
    assert!(InputTrust::from_raw(0.0, 0.0, 0.0, 0.0, 1, 6, 0).is_none());
    assert!(InputTrust::from_raw(0.0, 0.0, 0.0, 0.0, 1, 0xFF, 2).is_none());
    let valid_raw = InputTrust::from_raw(10.0, 10.0, f64::NEG_INFINITY, 10.0, 1, 5, 1).unwrap();
    assert_eq!(valid_raw.to_raw(), (10.0, 10.0, f64::NEG_INFINITY, 10.0, 1, 5, 1));
}

#[test]
fn menu_surface_state_and_resize_boundaries() {
    let rect = Rect { x: 0.0, y: 0.0, width: 10.0, height: 10.0 };
    let opt = Item { kind: ItemKind::Option, title: "A", enabled: true, selected: false };
    assert!(Menu::presentation(&[], rect, 100.0, 100.0, true).is_none());
    assert!(Menu::presentation(&[opt.clone()], rect, 100.0, 100.0, true).is_some());
    assert!(Menu::presentation(&vec![opt.clone(); MAX_MENU_ITEMS], rect, 100.0, 100.0, true).is_some());
    assert!(Menu::presentation(&vec![opt.clone(); MAX_MENU_ITEMS + 1], rect, 100.0, 100.0, true).is_none());
    assert!(Menu::bounded(&[opt.clone()], rect, f64::INFINITY, 100.0, unicode_category).is_none());
    assert!(Menu::bounded(&[opt.clone()], rect, 100.0, f64::NAN, unicode_category).is_none());
    assert!(Menu::bounded(&[opt.clone()], rect, 0.0, 100.0, unicode_category).is_none());

    let (menu_top, anchor_top) =
        Menu::presentation(&[opt.clone()], Rect { x: -5.0, y: 3.25, width: 99.0, height: 5.5 }, 25.0, 20.0, true)
            .unwrap();
    assert_eq!(menu_top.rect, Rect { x: 0.0, y: 3.25, width: 25.0, height: 5.5 });
    assert_eq!(anchor_top, Rect { x: 0.0, y: 3.25, width: 25.0, height: 5.5 });
    let (menu_bot, anchor_bot) =
        Menu::presentation(&[opt.clone()], Rect { x: -5.0, y: 3.25, width: 99.0, height: 5.5 }, 25.0, 20.0, false)
            .unwrap();
    assert_eq!(menu_bot, menu_top);
    assert_eq!(anchor_bot, Rect { x: 0.0, y: 11.25, width: 25.0, height: 5.5 });

    assert_eq!(clean_menu_title(&"a".repeat(256)).encode_utf16().count(), 256);
    assert_eq!(clean_menu_title(&"a".repeat(257)).encode_utf16().count(), 256);
    let exact_emoji = format!("{}😀", "a".repeat(254));
    assert_eq!(clean_menu_title(&exact_emoji), exact_emoji);
    assert_eq!(clean_menu_title(&exact_emoji).encode_utf16().count(), 256);
    let split_emoji = format!("{}😀!", "a".repeat(255));
    assert_eq!(clean_menu_title(&split_emoji), "a".repeat(255));
    assert_eq!(clean_menu_title(&split_emoji).encode_utf16().count(), 255);
    let dirty = "X\0\x07\x1F\x7F\u{0085}\u{009F}\u{00AD}\u{200B}\u{200D}\u{202E}\u{FEFF}\u{E0020}\u{2028}\u{2029}\u{E000}\u{F8FF}\u{F0000}\u{10FFFD}\u{0378}\u{10FFFE}\u{10FFFF}Y";
    assert_eq!(clean_menu_title(dirty), "XY");
    assert_eq!(unicode_category('\u{0007}'), Category::Control);
    assert_eq!(unicode_category('\u{202E}'), Category::Format);
    assert_eq!(unicode_category('\u{2028}'), Category::LineSeparator);
    assert_eq!(unicode_category('\u{2029}'), Category::ParagraphSeparator);
    assert_eq!(unicode_category('\u{E000}'), Category::PrivateUse);
    assert_eq!(unicode_category('\u{0378}'), Category::Unassigned);
    assert_eq!(unicode_category('😀'), Category::Other);

    let choice_menu = Menu::presentation(
        &[
            Item { kind: ItemKind::Header, title: "H", enabled: true, selected: false },
            Item { kind: ItemKind::Separator, title: "", enabled: true, selected: false },
            Item { kind: ItemKind::Option, title: "Off", enabled: false, selected: false },
            Item { kind: ItemKind::Option, title: "On", enabled: true, selected: false },
        ],
        rect,
        100.0,
        100.0,
        true,
    )
    .unwrap()
    .0;
    for bad in [-1, 0, 1, 2, 4] {
        assert!(!choice_menu.accepts(bad), "{bad}");
    }
    assert!(choice_menu.accepts(3));
    assert!(!menu_accepts(0, &[]));
    assert!(menu_accepts(0, &vec![1u8; MAX_MENU_ITEMS]));
    assert!(!menu_accepts(0, &vec![1u8; MAX_MENU_ITEMS + 1]));
    assert!(!menu_accepts(0, &[6]));

    let tokens: Vec<String> = (1..=9).map(|i| i.to_string()).collect();
    let nine: Vec<Surface<'_>> =
        tokens.iter().map(|tok| Surface { token: tok, rect, active: true }).collect();
    assert_eq!(surfaces(&nine, 100.0, 100.0).len(), MAX_SURFACES);
    assert!(surfaces(&[Surface { token: "", rect, active: true }], 100.0, 100.0).is_empty());
    assert_eq!(surfaces(&[Surface { token: "1", rect, active: true }], 100.0, 100.0).len(), 1);
    assert_eq!(surfaces(&[Surface { token: "123456789012", rect, active: true }], 100.0, 100.0).len(), 1);
    assert!(surfaces(&[Surface { token: "1234567890123", rect, active: true }], 100.0, 100.0).is_empty());
    assert!(surfaces(&[Surface { token: "12a", rect, active: true }], 100.0, 100.0).is_empty());
    assert!(surfaces(&[Surface { token: "١", rect, active: true }], 100.0, 100.0).is_empty());
    assert_eq!(
        surfaces(
            &[
                Surface { token: "01", rect, active: true },
                Surface { token: "1", rect, active: true },
                Surface { token: "01", rect, active: true },
            ],
            100.0,
            100.0,
        )
        .len(),
        2
    );
    assert_eq!(
        surfaces(&[Surface { token: "1", rect: Rect { x: 0.0, y: 0.0, width: 101.0, height: 101.0 }, active: true }], 100.0, 100.0).len(),
        1
    );
    assert!(surfaces(&[Surface { token: "1", rect: Rect { x: 0.0, y: 0.0, width: 102.0, height: 10.0 }, active: true }], 100.0, 100.0).is_empty());
    assert!(surfaces(&[Surface { token: "1", rect: Rect { x: 0.0, y: 0.0, width: 10.0, height: 102.0 }, active: true }], 100.0, 100.0).is_empty());
    assert_eq!(
        surfaces(&[Surface { token: "1", rect: Rect { x: 99.0, y: 99.0, width: 10.0, height: 10.0 }, active: true }], 100.0, 100.0).len(),
        1
    );
    assert!(surfaces(&[Surface { token: "1", rect: Rect { x: 99.01, y: 0.0, width: 10.0, height: 10.0 }, active: true }], 100.0, 100.0).is_empty());
    assert!(surfaces(&[Surface { token: "1", rect, active: true }], f64::INFINITY, 100.0).is_empty());
    assert!(surfaces(&[Surface { token: "1", rect, active: true }], 0.5, 100.0).is_empty());

    let h257 = vec![rect; MAX_REGIONS + 1];
    let v257 = vec![rect; MAX_REGIONS + 1];
    let diff = Resize {
        old: 16384.5,
        new: 100.0,
        top: 20000.0,
        bottom: 16384.5,
        from: Some(16384.5),
        to: Some(-1.0),
        keeps_bottom: false,
    };
    let state = State {
        has_selection: true,
        text: None,
        resize: Some(diff),
        horizontal: &h257,
        vertical: &v257,
    }
    .bounded();
    assert_eq!(state.horizontal.len(), MAX_REGIONS);
    assert_eq!(state.vertical.len(), MAX_REGIONS);
    assert_eq!(
        state.resize,
        Some(Resize {
            old: MAX_RESIZE_DIMENSION,
            new: 100.0,
            top: MAX_RESIZE_DIMENSION,
            bottom: MAX_RESIZE_DIMENSION,
            from: Some(MAX_RESIZE_DIMENSION),
            to: Some(0.0),
            keeps_bottom: false,
        })
    );
    let small_diff = Resize {
        old: 120.0,
        new: 80.0,
        top: 121.0,
        bottom: 121.0,
        from: None,
        to: Some(f64::NAN),
        keeps_bottom: true,
    }
    .bounded();
    assert_eq!(small_diff.top, 120.0);
    assert_eq!(small_diff.bottom, 120.0);
    assert_eq!(small_diff.to, Some(0.0));
}

#[test]
fn startup_gate_and_stage_layout_boundaries() {
    let mut gate = StartupGate::default();
    assert!(gate.waits_for_content());
    gate.receive(0, Some("ops"));
    assert!(gate.waits_for_content());
    gate.receive(MAX_STARTUP_MESSAGE_BYTES + 1, Some("ops"));
    assert!(gate.waits_for_content());
    gate.receive(MAX_STARTUP_MESSAGE_BYTES + 1, Some("query"));
    assert!(gate.waits_for_content());
    gate.receive(MAX_STARTUP_MESSAGE_BYTES, Some("beginTask"));
    gate.receive(1, Some("beginTask"));
    gate.receive(1, Some("ops"));
    gate.receive(1, Some("endTask"));
    assert!(gate.waits_for_content());
    gate.receive(1, Some("endTask"));
    assert!(!gate.waits_for_content());

    gate.reset();
    assert!(gate.waits_for_content());
    gate.receive(1, Some("endTask"));
    assert_eq!(gate.to_raw(), (1, 0, 0));
    let mut saturated = StartupGate::from_raw(1, 0, u64::MAX).unwrap();
    saturated.receive(1, Some("beginTask"));
    assert_eq!(saturated.to_raw(), (1, 0, u64::MAX));
    saturated.receive(1, Some("query"));
    assert!(!saturated.waits_for_content());
    assert!(StartupGate::from_raw(2, 0, 0).is_none());
    assert!(StartupGate::from_raw(1, 2, 0).is_none());

    for bad in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, -10.0, 0.0, 1.0, STAGE_STEP] {
        assert_eq!(stage_canvas_height(bad), STAGE_STEP);
    }
    assert_eq!(stage_canvas_height(STAGE_STEP.next_up()), STAGE_STEP * 2.0);
    assert_eq!(stage_canvas_height(MAX_HEIGHT), MAX_HEIGHT);
    assert_eq!(stage_canvas_height(MAX_HEIGHT.next_up()), MAX_HEIGHT);

    let clamped = StageLayout::new(f64::NAN, f64::INFINITY, 0.0, f64::NAN, f64::NEG_INFINITY);
    assert_eq!(clamped.width, 1.0);
    assert_eq!(clamped.height, 1.0);
    assert_eq!(clamped.scale, 1.0);
    assert_eq!(clamped.canvas_height, STAGE_STEP);
    assert_eq!(clamped.top, 0.0);

    let max_clamped = StageLayout::new(MAX_WIDTH + 1.0, MAX_HEIGHT + 1.0, 5.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN);
    assert_eq!(max_clamped.width, MAX_WIDTH);
    assert_eq!(max_clamped.height, MAX_HEIGHT);
    assert_eq!(max_clamped.scale, 4.0);
    assert!(max_clamped.is_windowed(WINDOW_THRESHOLD));

    let edge = StageLayout::new(320.0, WINDOW_THRESHOLD, 2.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN);
    assert!(!edge.is_windowed(WINDOW_THRESHOLD));
    let over_edge = StageLayout::new(320.0, WINDOW_THRESHOLD.next_up(), 2.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN);
    assert!(over_edge.is_windowed(WINDOW_THRESHOLD));

    let mut tall = StageLayout::new(320.0, 3000.0, 2.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN);
    assert_eq!(tall.canvas_height, 2560.0);
    assert!(tall.set_viewport(100.0, 600.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN));
    assert_eq!(tall.canvas_height, 1664.0);
    assert_eq!(tall.top, 0.0);
    assert!(!tall.set_viewport(100.5, 600.5, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN));
    assert!(!tall.set_viewport(2400.0, 600.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN));
    assert_eq!(tall.top, 1336.0);
    assert!(tall.resize(320.0, 3000.0, 3.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN));
    assert!(!tall.resize(MAX_WIDTH.next_up(), 100.0, 2.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN));
    assert!(!tall.resize(320.0, MAX_HEIGHT.next_up(), 2.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN));
    assert!(!tall.resize(320.0, 100.0, 4.0_f64.next_up(), WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN));
    assert!(!tall.set_viewport(-MAX_HEIGHT, 100.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN));
    assert!(!tall.set_viewport(0.0, 0.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN));
    assert!(!tall.set_viewport(0.0, MAX_HEIGHT.next_up(), WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN));

    assert!(StageLayout::from_raw(0.5, 100.0, 100.0, 128.0, 1.0, 0.0, 0.0, 0.0, 0).is_none());
    assert!(StageLayout::from_raw(100.0, 100.0, 100.0, 127.0, 1.0, 0.0, 0.0, 0.0, 0).is_none());
    assert!(StageLayout::from_raw(100.0, 100.0, 100.0, 128.0, 1.0, 0.0, 1.0, 0.0, 0).is_none());
    assert!(StageLayout::from_raw(100.0, 100.0, 100.0, 128.0, 1.0, 0.0, 0.0, 0.5, 1).is_none());
    assert!(StageLayout::from_raw(100.0, 100.0, 100.0, 128.0, 1.0, 0.0, 0.0, 0.0, 2).is_none());
    let (raw_f, raw_has) = tall.to_raw();
    assert_eq!(
        StageLayout::from_raw(
            raw_f[0], raw_f[1], raw_f[2], raw_f[3], raw_f[4], raw_f[5], raw_f[6], raw_f[7], raw_has
        ),
        Some(tall)
    );
}

#[test]
fn surface_descriptor_budget_color_held_sizes_and_dispatch_boundaries() {
    assert!(acceptable_surface_descriptor(BGRA_PIXEL_FORMAT, 4, 0, 4096, 16384, 16384, MAX_BYTES));
    assert!(!acceptable_surface_descriptor(BGRA_PIXEL_FORMAT + 1, 4, 0, 32, 32, 128, 4096));
    assert!(!acceptable_surface_descriptor(0, 4, 0, 32, 32, 128, 4096));
    assert!(!acceptable_surface_descriptor(BGRA_PIXEL_FORMAT, 3, 0, 32, 32, 128, 4096));
    assert!(!acceptable_surface_descriptor(BGRA_PIXEL_FORMAT, 5, 0, 32, 32, 128, 4096));
    assert!(!acceptable_surface_descriptor(BGRA_PIXEL_FORMAT, 4, 1, 32, 32, 128, 4096));

    let mut sb = SurfaceBudgetState::new();
    assert!(!sb.take(0));
    assert!(!sb.take(MAX_BYTES + 1));
    assert!(sb.take(MAX_BYTES));
    assert!(sb.take(MAX_BYTES));
    assert_eq!(sb.retained(), MAX_RETAINED_BYTES);
    assert!(!sb.take(1));
    assert!(!sb.give(0));
    assert!(!sb.give(MAX_RETAINED_BYTES + 1));
    assert_eq!(sb.retained(), MAX_RETAINED_BYTES);
    assert!(sb.give(1));
    assert!(sb.take(1));
    assert!(sb.give(MAX_RETAINED_BYTES));
    assert_eq!(sb.retained(), 0);
    assert!(!sb.give(1));

    assert!(valid_color_matrix(&[4.0, -4.0, 0.0, 1.0, -1.0, 0.5, -0.5, 4.0, -4.0]));
    assert!(!valid_color_matrix(&[1.0; 8]));
    assert!(!valid_color_matrix(&[1.0; 10]));
    for bad in [4.0_f64.next_up(), (-4.0_f64).next_down(), f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
        assert!(!valid_color_matrix(&[1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, bad]));
    }

    assert!(valid_selection_color(&[0.0, 0.5, 1.0, 1.0]));
    assert!(!valid_selection_color(&[0.0; 3]));
    assert!(!valid_selection_color(&[0.0; 5]));
    for bad in [(-0.0_f64).next_down(), 1.0_f64.next_up(), f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
        assert!(!valid_selection_color(&[0.0, 0.0, 0.0, bad]));
    }

    let mut held = HeldSizesWindow::default();
    assert!(held.is_empty());
    assert_eq!(held.release_sizes(i64::MAX), 0);
    for _ in 0..MAX_HELD_SIZES {
        assert_eq!(held.hold_size(), Some(false));
    }
    assert_eq!(held.len(), MAX_HELD_SIZES);
    assert_eq!(held.hold_size(), Some(true));
    assert_eq!(held.hold_size(), Some(true));
    assert_eq!(held.release_sizes(2), 0);
    assert_eq!(held.release_sizes(3), 1);
    assert_eq!(held.release_sizes(i64::MAX), MAX_HELD_SIZES - 1);
    assert!(held.is_empty());
    let mut overflow = HeldSizesWindow::from_raw(i64::MAX, 0).unwrap();
    assert_eq!(overflow.hold_size(), None);
    assert!(HeldSizesWindow::from_raw(-1, 0).is_none());
    assert!(HeldSizesWindow::from_raw(10, -1).is_none());
    assert!(HeldSizesWindow::from_raw(100, (MAX_HELD_SIZES + 1) as i64).is_none());
    assert!(HeldSizesWindow::from_raw(5, 6).is_none());

    for bad in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
        assert_eq!(plan_input_dispatch(Kind::Down, bad, 0.0, 1, 0, 0.0, 0.0, 0, 0), None);
        assert_eq!(plan_input_dispatch(Kind::Down, 0.0, bad, 1, 0, 0.0, 0.0, 0, 0), None);
        assert_eq!(plan_input_dispatch(Kind::Scroll, 0.0, 0.0, 0, 0, bad, 0.0, 0, 0), None);
        assert_eq!(plan_input_dispatch(Kind::Scroll, 0.0, 0.0, 0, 0, 0.0, bad, 0, 0), None);
    }
    let down = plan_input_dispatch(Kind::Down, 10.0, 20.0, i64::MAX, u64::MAX, 0.0, 0.0, 0, 0).unwrap();
    assert_eq!(down.click_count, MAX_CLICK_COUNT);
    assert_eq!(down.modifiers, KEYBOARD_MODIFIER_MASK);
    assert!(down.reports_state);
    let neg_clicks = plan_input_dispatch(Kind::Up, 10.0, 20.0, -4, (1 << 20) | (1 << 23) | 1, 0.0, 0.0, 0, 0).unwrap();
    assert_eq!(neg_clicks.click_count, 0);
    assert_eq!(neg_clicks.modifiers, 1 << 20);
    assert!(neg_clicks.reports_state);
    let scroll = plan_input_dispatch(Kind::Scroll, 10.0, 20.0, 0, 0, -2.5, 40.25, 4, u64::MAX).unwrap();
    assert!(!scroll.reports_state);
    assert_eq!(scroll.phase, 4);
    assert_eq!(scroll.momentum_phase, 255);
    for kind in [Kind::Drag, Kind::Move, Kind::Exit] {
        assert!(!plan_input_dispatch(kind, 0.0, 0.0, 1, 0, 0.0, 0.0, 0, 0).unwrap().reports_state);
    }
}

