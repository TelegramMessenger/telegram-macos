use std::fmt::Write;
use telegram_assistant_rules::*;

pub fn answer(mut state: u32) -> String {
    let edge = state as usize % 5;
    let texts = ["", " ", "/run", "/\u{301}", "/\u{200d}", "é", "e\u{301}", "אב", "👩‍💻", "\r\n", "a\u{200b}", "مرحبا"];
    let times = [-0.0, 0., 19.99, 20., 59.9, 60., 3725., -42., 1e11];
    let mut draw = |n: usize| {
        state = state.wrapping_mul(1664525).wrapping_add(1013904223);
        (state >> 8) as usize % n
    };
    let mut rows = vec![];
    let mut parts = vec![];
    let mut live = LiveTranscript::default();
    let mut out = String::new();
    for i in 0..draw(9) {
        let text = texts[draw(texts.len())];
        let order = draw(5) as i32;
        let plan = draw(8) == 1;
        let file = draw(8) == 1;
        let attempted = draw(2) == 1;
        let after = draw(8) as Key;
        let turn = (draw(2) == 1).then_some(i as Key);
        let change = (draw(5) == 1).then_some(Change { revision: 0, text: Some(text) });
        let native = (draw(2) == 1).then_some(Native { after, turn, change });
        let id = i as i32 + 1;
        rows.push(Record {
            id,
            text,
            delivery: Some(Delivery { token: order as Key, order, plan, file, attempted, native }),
        });
        let start = times[draw(times.len())];
        let name = texts[draw(texts.len())];
        parts.push(Part { start, speaker: (draw(2) == 1).then(|| name.into()), text: text.into() });
        let line = live.next(text, name, start, [start, f64::NAN, f64::INFINITY, f64::NEG_INFINITY, f64::MAX][edge]);
        write!(out, "{}", line.id.unwrap_or(0)).unwrap();
        live.shown(line, id);
    }
    let available = draw(8) != 0;
    let compact = draw(5) == 0;
    let answering = draw(2) == 1;
    let checks = draw(2) == 1;
    let parent = (draw(2) == 1).then_some(9);
    let step = Outbox::default().step(&rows, available, compact, answering, checks, || parent);
    match step {
        Step::Wait => out.push('w'),
        Step::Change(id, t, _) => write!(out, "c{id}:{t}").unwrap(),
        Step::Offer(id, a) => write!(out, "o{id}:{a}").unwrap(),
        Step::Check(t) => write!(out, "kt{t}").unwrap(),
        Step::Deliver => out.push('d'),
    }
    let shown = texts[draw(texts.len())];
    let prefix = if draw(2) == 1 { shown } else { texts[draw(texts.len())] };
    let reply = format!("{prefix}{}", texts[draw(texts.len())]);
    for edit in Answer::new(0., None, None, None, shown).finish(&reply, None, 1) {
        match edit {
            Edit::Answer(text, ..) => write!(out, "|{text}").unwrap(),
            Edit::Announce => out.push('!'),
            _ => {}
        }
    }
    out.push('|');
    out.push_str(&transcript(&parts).unwrap());
    out.bytes().map(|b| format!("{b:x}")).collect::<Vec<_>>().join(".")
}
