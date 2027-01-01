use telegram_video_trim::{Effect, Rect, Timeline, mapped_run};

fn bits(x: f64) -> String {
    format!("{:x}", x.to_bits())
}

fn emit(out: &mut Vec<String>, effects: Vec<Effect>) {
    for effect in effects {
        match effect {
            Effect::BeginTrim => out.push("B".into()),
            Effect::Trim { start, end, right } => {
                out.extend([if right { "R" } else { "L" }.into(), bits(start), bits(end)])
            }
            Effect::EndTrim => out.push("E".into()),
            Effect::BeginSeek => out.push("S".into()),
            Effect::Seek(x) => out.extend(["s".into(), bits(x)]),
            Effect::EndSeek => out.push("e".into()),
            Effect::SelectTrack => out.push("T".into()),
            Effect::MoveTrack(dx) => out.extend(["M".into(), bits(dx)]),
        }
    }
    out.push("/".into());
}

#[test]
fn swift_timelines() {
    for case in include_str!("swift.txt").lines() {
        let mut fields = case.split('|');
        let input = fields.next().unwrap();
        let data: Vec<_> = input
            .split_whitespace()
            .map(|s| s.parse::<i32>().unwrap())
            .collect();
        let d = |i: usize| f64::from(data[i]) / 10.;
        let flags = data[2];
        let mut m = Timeline::default();
        m.set_enabled(flags & 16 == 0);
        m.width = d(0);
        m.height = d(1);
        m.collapsed = flags & 1 != 0;
        m.story = flags & 2 != 0;
        m.trimming = flags & 4 == 0;
        m.movable = flags & 8 != 0;
        m.minimum = d(3);
        m.maximum = (d(4) >= 0.).then(|| d(4));
        m.update(d(5), d(6), d(7), d(8));
        let mut out = Vec::new();
        if let Some(t) = m.thumbnails(d(9), d(10), d(11)) {
            out.extend([
                t.count.to_string(),
                bits(t.width),
                bits(t.height),
                bits(t.pixel_width),
                bits(t.pixel_height),
            ]);
        } else {
            out.push("-".into());
        }
        let op = data[16];
        emit(&mut out, m.press(d(12)));
        emit(&mut out, m.move_by(d(13)));
        if op & 1 != 0 {
            m.update(m.duration, 0., m.duration, 1.);
        }
        if op & 2 != 0 {
            m.set_enabled(false);
        }
        emit(&mut out, m.move_by(d(14)));
        if op & 4 == 0 {
            emit(&mut out, m.release(d(15)));
        }
        if op & 8 != 0 {
            emit(&mut out, m.step(op & 16 != 0));
        }
        emit(&mut out, m.activate());
        let l = m.layout();
        out.extend([
            bits(m.start),
            bits(m.end),
            bits(m.position),
            l.color.into(),
            u8::from(l.shows_frame).to_string(),
        ]);
        let rect = |r: Rect| [r.x, r.y, r.width, r.height].map(bits);
        for r in [l.strip, l.frame, l.left_handle, l.right_handle] {
            out.extend(rect(r));
        }
        out.extend(
            [
                l.curtain_left_width,
                l.curtain_right_x,
                l.curtain_right_width,
                l.left_grip_x,
                l.right_grip_x,
                l.grip_y,
            ]
            .map(bits),
        );
        let (head, hidden) = m.playhead(
            m.position,
            Some(Rect {
                x: 20.,
                y: -10.,
                width: 100.,
                height: 90.,
            }),
        );
        out.extend(rect(head));
        out.push(u8::from(hidden).to_string());
        let (a, b, c) = mapped_run(m.position, m.duration, d(13), m.start, m.end);
        out.extend([a, b, c].map(bits));
        assert_eq!(out.join(" "), fields.next().unwrap(), "{input}");
        assert_eq!(l.path, fields.next().unwrap(), "{input}");
    }
}

#[test]
fn clicking_a_handle_after_resize_keeps_the_cut() {
    let mut m = Timeline::default();
    m.width = 688.;
    m.update(166., 0., 166., 0.);
    for (x, dx) in [(6., 4.), (682., -4.)] {
        assert_eq!(m.press(x), [Effect::BeginTrim]);
        m.move_by(dx);
        assert_eq!(m.release(x + dx), [Effect::EndTrim]);
    }
    assert_eq!((m.start, m.end), (1., 165.));

    m.width = 439.;
    for x in [8.5, 430.5] {
        assert_eq!(m.press(x), [Effect::BeginTrim]);
        assert_eq!(m.release(x), [Effect::EndTrim]);
        assert_eq!((m.start, m.end), (1., 165.));
    }
    for (x, dx) in [(8.5, -1.), (430.5, 1.)] {
        m.press(x);
        m.move_by(dx);
        m.release(x + dx);
    }
    assert_eq!((m.start, m.end), (0., 166.));
}

#[test]
fn thumbnail_limits() {
    let mut m = Timeline::default();
    assert!(m.thumbnails(1., 1., 1.).is_none());
    m.width = 2048.;
    assert_eq!(m.thumbnails(9., 16., 1.).unwrap().count, 64);
    assert_eq!(m.thumbnails(1., 1., 102.4).unwrap().pixel_width, 4096.);
    assert!(m.thumbnails(1., 1., 102.5).is_none());
    assert!(m.thumbnails(52., 1., 2.).is_none());
    assert!(m.thumbnails(1., 1., f64::NAN).is_none());
}

#[test]
fn an_unknown_time_counts_as_the_start() {
    let mut m = Timeline::default();
    m.width = 375.;
    m.update(60., f64::NAN, 60., f64::NAN);
    assert_eq!(m.layout().frame.x, 0.);
    assert_eq!(m.playhead(f64::NAN, None).0.x, 362.);
    assert_eq!(m.value(f64::NAN), 0.);
}

#[test]
fn collapsed_strip_and_timeline_insets() {
    let mut timeline = Timeline::default();
    timeline.width = 400.;
    timeline.height = 48.;
    timeline.update(10., 0., 10., 0.);
    assert_eq!(
        timeline.layout().strip,
        Rect {
            x: 0.,
            y: 4.,
            width: 400.,
            height: 40.
        }
    );
    assert_eq!(timeline.x(0.), 12.);
    assert_eq!(timeline.x(10.) - timeline.x(0.), 376.);
    timeline.collapsed = true;
    assert_eq!(
        timeline.layout().strip,
        Rect {
            x: 0.,
            y: 2.,
            width: 400.,
            height: 44.
        }
    );
}
