use std::ops::Range;
use telegram_news_motion::{Edges, Pacing, ReadingMotion, Row, RowReach, ScrollSpeed, Step, Viewport};

fn bits(value: Option<f64>) -> String {
    match value {
        Some(x) if x.is_nan() => "n".into(),
        Some(x) => format!("{:x}", x.to_bits()),
        None => "-".into(),
    }
}

fn span(range: &Option<Range<f64>>) -> String {
    match range {
        Some(r) => format!("{},{}", bits(Some(r.start)), bits(Some(r.end))),
        None => "-,-".into(),
    }
}

fn action(step: Step) -> String {
    match step {
        Step::Hold => "h".into(),
        Step::Stop => "s".into(),
        Step::Run => "r".into(),
        Step::Place(p) => bits(Some(p)),
    }
}

fn row(key: i64) -> Row {
    let top = (key * 20) as f64;
    Row { key, top, bottom: top + 20.0 }
}

fn keys(order: Vec<i64>) -> String {
    order.iter().map(i64::to_string).collect::<Vec<_>>().join(",")
}

pub fn answer(line: &str) -> String {
    let mut fields = line.split_ascii_whitespace();
    let kind = fields.next().unwrap();
    let i: usize = fields.next().unwrap().parse().unwrap();
    let [x, y, h, d, t, shift] =
        std::array::from_fn(|_| f64::from_bits(u64::from_str_radix(fields.next().unwrap(), 16).unwrap()));
    let mut out = Vec::new();
    match kind {
        "L" => {
            let mut speed = ScrollSpeed::default();
            speed.sample(x, 0.0);
            speed.shift(shift);
            speed.sample(y, d);
            speed.sample(h, t);
            let mut p = Pacing::default();
            p.settle(d);
            p.republished(d, t);
            p.fill_cost = x;
            out.extend([
                bits(Some(speed.velocity(t))),
                bits(Some(speed.velocity(t + d))),
                speed.has_momentum(t).to_string(),
                bits(Some(p.republish_delay(t))),
                bits(Some(p.fill_delay(t))),
            ]);
            let mut edges = Edges::default();
            for now in [d, t, t + 0.05] {
                let shown = (!i.is_multiple_of(7)).then_some(i % 91..i % 91 + 10);
                out.push(
                    edges
                        .reached(x, y, shown, 100, now)
                        .map_or_else(|| "-".into(), |edge| format!("{edge:?}").to_lowercase()),
                );
            }
        }
        "M" => {
            let mut m = ReadingMotion::default();
            m.begin(0.0);
            if i.is_multiple_of(2) {
                out.push(action(m.move_to(y, x, h, d, 0.0)));
            }
            if !i.is_multiple_of(11) {
                out.push(action(m.track(y + shift, x, h, !i.is_multiple_of(5), t)));
            }
            if i % 4 == 1 {
                out.push(action(m.track(y, x, h, true, t)));
            }
            out.extend([bits(Some(m.kept(x + shift))), m.is_moved(x + shift).to_string()]);
            if i % 5 == 1 {
                out.push(bits(m.list_moved(shift, y - x, x)));
            }
            for k in 0..3 {
                let (next, runs) = m.step(
                    t + f64::from(k) / 60.0,
                    x + shift,
                    k == 0 && i.is_multiple_of(4),
                    !i.is_multiple_of(13),
                    || i.is_multiple_of(7).then_some(y),
                );
                out.extend([bits(next), runs.to_string()]);
                if next.is_some() {
                    m.placed = next;
                }
            }
        }
        "V" => {
            let v = Viewport::new(x, h, shift).unwrap();
            let mut r = RowReach::default();
            r.visible = v.visible();
            r.build = v.build();
            r.kept = v.kept(i.is_multiple_of(2));
            r.leads_down = shift >= 0.0;
            r.prepare(100.0..150.0, d);
            let placed = |s: &str| s.split(',').map(|k| row(k.parse().unwrap())).collect::<Vec<_>>();
            let lazy = placed(fields.next().unwrap());
            let stubbed = placed(fields.next().unwrap());
            let rows: Vec<_> = (0..32).map(row).collect();
            out.extend([
                span(&r.visible),
                span(&r.build),
                span(&r.kept),
                v.is_near(Row { key: 0, top: y, bottom: y + 20.0 }).to_string(),
                r.evicts(y, 20.0, t).to_string(),
                r.is_visible(y, 20.0).to_string(),
                r.is_outside_build(y, 20.0).to_string(),
                bits(Some(r.build_distance(y, 20.0))),
                keys(v.prefetch_order(&rows, |k| k % 4 != 0)),
                keys(v.fill_order(&lazy, &stubbed, |k| k == 10)),
            ]);
        }
        _ => unreachable!(),
    }
    out.join("|")
}
