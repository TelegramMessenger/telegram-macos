use telegram_widget_render_wire::*;

#[test]
fn complete_request_only() {
    let input = Input {
        kind: Kind::Scroll,
        precise: true,
        x: -0.0,
        y: 2.5,
        clicks: i32::MAX,
        modifiers: u64::MAX,
        dx: -4.5,
        dy: 18.25,
        phase: 2,
        momentum: 4,
    };
    for request in [Request::Input(input), Request::Decode { payload: b"abc", gzip_only: true }] {
        let (op, mut body) = request.encode().unwrap();
        for end in 0..body.len() {
            assert_eq!(Request::decode(op, &body[..end]), Err(InvalidMessage));
        }
        assert_eq!(Request::decode(op, &body), Ok(request));
        body.push(0);
        assert!(Request::decode(op, &body).is_err());
    }
    for x in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
        assert!(Request::Input(Input { x, ..input }).encode().is_err());
    }
    assert!(Request::Input(input).reply(&encode_page("x").unwrap()).is_err());
    assert!(Request::decode(1, &[1, 255, 255, 255, 255]).is_err());
    assert!(Request::decode(1, &[0; 5]).is_err());
    let text = "a".repeat(PAYLOAD + 1);
    let req = Request::Decode { payload: &text.as_bytes()[..PAYLOAD], gzip_only: true };
    let (_, bytes) = req.encode().unwrap();
    assert_eq!(Request::decode(1, &bytes), Ok(req));
    assert!(Request::Decode { payload: text.as_bytes(), gzip_only: false }.encode().is_err());
    assert!(encode_page(&text).is_err());
    assert!(encode_page("").is_err());
    assert_eq!(req.reply(&encode_page(&text[..PAYLOAD]).unwrap()), Ok(&text[..PAYLOAD]));
    assert!(req.reply(&[0, 0, 0, 1, 255]).is_err());
}

#[test]
fn attachments_and_replies() {
    let (h, b) = Client::Surface(-1).encode().unwrap();
    assert_eq!(Client::decode(h, &b), Ok(Client::Surface(-1)));
    for bad in [
        Header { files: 1, ..h },
        Header { surfaces: 0, ..h },
        Header { surfaces: 2, ..h },
        Header { frame_surface: false, ..h },
        Header { reply: true, ..h },
    ] {
        assert!(Client::decode(bad, &b).is_err());
    }
    let (h, b) = Service::Open { theme: "\u{feff}👩‍💻", width: -0.0, scale: 1., settings: b"abc" }.encode().unwrap();
    assert!(Service::decode(Header { reply: false, ..h }, &b).is_err());
    assert_eq!(Service::decode(h, &b).unwrap().encode().unwrap(), (h, b));
    for e in [None, Some(""), Some("error"), Some(&"x".repeat(4096))] {
        assert_eq!(open_reply(&encode_open_reply(e).unwrap()), Ok(e));
    }
    assert!(encode_open_reply(Some(&"x".repeat(4097))).is_err());
    assert!(open_reply(&[0, 1]).is_err());
    assert_eq!(menu_reply(&encode_menu_reply(i64::MAX)), Ok(-1));
    assert!(menu_reply(&[0; 5]).is_err());
}

#[test]
fn frame_slots() {
    let mut frames = ClientFrames::default();
    assert!(!frames.register(4, 64, 64, 256, 16384));
    assert!(!frames.register(0, 64, 64, 256, 16383));
    assert!(!frames.register(0, 64, 64, usize::MAX, 0));
    assert!(frames.register(0, 64, 64, 256, 16384));
    assert!(frames.accept(1, 1, 32., 48., 0., 0).is_none());
    assert!(frames.accept(1, 0, 32., f64::NAN, 0., 0).is_none());
    assert!(frames.accept(1, 0, 32., 48., 0., -1).is_none());
    assert_eq!(frames.accept(1, 0, 32., 48., 20., 0).unwrap().shown, [32., 28.]);
    assert_eq!(frames.displayed_slot(), Some(0));
    frames.reset();
    assert_eq!(frames.displayed_slot(), None);
    assert_eq!(frames.last_frame(), 1);
    assert!(frames.accept(2, 0, 32., 48., 0., 0).is_none());
    assert!(frames.register(0, 64, 64, 256, 16384));
    assert!(frames.accept(1, 0, 32., 48., 0., 0).is_none());
}

#[test]
fn trust_activation_and_menu() {
    use Verdict::*;
    let mut t = InputTrust::default();
    let event = |t: &mut InputTrust, name: &str, time| t.admit(Some("event"), Some(name), true, time);
    assert_eq!(event(&mut t, "pointerdown", 10.), Drop);
    t.receive(Kind::Move, 10.);
    assert_eq!(event(&mut t, "pointermove", 11.), DeliverUntrusted);
    assert_eq!(event(&mut t, "pointermove", 11.1), Drop);
    t.keys(12.);
    assert_eq!(event(&mut t, "keydown", 12.), Deliver);
    assert_eq!(event(&mut t, "click", 12.), DeliverUntrusted);
    t.receive(Kind::Down, 13.);
    assert_eq!(t.admit(Some("gesture"), None, false, 13.), Deliver);
    assert_eq!(t.admit(Some("gesture"), None, false, 13.), Drop);
    assert_eq!(event(&mut t, "pointerdown", 14.), Deliver);
    assert_eq!(event(&mut t, "mousedown", 14.1), DeliverUntrusted);
    t.receive(Kind::Drag, 15.);
    assert!(t.allows_menu(16.));
    assert_eq!(event(&mut t, "dblclick", 15.), DeliverUntrusted);
    assert_eq!(event(&mut t, "click", 15.), Deliver);
    assert_eq!(event(&mut t, "dblclick", 15.), Deliver);
    assert_eq!(event(&mut t, "pointerdown", 15.), Drop);
    t.grant_menu(15.);
    assert_eq!(event(&mut t, "contextmenu", 16.), Deliver);
    assert_eq!(event(&mut t, "contextmenu", 16.), Drop);
}

#[test]
fn inbound_limits() {
    let mut rate = InboundRate::new(2, 4);
    assert!(rate.allows(4, 10.));
    assert!(!rate.allows(usize::MAX, 10.));
    assert!(rate.allows(0, 11.));
    assert!(rate.allows(0, 11.));
    assert!(!rate.allows(0, 11.));
    let budget = MainBudget::default();
    assert!(budget.take(64 << 20));
    assert!(!budget.take(usize::MAX));
    assert!(budget.give(64 << 20));
    assert_eq!(budget.pending(), Some((0, 0)));
    assert!(budget.tripped());
    assert!(!budget.take(0));
    let budget = MainBudget::default();
    for _ in 0..1024 {
        assert!(budget.take(0));
    }
    assert!(!budget.take(0));
    let mut held = HeldSizes::default();
    assert_eq!(held.hold_answer(0), Ok(Some(0)));
    for i in 1..=70 {
        held.hold_size(i).unwrap();
    }
    assert_eq!(held.hold_answer(100), Ok(None));
    assert!(held.release_sizes(8).eq(7..=8));
    assert!(held.release_answers().is_empty());
    assert!(held.release_sizes(i64::MAX).eq(9..=70));
    assert_eq!(held.release_answers(), [100]);
}

#[test]
fn remote_bounds() {
    let rect = Rect { x: 8., y: -1., width: 4., height: 5. };
    let s = Surface { token: "12", rect, active: true };
    let outside = Surface { rect: Rect { x: 9.5, ..rect }, ..s };
    assert_eq!(surfaces(&[outside, Surface { token: "١", ..s }, s, s], 10., 10.), [s]);
    let reversed = Rect { x: 12., width: -4., ..rect };
    assert_eq!(reversed.normalized(), rect);
    let text = "a".repeat((1 << 20) - 1) + "🎁";
    let regions = [rect; 257];
    let resize = Resize {
        old: 50000.,
        new: f64::INFINITY,
        top: f64::NAN,
        bottom: 20000.,
        from: Some(-2.),
        to: None,
        keeps_bottom: true,
    };
    let state =
        State { text: Some(&text), has_selection: true, horizontal: &regions, vertical: &[], resize: Some(resize) }
            .bounded();
    assert_eq!(state.text.unwrap().len(), (1 << 20) - 1);
    assert_eq!(state.horizontal.len(), 256);
    assert_eq!(state.resize, Some(Resize { old: 16384., new: 0., top: 0., bottom: 16384., from: Some(0.), ..resize }));
    let title = "a".repeat(255) + "🎁";
    let item = Item { kind: ItemKind::Option, title: "A\u{202e}\r\nB", enabled: true, selected: false };
    let menu =
        Menu::bounded(&[item.clone(), Item { kind: ItemKind::Header, title: &title, ..item }], rect, 10., 10., |c| {
            if c == '\u{202e}' { Category::Format } else { Category::Other }
        })
        .unwrap();
    assert_eq!(menu.rect, Rect { width: 2., y: 0., ..rect });
    assert_eq!(menu.items[0].title, "AB");
    assert_eq!(menu.items[1].title.len(), 255);
    assert!(menu.accepts(0));
    assert!(!menu.accepts(1));
    assert!(!menu.accepts(-1));
}

#[test]
fn menu_titles_filter_controls_before_counting_utf16_units() {
    fn clean(title: &str) -> String {
        let rect = Rect { x: 0., y: 0., width: 10., height: 10. };
        let item = Item { kind: ItemKind::Option, title, enabled: true, selected: false };
        let category = |c| if c == '\u{200d}' { Category::Format } else { Category::Other };
        let menu = Menu::bounded(&[item], rect, 10., 10., category).unwrap();
        menu.items.into_iter().next().unwrap().title
    }
    assert_eq!(clean(" ~!"), " ~!");
    assert_eq!(clean("A\0\t\u{7f}B"), "AB");
    assert_eq!(clean("\r\n\u{200d}"), "");
    assert_eq!(clean(&"a".repeat(256)), "a".repeat(256));
    assert_eq!(clean(&"a".repeat(257)), "a".repeat(256));
    let prefix = "界".repeat(254);
    assert_eq!(clean(&format!("{prefix}\u{200d}📦!")), format!("{prefix}📦"));
    assert_eq!(clean(&format!("{prefix}a\t📦!")), format!("{prefix}a"));
}
