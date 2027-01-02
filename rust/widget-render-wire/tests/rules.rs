use telegram_widget_render_wire::*;

#[test]
fn input_dispatch_bounds_clicks_modifiers_scroll_phases_and_rejects_non_finite() {
    for (sent, expected) in [(-4, 0), (0, 0), (1, 1), (3, 3), (4, 3), (i64::MAX, 3)] {
        let plan = plan_input_dispatch(Kind::Down, 10.0, 20.0, sent, 0, 0.0, 0.0, 0, 0).unwrap();
        assert_eq!(plan.click_count, expected, "{sent}");
        assert!(plan.reports_state);
    }

    let all_mods = plan_input_dispatch(Kind::Move, 10.0, 20.0, 1, u64::MAX, 0.0, 0.0, 0, 0).unwrap();
    assert_eq!(all_mods.modifiers, KEYBOARD_MODIFIER_MASK);
    assert!(!all_mods.reports_state);

    let command_mod =
        plan_input_dispatch(Kind::Move, 10.0, 20.0, 1, (1 << 20) | (1 << 23) | 1, 0.0, 0.0, 0, 0).unwrap();
    assert_eq!(command_mod.modifiers, 1 << 20);

    let scroll = plan_input_dispatch(Kind::Scroll, 10.0, 20.0, 0, 0, -2.5, 40.25, 4, u64::MAX).unwrap();
    assert!(!scroll.reports_state);
    assert_eq!([scroll.phase, scroll.momentum_phase], [4, 255]);

    for (dx, dy) in [(f64::NAN, 0.0), (0.0, f64::NAN), (f64::INFINITY, 0.0), (0.0, f64::NEG_INFINITY)] {
        assert_eq!(plan_input_dispatch(Kind::Scroll, 0.0, 0.0, 0, 0, dx, dy, 0, 0), None);
    }
}

#[test]
fn requests_and_pages_round_trip_and_reject_truncation_and_wrong_request() {
    let down = Input {
        kind: Kind::Down,
        precise: false,
        x: 12.5,
        y: 34.25,
        clicks: 2,
        modifiers: 1 << 20,
        dx: 0.0,
        dy: 0.0,
        phase: 0,
        momentum: 0,
    };
    let scroll = Input {
        kind: Kind::Scroll,
        precise: true,
        x: 50.0,
        y: 80.0,
        clicks: 0,
        modifiers: 1 << 17,
        dx: -4.5,
        dy: 18.25,
        phase: 2,
        momentum: 4,
    };
    let requests = [
        Request::Decode { payload: &[1, 2, 3], gzip_only: false },
        Request::Decode { payload: &[1, 2, 3], gzip_only: true },
        Request::Input(down),
        Request::Input(scroll),
    ];
    for request in requests {
        let (op, body) = request.encode().unwrap();
        assert_eq!(Request::decode(op, &body), Ok(request));
        for count in 0..body.len() {
            assert_eq!(Request::decode(op, &body[..count]), Err(InvalidMessage));
        }
        let mut extra = body.clone();
        extra.push(0);
        assert_eq!(Request::decode(op, &extra), Err(InvalidMessage));
        if matches!(request, Request::Input(_)) {
            for kind in [0u8, 7, 255] {
                let mut mutated = body.clone();
                mutated[0] = kind;
                assert_eq!(Request::decode(op, &mutated), Err(InvalidMessage));
            }
        }
    }
    assert_eq!(Request::Decode { payload: &[], gzip_only: false }.encode(), Err(InvalidMessage));
    let too_large = vec![0u8; PAYLOAD + 1];
    assert_eq!(Request::Decode { payload: &too_large, gzip_only: false }.encode(), Err(InvalidMessage));

    let decode_req = Request::Decode { payload: &[1], gzip_only: false };
    let page = encode_page("<div>ok</div>").unwrap();
    assert_eq!(decode_req.reply(&page), Ok("<div>ok</div>"));
    for count in 0..page.len() {
        assert_eq!(decode_req.reply(&page[..count]), Err(InvalidMessage));
    }
    let mut extra_page = page.clone();
    extra_page.push(0);
    assert_eq!(decode_req.reply(&extra_page), Err(InvalidMessage));
    assert_eq!(decode_req.reply(&[0, 0, 0, 0]), Err(InvalidMessage));
    let move_req = Request::Input(Input {
        kind: Kind::Move,
        precise: false,
        x: 1.0,
        y: 2.0,
        clicks: 0,
        modifiers: 0,
        dx: 0.0,
        dy: 0.0,
        phase: 0,
        momentum: 0,
    });
    assert_eq!(move_req.reply(&page), Err(InvalidMessage));
    assert_eq!(encode_page(""), Err(InvalidMessage));
    assert_eq!(encode_page(&"x".repeat(PAYLOAD + 1)), Err(InvalidMessage));
}

#[test]
fn stage_windowing_input_bounds_and_startup_gate_sequences() {
    let mut tall = StageLayout::new(320.0, 3000.0, 2.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN);
    assert!(tall.is_windowed(WINDOW_THRESHOLD));
    assert_eq!(tall.canvas_width, 320.0);
    assert_eq!(tall.canvas_height, 2560.0);
    assert_eq!(tall.top, 0.0);
    assert!(tall.set_viewport(100.0, 600.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN));
    assert_eq!(tall.canvas_height, 1664.0);
    assert_eq!(tall.top, 0.0);
    assert!(!tall.set_viewport(120.0, 600.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN));
    assert_eq!(tall.top, 0.0);
    assert!(!tall.set_viewport(2400.0, 600.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN));
    assert!(tall.top > 0.0);
    assert!(tall.resize(320.0, 3000.0, 3.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN));
    assert_eq!(pixel_size(tall.canvas_width, tall.canvas_height, tall.scale).map(|(w, _)| w), Some(960));
    assert!(!tall.resize(f64::NAN, 100.0, 2.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN));
    assert!(!tall.resize(5000.0, 100.0, 2.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN));
    assert!(!tall.resize(300.0, 100.0, 5.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN));
    assert!(!tall.set_viewport(0.0, 0.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN));

    let base_input = Input {
        kind: Kind::Move,
        precise: false,
        x: 0.0,
        y: 0.0,
        clicks: 0,
        modifiers: 0,
        dx: 0.0,
        dy: 0.0,
        phase: 0,
        momentum: 0,
    };
    assert_eq!(Request::Input(Input { x: f64::NAN, ..base_input }).encode(), Err(InvalidMessage));
    assert_eq!(
        Request::Input(Input { kind: Kind::Scroll, dx: f64::INFINITY, ..base_input }).encode(),
        Err(InvalidMessage)
    );
    assert_eq!(
        Request::Input(Input { kind: Kind::Down, clicks: -1, ..base_input }).encode(),
        Err(InvalidMessage)
    );

    let mut gate = StartupGate::default();
    assert!(gate.waits_for_content());
    gate.receive(31, Some("theme"));
    gate.receive(20, Some("beginTask"));
    gate.receive(20, Some("beginTask"));
    gate.receive(34, Some("ops"));
    gate.receive(18, Some("endTask"));
    assert!(gate.waits_for_content());
    gate.receive(18, Some("endTask"));
    assert!(!gate.waits_for_content());

    gate.reset();
    assert!(gate.waits_for_content());
    gate.receive(20, Some("beginTask"));
    gate.receive(24, Some("query"));
    assert!(!gate.waits_for_content());
}

#[test]
fn client_frames_accept_only_in_order_on_registered_slots() {
    let mut frames = ClientFrames::default();
    assert!(!accepts_slot(-1));
    assert!(!frames.register(usize::MAX, 64, 64, 256, 16384));
    assert!(!frames.register(0, 64, 64, 256, 16383));
    assert!(frames.register(0, 64, 64, 256, 16384));
    assert!(frames.accept(1, 1, 64.0, 64.0, 0.0, 0).is_none());
    assert!(frames.accept(0, 0, 64.0, 64.0, 0.0, 0).is_none());
    assert!(frames.accept(1, 0, 64.0, 64.0, 0.0, -1).is_none());
    assert!(frames.accept(2, 0, 64.0, 64.0, 0.0, 0).is_some());
    assert!(frames.accept(2, 0, 64.0, 64.0, 0.0, 0).is_none());
    assert!(frames.accept(1, 0, 64.0, 64.0, 0.0, 0).is_none());
    frames.reset();
    assert!(frames.accept(3, 0, 64.0, 64.0, 0.0, 0).is_none());
    assert!(frames.register(0, 64, 64, 256, 16384));
    assert!(frames.accept(2, 0, 64.0, 64.0, 0.0, 0).is_none());
    assert!(frames.accept(3, 0, 64.0, 64.0, 0.0, 1).is_some());
}

#[test]
fn input_trust_press_order_expiry_hover_keys_and_menu_grants() {
    use Verdict::*;

    let event = |trust: &mut InputTrust, name: &str, trusted: bool, now: f64| {
        trust.admit(Some("event"), Some(name), trusted, now)
    };
    let gesture = |trust: &mut InputTrust, now: f64| trust.admit(Some("gesture"), None, false, now);

    let mut fresh = InputTrust::default();
    assert_eq!(event(&mut fresh, "pointerdown", true, 10.0), Drop);
    assert_eq!(event(&mut fresh, "click", true, 10.0), DeliverUntrusted);
    assert_eq!(event(&mut fresh, "keydown", true, 10.0), Drop);
    assert_eq!(event(&mut fresh, "contextmenu", true, 10.0), Drop);
    assert_eq!(gesture(&mut fresh, 10.0), Drop);
    assert!(!fresh.allows_menu(10.0));
    assert_eq!(event(&mut fresh, "load", false, 10.0), Deliver);
    assert_eq!(fresh.admit(Some("size"), None, false, 10.0), Deliver);

    let mut press = InputTrust::default();
    press.receive(Kind::Down, 10.0);
    assert_eq!(gesture(&mut press, 10.0), Deliver);
    assert_eq!(gesture(&mut press, 10.0), Drop);
    for kind in ["pointerdown", "mousedown", "pointerup", "mouseup", "click", "dblclick"] {
        assert_eq!(event(&mut press, kind, true, 10.0), Deliver, "{kind}");
    }
    assert_eq!(event(&mut press, "click", true, 10.0), DeliverUntrusted);
    assert_eq!(event(&mut press, "pointerdown", true, 10.0), Drop);
    assert_eq!(event(&mut press, "pointerdown", false, 10.0), Drop);
    press.receive(Kind::Up, 10.0);
    assert_eq!(event(&mut press, "pointerdown", true, 10.0), Drop);
    press.receive(Kind::Down, 10.0);
    assert_eq!(event(&mut press, "pointerdown", true, 10.0), Deliver);
    assert_eq!(gesture(&mut press, 10.0), Drop);

    let mut dbl = InputTrust::default();
    dbl.receive(Kind::Down, 10.0);
    assert_eq!(event(&mut dbl, "mouseup", true, 10.0), Deliver);
    assert_eq!(event(&mut dbl, "dblclick", true, 10.0), DeliverUntrusted);
    assert_eq!(event(&mut dbl, "click", true, 10.0), Deliver);
    assert_eq!(event(&mut dbl, "dblclick", true, 10.0), Deliver);

    let mut held = InputTrust::default();
    held.receive(Kind::Down, 10.0);
    assert_eq!(event(&mut held, "pointerdown", true, 11.0), Deliver);
    assert_eq!(event(&mut held, "mousedown", true, 11.1), DeliverUntrusted);
    held.receive(Kind::Drag, 13.0);
    assert_eq!(event(&mut held, "mousedown", true, 13.5), Deliver);
    assert!(held.allows_menu(14.0));
    assert!(!held.allows_menu(14.1));

    for kind in [Kind::Move, Kind::Scroll, Kind::Exit] {
        let mut hover = InputTrust::default();
        hover.receive(kind, 10.0);
        assert_eq!(event(&mut hover, "pointermove", true, 11.0), DeliverUntrusted);
        assert_eq!(event(&mut hover, "pointermove", true, 11.1), Drop);
        assert_eq!(event(&mut hover, "pointerdown", true, 10.0), Drop);
        assert_eq!(gesture(&mut hover, 10.0), Drop);
        assert!(!hover.allows_menu(10.0));
    }

    let mut keys = InputTrust::default();
    keys.keys(10.0);
    assert_eq!(event(&mut keys, "keydown", true, 10.0), Deliver);
    assert_eq!(event(&mut keys, "click", true, 10.0), DeliverUntrusted);
    assert_eq!(event(&mut keys, "pointerdown", true, 10.0), Drop);

    let mut menu = InputTrust::default();
    menu.grant_menu(10.0);
    assert_eq!(event(&mut menu, "contextmenu", true, 10.0), Deliver);
    assert_eq!(event(&mut menu, "contextmenu", true, 10.0), Drop);
    menu.grant_menu(10.0);
    menu.revoke_menu();
    assert_eq!(event(&mut menu, "contextmenu", true, 10.0), Drop);
    menu.grant_menu(10.0);
    assert_eq!(event(&mut menu, "contextmenu", true, 11.1), Drop);
}

#[test]
fn remote_surfaces_state_text_and_menu_presentation_bounds() {
    let small = Rect { x: 0.0, y: 0.0, width: 10.0, height: 10.0 };
    let tokens: Vec<String> = (1..=20).map(|i| i.to_string()).collect();
    let mut list = vec![
        Surface { token: "97", rect: Rect { x: f64::NAN, ..small }, active: true },
        Surface { token: "98", rect: Rect { x: 5000.0, ..small }, active: true },
        Surface { token: "99", rect: Rect { width: 100_000.0, ..small }, active: true },
        Surface { token: "../x", rect: small, active: true },
    ];
    list.extend(tokens.iter().map(|t| Surface { token: t, rect: small, active: true }));
    let bounded = surfaces(&list, 320.0, 300.0);
    let kept: Vec<&str> = bounded.iter().map(|s| s.token).collect();
    let expected: Vec<String> = (1..=MAX_SURFACES).map(|i| i.to_string()).collect();
    assert_eq!(kept, expected.iter().map(String::as_str).collect::<Vec<_>>());

    let visible_rect = Rect { x: 1.0, y: 3.0, width: -5.0, height: -3.0 }.normalized();
    let partial_rect = Rect { x: 0.5, y: 3.0, width: -5.0, height: -3.0 }.normalized();
    assert_eq!(visible_rect, Rect { x: -4.0, y: 0.0, width: 5.0, height: 3.0 });
    let visible = Surface { token: "1", rect: visible_rect, active: true };
    let partial = Surface { token: "2", rect: partial_rect, active: true };
    assert_eq!(surfaces(&[partial, visible], 10.0, 10.0), [visible]);

    let long_text = "a".repeat(MAX_SELECTED_TEXT_BYTES + 10);
    let many_regions = vec![Rect { x: 0.0, y: 0.0, width: 1.0, height: 1.0 }; 1000];
    let state = State {
        has_selection: false,
        text: Some(&long_text),
        resize: None,
        horizontal: &many_regions,
        vertical: &[],
    }
    .bounded();
    assert_eq!(state.text.map(str::len), Some(MAX_SELECTED_TEXT_BYTES));
    assert_eq!(state.horizontal.len(), MAX_REGIONS);

    let prefix = "a".repeat(MAX_SELECTED_TEXT_BYTES - 1);
    let scalar_text = format!("{prefix}🎁");
    let scalar_state = State {
        has_selection: false,
        text: Some(&scalar_text),
        resize: None,
        horizontal: &[],
        vertical: &[],
    }
    .bounded();
    assert_eq!(scalar_state.text, Some(prefix.as_str()));
    assert_eq!(scalar_state.bounded(), scalar_state);
    assert_eq!(&"é🎁!"[..bounded_text_len("é🎁!".as_bytes(), 6)], "é🎁");

    let items = [
        Item { kind: ItemKind::Header, title: "Header", enabled: true, selected: false },
        Item { kind: ItemKind::Option, title: "A\u{202E}B", enabled: true, selected: false },
        Item { kind: ItemKind::Option, title: "C", enabled: false, selected: false },
    ];
    let (bounded_menu, _) =
        Menu::presentation(&items, Rect { x: 8.0, y: -1.0, width: 4.0, height: 5.0 }, 10.0, 10.0, true).unwrap();
    assert_eq!(bounded_menu.rect.width, 2.0);
    assert_eq!(bounded_menu.rect.y, 0.0);
    assert_eq!(bounded_menu.items[1].title, "AB");
    let accepted: Vec<i64> = (-1..=3).filter(|&i| bounded_menu.accepts(i)).collect();
    assert_eq!(accepted, [1]);

    let option = [Item { kind: ItemKind::Option, title: "A", enabled: true, selected: false }];
    let rect = Rect { x: -5.0, y: 3.25, width: 99.0, height: 5.5 };
    let (top_menu, top_anchor) = Menu::presentation(&option, rect, 25.0, 20.0, true).unwrap();
    assert_eq!(top_anchor, Rect { x: 0.0, y: 3.25, width: 25.0, height: 5.5 });
    let (bottom_menu, bottom_anchor) = Menu::presentation(&option, rect, 25.0, 20.0, false).unwrap();
    assert_eq!(bottom_menu, top_menu);
    assert_eq!(bottom_anchor, Rect { x: 0.0, y: 11.25, width: 25.0, height: 5.5 });
    let clipped_bottom = Rect { y: 19.0, ..rect };
    assert_eq!(
        Menu::presentation(&option, clipped_bottom, 25.0, 20.0, false).map(|(_, a)| a),
        Some(Rect { x: 0.0, y: 0.0, width: 25.0, height: 1.0 })
    );
    assert_eq!(Menu::presentation(&option, clipped_bottom, 25.0, f64::INFINITY, false), None);
    assert_eq!(Menu::presentation(&option, Rect { y: f64::NAN, ..rect }, 25.0, 20.0, true), None);
}

#[test]
fn frame_geometry_surface_layout_and_bgra_fourcc() {
    assert_eq!(pixel_size(f64::INFINITY, 100.0, 2.0), None);
    assert_eq!(pixel_size(1e300, 100.0, 2.0), None);
    assert_eq!(pixel_size(300.0, f64::NAN, 2.0), None);
    assert_eq!(pixel_size(300.0, 100.0, 1e300), None);
    assert_eq!(pixel_size(300.0, 100.0, 0.0), None);
    assert_eq!(pixel_size(300.5, 200.5, 2.0), Some((601, 401)));

    assert!(!acceptable_surface(usize::MAX, usize::MAX, usize::MAX, usize::MAX));
    assert!(!acceptable_surface(16, 16, 65536, 1 << 20));
    assert!(!acceptable_surface(16, 16, 64, 1 << 20));
    assert!(!acceptable_surface(16385, 1, 65540, 65540));
    assert!(acceptable_surface(301, 201, 1280, 258048));
    assert!(acceptable_dimensions(4096, 16384));
    assert!(!acceptable_dimensions(usize::MAX, 2));
    assert!(acceptable_surface(32, 32, 128, 4096));
    assert!(!acceptable_surface(32, 32, 128, 4095));
    assert!(!acceptable_surface(32, 32, 127, 4096));

    let valid_slots: Vec<i64> = (-1..=5).filter(|&s| accepts_slot(s)).collect();
    assert_eq!(valid_slots, [0, 1, 2, 3]);
    let frame = Geometry::compute(300.0, 1000.0, 900.0, 600, 400).unwrap();
    assert_eq!(frame.scale, 2.0);
    assert_eq!(frame.surface, [300.0, 200.0]);
    assert_eq!(frame.shown, [300.0, 100.0]);
    assert_eq!(Geometry::compute(1.0, 100.0, 0.0, 600, 400).map(|g| g.scale), Some(4.0));
    let wide = Geometry::compute(5000.0, 100.0, 0.0, 600, 400).unwrap();
    assert_eq!(wide.scale, 1.0);
    assert_eq!(wide.shown[0], 600.0);
    for (width, height, top) in [
        (f64::NAN, 100.0, 0.0),
        (300.0, f64::INFINITY, 0.0),
        (300.0, 100.0, f64::NAN),
        (0.5, 100.0, 0.0),
        (300.0, 0.0, 0.0),
        (300.0, 16385.0, 0.0),
        (300.0, 100.0, -1.0),
        (300.0, 100.0, 100.0),
    ] {
        assert_eq!(Geometry::compute(width, height, top, 600, 400), None);
    }

    assert_eq!(BGRA_PIXEL_FORMAT, 0x42475241);
    assert_eq!(BGRA_PIXEL_FORMAT.to_be_bytes(), *b"BGRA");
}

#[test]
fn inbound_admission_surface_descriptor_snapshot_and_color_matrix_rules() {
    let mut messages = InboundRate::default();
    for _ in 0..MAX_RATE_MESSAGES {
        assert!(messages.allows(1, 10.0));
    }
    assert!(!messages.allows(1, 10.9));
    assert!(messages.allows(1, 11.0));

    let mut bytes = InboundRate::default();
    assert!(bytes.allows(MAX_RATE_BYTES, 10.0));
    assert!(!bytes.allows(1, 10.0));
    assert!(bytes.allows(1, 11.0));

    let mut block_budget = MainBudgetState::default();
    for _ in 0..MAX_MAIN_BLOCKS {
        assert!(block_budget.take(1));
    }
    assert!(!block_budget.tripped());
    assert!(!block_budget.take(1));
    assert!(block_budget.tripped());
    assert!(block_budget.give(1));
    assert!(!block_budget.take(1));
    assert_eq!(block_budget.pending().0, MAX_MAIN_BLOCKS - 1);

    let mut byte_budget = MainBudgetState::default();
    assert!(byte_budget.take(MAX_MAIN_BYTES));
    assert!(byte_budget.give(MAX_MAIN_BYTES));
    assert!(byte_budget.take(MAX_MAIN_BYTES));
    assert!(!byte_budget.take(1));
    assert_eq!(byte_budget.pending().1, MAX_MAIN_BYTES);

    let mut held = HeldSizes::default();
    assert_eq!(held.hold_answer("early"), Ok(Some("early")));
    held.hold_size("first").unwrap();
    held.hold_size("second").unwrap();
    assert_eq!(held.hold_answer("answer"), Ok(None));
    assert_eq!(held.release_sizes(1).collect::<Vec<_>>(), ["first"]);
    assert!(held.release_answers().is_empty());
    assert!(held.release_sizes(1).next().is_none());
    assert_eq!(held.release_sizes(2).collect::<Vec<_>>(), ["second"]);
    assert!(held.is_empty());
    assert_eq!(held.release_answers(), ["answer"]);
    assert!(held.release_answers().is_empty());

    let mut latest = HeldSizes::default();
    let count = (MAX_HELD_SIZES + 2) as i64;
    for number in 1..=count {
        latest.hold_size(number).unwrap();
    }
    assert!(latest.release_sizes(2).next().is_none());
    assert_eq!(latest.release_sizes(3).collect::<Vec<_>>(), [3]);
    assert_eq!(latest.release_sizes(i64::MAX).collect::<Vec<_>>(), (4..=count).collect::<Vec<_>>());

    assert!(!acceptable_surface_descriptor(BGRA_PIXEL_FORMAT, 4, 1, 4096, 16384, 16384, MAX_BYTES));
    assert!(!acceptable_surface_descriptor(BGRA_PIXEL_FORMAT, 2, 0, 4096, 16384, 16384, MAX_BYTES));
    assert!(!acceptable_surface_descriptor(0, 4, 0, 4096, 16384, 16384, MAX_BYTES));

    let mut surface_budget = SurfaceBudgetState::new();
    assert!(surface_budget.take(MAX_BYTES));
    assert!(surface_budget.take(MAX_BYTES));
    assert!(!surface_budget.take(MAX_BYTES));
    assert!(surface_budget.give(MAX_BYTES));
    assert!(surface_budget.take(MAX_BYTES));

    assert_eq!(snapshot_rows(300, 200, 1280, 150.0, 0.1, 0.0, 0.1, 2.0), Some(1));
    assert_eq!(snapshot_rows(300, 200, 1280, 150.0, 10.25, 0.0, 10.25, 2.0), Some(21));
    assert_eq!(snapshot_rows(300, 200, 1280, 150.0, 100.0, 0.0, 101.0, 2.0), Some(200));
    assert_eq!(snapshot_rows(300, 200, 1280, 150.0, 100.0, 0.0, 101.0_f64.next_up(), 2.0), None);
    assert_eq!(snapshot_rows(300, 200, 1280, 150.0, 100.0, 0.25, 100.0, 2.0), None);
    assert_eq!(snapshot_rows(2048, 2048, 8192, 2048.0, 2048.0, 0.0, 2048.0, 1.0), Some(2048));
    assert_eq!(snapshot_rows(2048, 2048, 8193, 2048.0, 2048.0, 0.0, 2048.0, 1.0), None);
    assert_eq!(snapshot_rows(2049, 2048, 2049 * 4, 2049.0, 2048.0, 0.0, 2048.0, 1.0), None);

    for count in [0, 8, 10] {
        assert!(!valid_color_matrix(&vec![1.0; count]));
    }
    for value in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, 4.0_f64.next_up(), (-4.0_f64).next_down()] {
        assert!(!valid_color_matrix(&[1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, value]));
    }
}
