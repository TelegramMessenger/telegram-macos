#![forbid(unsafe_code)]
use telegram_html_widgets::{
    Fallback, feed::PrepareBudget, files::*, heights::*, links::*, markup, policy, recovery::*, stops, values::*, wheel::*,
};

#[test]
fn remembered_height_and_caller_order() {
    let mut h = Heights::default();
    assert_eq!(h.prepare(12., "1|a"), Ok(Change::First));
    assert_eq!(h.prepare(12., "1|a"), Ok(Change::None));
    assert_eq!(h.prepare(19., "1|a"), Ok(Change::Changed));
    h.prepare(15., "1|b").unwrap();
    assert_eq!(h.height(1.5, None), Err(Fallback::LayoutOrder));
    assert_eq!(matching(1., None, [("1|b", &15), ("1|a", &19)]), Ok(Some(&15)));
    assert_eq!(matching(1., Some("1|a"), [("1|b", &15), ("1|a", &19)]), Ok(Some(&19)));
    h.forget();
    assert_eq!(h.expected(1., None, 200., true), Ok(12.));
    assert_eq!(key(f64::INFINITY, ""), Err(Fallback::Width));
    assert_eq!(h.known("e\u{301}"), Err(Fallback::SwiftText));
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
