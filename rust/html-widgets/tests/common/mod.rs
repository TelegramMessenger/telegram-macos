use telegram_html_widgets::{
    cache::Cache,
    conversation::Conversation,
    feed::Rect,
    files::{Key, Message},
    heights::Heights,
    links::{Game, chat},
    markup,
    multiplayer::{Connection, Failure, Reply},
    policy::{self, Gate},
    recovery::Recovery,
    stops,
};

pub fn answer(i: usize) -> String {
    let texts = [
        "",
        "abc",
        "<ScRipt>",
        "a onclick =",
        "<bodyguard",
        " <!doctype html><BODY>",
        "&<>\r\n",
        "עברית",
        "👨‍👩‍👧‍👦",
        "e\u{301}",
        "<scripture",
        " onx=",
    ];
    let n = (i * 48271 + 17) % 2147483647 / 7;
    let x = (n % 10000) as f64 / 8. - 1.;
    let t = texts[n % texts.len()];
    let b = n.is_multiple_of(3);
    match i % 18 {
        0 => {
            let [a, b, c] = policy::safe_area(x, x / 3., !n.is_multiple_of(5), b).map(f64::to_bits);
            format!("{a} {b} {c}")
        }
        1 => {
            let mut h = Heights::default();
            h.prepare(x, "2|b").unwrap();
            let changed = h.show(x / 2., Some("1|a")).unwrap();
            format!("{changed} {}", h.expected((n % 4) as f64, Some("1|a"), 50., b).unwrap().to_bits())
        }
        2 => format!(
            "{} {} {}",
            markup::contains_body(t),
            markup::wrap(t, b, n % 5 == 1, &["x"]).unwrap().len(),
            markup::escape(t).len()
        ),
        3 => {
            let text = if b {
                " onabc ="
            } else if n.is_multiple_of(2) {
                "<SCRIPT/>"
            } else {
                "<scripters"
            };
            let p = chat(&format!("chat:/action/{n}?k=x&k=a%20b&v")).unwrap().unwrap();
            format!("{} {} {}", stops::needs_script(text).unwrap(), p.command, p.params["k"])
        }
        4 => {
            let mut g = Gate::default();
            (0..6)
                .map(|j| if g.allow(f64::from(j) * (n % 11) as f64 / 10., (n % 6) as f64 / 2.) { '1' } else { '0' })
                .collect()
        }
        5 => {
            let mut r = Recovery::default();
            (0..7)
                .map(|j| {
                    format!(
                        "{:?}",
                        r.step(Some(if b { "gone" } else { stops::ENDED }), b, j == n % 8, (j * (n % 24)) as f64)
                    )
                    .to_lowercase()
                })
                .collect()
        }
        6 => {
            Key { base: (), account: 2, message: Message::parse(&format!("__-{n}_0__{i}_.json")).unwrap(), profile: b }
                .path("x")
        }
        7 => {
            let text = format!("@participant b|Bob\r\n--- b delay=0.25 on=k,y\n{t}\n@on k\n--- me bare\nhello");
            let c = Conversation::parse(&text).unwrap();
            let m = &c.messages[0];
            format!(
                "{} {} {} {} {}",
                c.participants.len(),
                m.html.len(),
                m.delay.to_bits(),
                m.keys.len(),
                c.actions["k"].len()
            )
        }
        8 => {
            let mut c = Cache::new((n % 7) as isize - 1);
            for j in 0..8 {
                c.insert(j % 5, j % 2, j);
            }
            c.get(&(n % 5), &(n % 2));
            let mut out = String::from("c");
            for (_, v) in c.newest() {
                out.push_str(&v.to_string())
            }
            out
        }
        9 => Game::parse(&format!("https://x/play/g-1?key={}", "k".repeat(n % 110)), "x", b)
            .unwrap()
            .map_or_else(|| "-".into(), |l| l.path()),
        10 => {
            let mut c = Connection::<u8, u8>::default();
            let _ = c.receive(Reply::State);
            let p = c.take_ping(x);
            for _ in 0..=n % 7 {
                c.failed(Failure::Read, 0.)
            }
            format!("{p} {}", c.can_retry((n % 150) as f64 / 10.))
        }
        11 => {
            let z = [f64::NAN, -0., f64::INFINITY, f64::NEG_INFINITY, 0.5, 0.51, f64::MAX][n % 7];
            format!("{} {}", policy::safe_area(z, z, true, b)[0].to_bits(), policy::changed(0., z))
        }
        12 => {
            let mut v = telegram_html_widgets::values::Values::default();
            let key = Key { base: "x", account: 2, message: Message { peer: 3, namespace: 0, id: 1 }, profile: b };
            let first = v.set_local(key.clone(), t);
            let one = v.take(&key) == Some(&t);
            let again = v.set_local(key, "");
            if b {
                v.forget(&"x", &telegram_html_widgets::files::Removal::Peer(3))
            }
            format!("{first} {one} {again} {}", v.take_all().count())
        }
        13 => {
            let mut pause = telegram_html_widgets::recovery::Pause::default();
            for j in 0..=n % 9 {
                pause.trip((j * (n % 800)) as f64)
            }
            format!("{} {}", pause.length.to_bits(), pause.active(x))
        }
        14 => {
            use telegram_html_widgets::wheel::{Delivery, Route, Wheel};
            let mut wheel = Wheel::default();
            let mut out = String::from("w");
            let mut pending = Vec::new();
            for j in 0..7 {
                let route = match (n >> (j * 2)) % 4 {
                    0 => Route::Wait,
                    1 => Route::Continue,
                    2 => Route::Horizontal,
                    _ => Route::Other,
                };
                let mut deliver = |i: usize, h: bool| {
                    out.push_str(&i.to_string());
                    out.push(if h { 'b' } else { 'a' })
                };
                match wheel.route(b, j == 0, true, || j == 0 || j % 2 == 1, || route, || true) {
                    Delivery::Queue => pending.push(j),
                    Delivery::Current(h) => deliver(j, h),
                    Delivery::Flush { count, horizontal } => {
                        assert_eq!(count, pending.len());
                        for i in pending.drain(..) {
                            deliver(i, horizontal)
                        }
                        deliver(j, horizontal)
                    }
                }
            }
            out
        }
        15 => {
            let mut c = stops::Crashes::default();
            for j in 0..=n % 5 {
                if j == 2 && b {
                    c.reset(&t)
                }
                c.record(t);
            }
            c.reached_limit(&t).to_string()
        }
        16 => {
            let mut c = Connection::default();
            let _ = c.receive(Reply::State);
            for j in 0..=n % 12 {
                c.send(j, "raid", ());
            }
            c.failed(Failure::Write, x);
            let _ = c.receive(Reply::Ack(n % 9));
            let mut ids: Vec<_> = c.receive(Reply::State).map(|(i, _)| i.to_string()).collect();
            ids.sort();
            ids.join(",") + "!"
        }
        _ => {
            let r = Rect { x: 0., y: x, width: 1., height: -x * 2. };
            let mut inset = 0.;
            let rows = r.rows(&Rect { x: 0., y: 0., width: 1., height: 100. }, 50, |d| {
                inset = d;
                ((n % 65) as i64, if b { i64::MAX } else { (n % 60) as i64 })
            });
            format!("{} {} {}", inset.to_bits(), rows.start, rows.end)
        }
    }
}
