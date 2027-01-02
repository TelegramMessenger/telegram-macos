#![forbid(unsafe_code)]
use telegram_html_widgets::{
    Fallback, feed::PrepareBudget, files::*, heights::*, links::*, markup, policy, recovery::*, stops, values::*,
    wheel::*,
};

#[test]
fn remembered_height_and_caller_order() {
    let mut h = Heights::default();
    assert_eq!(h.prepare(12., "1|a"), Change::First);
    assert_eq!(h.prepare(12., "1|a"), Change::None);
    assert_eq!(h.prepare(19., "1|a"), Change::Changed);
    h.prepare(15., "1|b");
    assert_eq!(h.height(1.5, None), Ok(Some(19.)));
    assert_eq!(matching(1., None, [("1|b", &15), ("1|a", &19)]), Ok(Some(&15)));
    assert_eq!(matching(1., Some("1|a"), [("1|b", &15), ("1|a", &19)]), Ok(Some(&19)));
    h.forget();
    assert_eq!(h.expected(1., None, 200., true), Ok(12.));
    assert_eq!(key(f64::INFINITY, ""), Err(Fallback::Width));
}

#[test]
fn an_unmeasured_bubble_uses_the_hint_or_the_web_page_height() {
    let h = Heights::default();
    assert_eq!(h.height(320., None), Ok(None));
    for (hint, web_kit, height) in
        [(0., false, 0.), (-5., false, 0.), (140., false, 140.), (140., true, 320.), (500., true, 500.)]
    {
        assert_eq!(h.expected(320., None, hint, web_kit), Ok(height));
    }
}

#[test]
fn the_shown_height_follows_the_live_theme() {
    let sizes = Sizes::default();
    let ask = |operation: u8, payload: &[u8]| sizes.run(&[&[operation], payload].concat());
    let number = |x: f64| x.to_bits().to_le_bytes();
    let prepare = |x: f64, key: &str| ask(5, &[&number(x)[..], key.as_bytes()].concat()).unwrap()[0];
    assert_eq!(prepare(0., "320|dark"), 0);
    assert_eq!(prepare(100., "320|dark"), 1);
    assert_eq!(prepare(110., "320|light"), 1);
    assert_eq!(ask(3, &number(320.9)).unwrap(), number(100.));
    ask(2, b"320|light").unwrap();
    assert_eq!(ask(3, &number(320.)).unwrap(), number(110.));
    assert_eq!(ask(6, &number(100.5)).unwrap(), [0]);
    assert_eq!(ask(6, &number(101.25)).unwrap(), [1]);
    assert_eq!(ask(6, &number(0.)).unwrap(), [0]);
    assert_eq!(ask(1, b"320|light").unwrap(), [1]);
    assert_eq!(ask(3, &number(320.)).unwrap(), number(101.25));
    assert_eq!(ask(3, &number(240.)).unwrap(), b"");
    assert_eq!(ask(7, b"").unwrap(), b"");
    assert_eq!(ask(1, b"320|light").unwrap(), [0]);
    assert_eq!(ask(3, &number(f64::NAN)), None);
    assert_eq!(ask(5, b"short"), None);
}

#[test]
fn forgetting_keeps_the_last_height_as_an_estimate() {
    let mut h = Heights::default();
    assert!(h.show(100., None));
    assert_eq!(h.height(320., None), Ok(None));
    h.forget();
    assert!(!h.known("320|dark"));
    assert_eq!(h.expected(320., None, 400., true), Ok(100.));
    assert_eq!(h.prepare(130., "320|dark"), Change::First);
    assert_eq!(h.expected(320., None, 400., true), Ok(130.));
    assert_eq!(h.expected(500., None, 400., true), Ok(100.));
    h.forget();
    assert!(h.show(140., Some("320|dark")));
    assert_eq!(h.height(320., Some("320|dark")), Ok(Some(140.)));
    assert!(!h.show(-20., None));
    assert!(h.show(139., None));
    assert_eq!(h.prepare(0.25, "240|dark"), Change::First);
    assert_eq!(h.expected(240., None, 140., false), Ok(0.25));
}

#[test]
fn links_and_body() {
    assert_eq!(content(" \0HTTPS://a.com\n"), Ok(Some("HTTPS://a.com")));
    assert_eq!(content("https:x\ny"), Ok(None));
    assert_eq!(chat("chat:a?k=%zz"), Err(Fallback::UrlComponents));
    assert_eq!(chat("https://example.com"), Ok(None));
    let link = chat("chat:send?text=hello&empty").unwrap().unwrap();
    assert_eq!(link.command, "send");
    assert_eq!(link.params["text"], "hello");
    assert_eq!(link.params["empty"], "");
    assert_eq!(markup::escape("a<&>\r\n"), "a&lt;&amp;&gt;\r<br>");
    assert_eq!(markup::escape("<b>a & c</b>\nd"), "&lt;b&gt;a &amp; c&lt;/b&gt;<br>d");
    assert_eq!(markup::escape("<\u{338}img>&\u{301}\n\u{301}"), "&lt;\u{338}img&gt;&amp;\u{301}<br>\u{301}");
    assert_eq!(markup::wrap("x", true, false, &["b"]).unwrap(), "<!doctype html><body class=\"lc-dark lc-in on-b\">x");
    assert_eq!(stops::needs_script("عربي"), Err(Fallback::SwiftText));
}

#[test]
fn flush_and_forget() {
    let m = Message::parse("-9_1_2.json").unwrap();
    let key = Key { base: 1, account: 0, message: m, profile: true };
    let mut v = Values::default();
    assert_eq!(*v.local(key.clone(), || 7), 7);
    assert_eq!(*v.local(key.clone(), || unreachable!()), 7);
    v.set_session(key.clone(), 9);
    assert!(v.set_local(key.clone(), 10));
    assert_eq!(v.take(&key), Some(&10));
    assert!(!v.set_local(key.clone(), 11));
    assert_eq!(v.take_all().count(), 1);
    let set = [m].into_iter().collect();
    let removal = Removal::Messages(&set);
    assert_eq!(removal.removes_file("-9_profile.json"), Ok(false));
    assert_eq!(Removal::Peer(-9).removes_file("-9_profile.json"), Ok(true));
    v.forget(&1, &removal);
    assert!(v.session(&key).is_none());
    let mut p = Pruning::default();
    assert!(p.start(1, 0.) && !p.start(1, 59.) && p.start(1, 60.));
}

#[test]
fn restarts() {
    let mut r = Recovery::default();
    for _ in 0..3 {
        assert_eq!(r.step(Some(stops::ENDED), false, false, 0.), Step::Restart)
    }
    assert_eq!(r.step(Some(stops::ENDED), false, false, 59.), Step::Suspend);
    assert_eq!(r.suspend(10.), 10.);
    r.resume();
    assert_eq!(r.count(), 0);
    assert_eq!(r.suspend(10.), 20.);
    assert_eq!(policy::backoff(299., 1., 300.), 300.);
}

#[test]
fn budget_and_forwarding() {
    let mut b = PrepareBudget::default();
    b.spent(0.06);
    assert_eq!(b.take(0.25, 1.), 0.);
    assert_eq!(b.take(0.251, 1.), 0.06);
    let mut w = Wheel::default();
    w.forwarding = true;
    assert!(matches!(
        w.route(false, false, true, || unreachable!(), || unreachable!(), || unreachable!()),
        Delivery::Current(false)
    ));
}
