use telegram_qr_placement::*;

pub fn answer(line: &str) -> String {
    let a: Vec<_> = line.split_whitespace().map(|w| f64::from_bits(u64::from_str_radix(w, 16).unwrap())).collect();
    let screen = [a[0], a[1]];
    let size = [a[2], a[3]];
    let canvas = Canvas { size: [a[4], a[5]], scale: a[6] };
    let p = [a[7], a[8]];
    let t = a[9];
    let r = Rect::screen(screen, size, a[6] > 1.0);
    let c = r.export(canvas.size, size, screen);
    let q = c.map(p, &r);
    let mut tilt = Tilt::default();
    tilt.point(Some(p), screen);
    let v = tilt.step();
    let mut drag = Drag::default();
    let mut pan = Pan::default();
    drag.move_to([0.0; 2], false, 0.0, &mut pan);
    drag.move_to(p, false, 0.02, &mut pan);
    drag.move_to(p, true, a[10], &mut pan);
    let mut d = Drift::default();
    for time in [0.0, a[10]] {
        let sample = Sample { time, path: d.path(time), flow: d.flow(time, v) };
        d.record(sample);
    }
    let sample = d.sample(t);
    [
        r.origin,
        c.origin,
        c.size,
        q,
        canvas.pixels(),
        v,
        pan.offset(t),
        pan.stretch(t),
        [u8::from(pan.is_active(t)) as f64, sample.time],
        sample.path,
        sample.flow,
    ]
    .into_iter()
    .flatten()
    .map(|x| if x.is_nan() { "nan".into() } else { format!("{:x}", x.to_bits()) })
    .collect::<Vec<_>>()
    .join(" ")
}
