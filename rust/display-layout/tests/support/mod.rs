use telegram_display_layout::{Frame, Layout, Monitor, Rect};

fn rect(words: &mut std::str::SplitWhitespace) -> Option<Rect> {
    let mut next = || words.next()?.parse::<i32>().ok();
    Some(Rect { left: next()?, top: next()?, right: next()?, bottom: next()? })
}

fn bits(words: &mut std::str::SplitWhitespace) -> Option<f64> {
    Some(f64::from_bits(u64::from_str_radix(words.next()?, 16).ok()?))
}

fn frame(value: Frame) -> String {
    format!("{:x} {:x} {:x} {:x}", value.x.to_bits(), value.y.to_bits(), value.width.to_bits(), value.height.to_bits())
}

pub fn answer(line: &str) -> Option<String> {
    let mut words = line.split_whitespace();
    let count: usize = words.next()?.parse().ok()?;
    let mut monitors = Vec::with_capacity(count);
    for _ in 0..count {
        let identifier = words.next()?;
        let bounds = rect(&mut words)?;
        let work_area = (words.next()? == "1").then(|| rect(&mut words)).flatten();
        let scale = bits(&mut words)?;
        let refresh_rate = bits(&mut words)?;
        let is_primary = words.next()? == "1";
        monitors.push(Monitor { identifier, bounds, work_area, scale, refresh_rate, is_primary });
    }
    let Some(layout) = Layout::new(&monitors) else { return Some("refused".into()) };
    let mut out = String::new();
    for screen in layout.screens() {
        out += &format!(
            "[{} {} {} {} {}]",
            monitors[screen.source].identifier,
            screen.id,
            frame(screen.frame),
            frame(screen.visible),
            screen.frames_per_second
        );
    }
    for _ in 0..4 {
        let window = rect(&mut words)?;
        let (x, y) = (words.next()?.parse().ok()?, words.next()?.parse().ok()?);
        let screen = layout.screen_of(window).map_or(-1, |at| at as i64);
        let area = layout.frame_of(window).map_or_else(|| "-".into(), frame);
        let point =
            layout.location(x, y).map_or_else(|| "-".into(), |(x, y)| format!("{:x} {:x}", x.to_bits(), y.to_bits()));
        out += &format!(" {screen} {area} {point};");
    }
    Some(out)
}
