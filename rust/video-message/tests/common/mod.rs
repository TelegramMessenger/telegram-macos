use std::fmt::Write;
use telegram_video_message::{Effect, Event, Machine, Take};

fn effect(e: Effect, out: &mut String, last: &mut i64) {
    match e {
        Effect::OpenCapture => out.push('o'),
        Effect::CloseCapture => out.push('c'),
        Effect::Begin(p) => write!(out, "b{p}").unwrap(),
        Effect::End => out.push('e'),
        Effect::Join { id, paths, range, path } => {
            *last = id;
            let r = range.map_or_else(|| "-".into(), |r| format!("{},{}", r.start.to_bits(), r.end.to_bits()));
            write!(out, "j{id}:{}:{r}:{path}", paths.join(",")).unwrap()
        }
        Effect::AbandonJoin => out.push('a'),
        Effect::Publish(p) => write!(out, "p{}", p as u8).unwrap(),
        Effect::NotStored { seconds, sent } => write!(
            out,
            "n{}{}",
            seconds.map_or_else(|| "-".into(), |s| s.to_bits().to_string()),
            if sent { 'y' } else { 'n' }
        )
        .unwrap(),
        Effect::Remove(ps) => write!(out, "r{}", ps.join(",")).unwrap(),
    }
}

pub fn answer(i: usize) -> String {
    use Event::*;
    let paths = ["a", "b", "é", "e\u{301}", "👩‍👩‍👧‍👦", "עברית", "\r\n", ""];
    let times =
        [0., -0., 0.499, 0.5, 1., 2., 59.5, 60., 61., f64::NAN, f64::INFINITY, f64::NEG_INFINITY, -1., f64::MAX];
    let mut m = Machine::new("a");
    let mut state = i as u64 + 1;
    let mut next = |count: usize| {
        state = state.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (state >> 33) as usize % count
    };
    let mut last = 0;
    let mut out = String::new();
    let prefix = i % 14;
    for j in 0..prefix + 1 + next(16) {
        let p = paths[next(paths.len())];
        let s = times[next(times.len())];
        let e = if j < prefix {
            match j {
                0 => Start,
                1 => Ready,
                2 | 7 => Prepared,
                3 => Elapsed(1.),
                4 | 8 => Pause,
                5 | 9 => Ended(1.),
                6 => Resume("b"),
                10 => Joined(1, Some(Take { path: "ab".into(), seconds: 2. })),
                11 => Trim(0.0..1.0, "t"),
                _ => Joined(2, Some(Take { path: "t".into(), seconds: 1. })),
            }
        } else {
            match next(17) {
                0 => Start,
                1 => Ready,
                2 => Prepared,
                3 | 4 => Elapsed(s),
                5 | 6 => Ended(s),
                7 => Joined(last, Some(Take { path: p.into(), seconds: s })),
                8 => Joined(next(4) as i64, None),
                9 => Pause,
                10 => Resume(p),
                11 => Trim(0.0..next(4) as f64, p),
                12 => Stop,
                13 => Cancel,
                14 => DeviceLost,
                15 => Failure,
                _ => Joined(last, None),
            }
        };
        let effects = m.handle(e);
        write!(out, "|{}", m.phase() as u8).unwrap();
        for (k, e) in effects.into_iter().enumerate() {
            if k != 0 {
                out.push(';')
            }
            effect(e, &mut out, &mut last)
        }
    }
    let result = m.result().map_or_else(|| "-".into(), |t| format!("{}:{}", t.path, t.seconds.to_bits()));
    write!(
        out,
        "|{result}|{}|{}|{}|{}|{}",
        m.files().join(","),
        m.completed().to_bits(),
        m.total().to_bits(),
        if m.original_take() { 'y' } else { 'n' },
        if m.trimming() { 'y' } else { 'n' }
    )
    .unwrap();
    out.replace("\r\n", "~")
}
