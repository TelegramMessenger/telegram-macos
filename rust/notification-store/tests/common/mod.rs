use std::fmt::Write;
use telegram_notification_store::*;

fn hex(s: &str) -> String {
    let mut out = String::new();
    for b in s.bytes() {
        write!(out, "{b:02x}").unwrap();
    }
    out
}

fn text(i: usize) -> &'static str {
    match i {
        0 => "",
        1 => "  \t\r\n",
        2 => "ab\0cd <1>&",
        3 => "👩‍💻🇵🇱",
        4 => "أهلا\r\nשלום",
        5 => "e\u{301}",
        6 => "é",
        7 => " \u{301}\u{a0}",
        8 => "/tmp/ping",
        9 => "C:\\Music",
        10 => "/a\0b",
        11 => "default",
        12 => "\u{2003}\u{a0}",
        13 => "\\file",
        14 => " <a> & b",
        _ => "Hi",
    }
}

fn call(flags: usize, n: usize) -> Call {
    let caps = Capabilities {
        actions: flags & 1 != 0,
        body: flags & 2 != 0,
        body_markup: flags & 4 != 0,
        inline_reply: flags & 8 != 0,
        sound: flags & 16 != 0,
        inhibitions: flags & 32 != 0,
    };
    let get = |i: usize| text((n >> (4 * i)) & 15);
    Call::new(
        Request {
            title: get(0),
            subtitle: (flags & 64 != 0).then(|| get(1)),
            body: get(2),
            sound: (flags & 128 != 0).then(|| get(3)),
            dismiss: (flags & 256 != 0).then(|| get(4)),
            reply: (flags & 512 != 0).then(|| Reply { title: get(5), placeholder: get(6), submit: get(7) }),
        },
        caps,
    )
}

fn payload(flags: usize, n: usize) -> String {
    let c = call(flags, n);
    let mut result = format!("{}:{}", hex(&c.summary), hex(&c.body));
    for (a, label) in c.actions {
        write!(result, "+{}:{}", a.name(), hex(&label)).unwrap();
    }
    for (k, v) in c.hints {
        let value = match v {
            Hint::Text(t) => hex(&t),
            Hint::Flag(b) => b.to_string(),
        };
        write!(result, "/{k}:{value}").unwrap();
    }
    result
}

fn list(values: &[u64]) -> String {
    values.iter().map(u64::to_string).collect::<Vec<_>>().join(",")
}

fn key(n: u64) -> Key {
    Key::new((n >= 2).then_some((n / 2) as i64), ["0", "1"][(n % 2) as usize])
}

fn offered(call: &Call) -> Vec<Action> {
    call.actions.iter().map(|(action, _)| *action).collect()
}

fn append(out: &mut String, u: Update) {
    for command in u.commands {
        match command {
            Command::Notify { ticket, replaces } => write!(out, "n{ticket}:{replaces}").unwrap(),
            Command::Close(id) => write!(out, "c{id}").unwrap(),
        }
    }
    for event in u.events {
        match event {
            Event::Delivered(t) => write!(out, "d{t}").unwrap(),
            Event::Response(t, Response::Opened) => write!(out, "o{t}").unwrap(),
            Event::Response(t, Response::Dismissed) => write!(out, "x{t}").unwrap(),
            Event::Response(t, Response::Replied(s)) => write!(out, "r{t}:{}", hex(&s)).unwrap(),
        }
    }
    if !u.superseded.is_empty() {
        let mut tickets = u.superseded;
        tickets.sort_unstable();
        write!(out, "s{}", list(&tickets)).unwrap();
    }
}

pub fn answer(line: &str) -> String {
    let mut store = Store::default();
    let mut out = String::new();
    for op in line.split_whitespace() {
        let (a, b) = op[1..].split_once(',').unwrap();
        let a = a.parse::<u64>().unwrap();
        let b = b.parse::<u32>().unwrap();
        let id = a as u32;
        let names = [a.to_string(), b.to_string()];
        let names = [names[0].as_str(), names[1].as_str()];
        match op.as_bytes()[0] {
            b't' => return payload(a as usize, b as usize),
            b'p' => {
                append(&mut out, store.post(key(a), &offered(&call(b as usize, 0))).unwrap());
            }
            b'a' => append(&mut out, store.acknowledge(a, b)),
            b'f' => append(&mut out, store.fail(a)),
            b'o' => append(&mut out, store.invoked(id, ["default", "dismiss", "inline-reply", "unknown"][b as usize])),
            b'r' => {
                let s = match b {
                    16 | 17 => "a".repeat(16384 + (b - 16) as usize),
                    _ => text(b as usize).into(),
                };
                append(&mut out, store.replied(id, &s));
            }
            b'c' => store.closed(id),
            b'l' => write!(out, "l{}", list(&store.server_lost())).unwrap(),
            b'm' => write!(out, "m{}", list(&store.remove_pending(&names))).unwrap(),
            b'd' => append(&mut out, store.remove_delivered(&names)),
            b'k' => {
                let cancel = store.cancel_pending(&names);
                write!(out, "k{}", list(&cancel.tickets)).unwrap();
                for (ticket, id) in cancel.banners {
                    write!(out, "b{ticket}:{id}").unwrap();
                }
            }
            _ => unreachable!(),
        }
        write!(out, "[{};{}]", list(&store.pending()), list(&store.delivered())).unwrap();
    }
    out
}
