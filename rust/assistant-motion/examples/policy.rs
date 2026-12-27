use std::error::Error;
use std::fs;
use std::io::{Write, stdout};

use telegram_assistant_motion::{
    Click, Decision, Pace, Pacer, Point, Rect, Source, Viewport, decide, display_rate, moved_location, screen_frame,
    screen_point,
};

fn rect(v: &[f64]) -> Rect {
    Rect::new(v[0], v[1], v[2], v[3])
}

fn pace(value: Option<Pace>) -> f64 {
    value.map_or(-1.0, |pace| pace as u8 as f64)
}

fn answer(c: &[f64; 24], pacer: &mut Pacer) -> [f64; 8] {
    let mut out = [0.0; 8];
    let mut put = |values: &[f64]| out[..values.len()].copy_from_slice(values);
    let point = |at: usize| Point::new(c[at], c[at + 1]);
    match c[0] as u8 {
        0 => {
            let found = screen_point(point(1), c[3]);
            put(&[found.x, found.y]);
        }
        1 => {
            if let Some(found) = moved_location(point(1), point(3), rect(&c[5..9])) {
                put(&[1.0, found.x, found.y]);
            }
        }
        2 => {
            let shields = [rect(&c[9..13]), rect(&c[13..17])];
            let popups = [rect(&c[18..22])];
            let click = Click {
                source: [Source::MainWindow, Source::OtherApp, Source::Overlay][c[1] as usize],
                point: point(2),
                panel: (c[4] != 0.0).then(|| rect(&c[5..9])),
                shields: &shields[..c[17] as usize],
                popups: &popups[..c[22] as usize],
                hits_panel: c[23] as u8 & 1 != 0,
                opening: c[23] as u8 & 2 != 0,
                modal: c[23] as u8 & 4 != 0,
            };
            match decide(&click) {
                Decision::Pass => put(&[0.0]),
                Decision::Keep { redispatch } => put(&[1.0, f64::from(redispatch)]),
                Decision::DismissPopups => put(&[2.0]),
                Decision::Close { swallow } => put(&[3.0, f64::from(swallow)]),
            }
        }
        3 => {
            let rate = c[1] as i64;
            let selected = Pace::select(c[2] != 0.0, c[3] != 0.0);
            let intervals = [Pace::Full, Pace::Calm, Pace::Paused].map(|pace| pace.interval(rate).unwrap_or(-1.0));
            put(&[pace(Some(selected)), display_rate((c[4] != 0.0).then_some(rate)) as f64]);
            out[2..5].copy_from_slice(&intervals);
        }
        4 => {
            let changed = pacer.update(c[1] != 0.0, c[2] != 0.0, c[3]);
            put(&[pace(changed), pace(Some(pacer.pace()))]);
        }
        5 => {
            let changed = pacer.wake();
            put(&[f64::from(changed), pace(Some(pacer.pace()))]);
        }
        6 => {
            let state = Viewport {
                space: rect(&c[1..5]),
                bubble_center: point(5),
                soap: c[7] != 0.0,
                panel: (c[8] != 0.0).then(|| rect(&c[9..13])),
                animating: c[13] != 0.0,
            };
            let found = state.rect();
            put(&[found.x, found.y, found.width, found.height]);
        }
        _ => {
            let found = screen_frame(rect(&c[1..5]), rect(&c[5..9]), c[9] != 0.0);
            put(&[found.x, found.y, found.width, found.height]);
        }
    }
    out.map(|value| if value.is_nan() { f64::NAN } else { value })
}

fn main() -> Result<(), Box<dyn Error>> {
    let path = std::env::args().nth(1).ok_or("policy FILE")?;
    let data = fs::read(path)?;
    let numbers: Vec<f64> = data.as_chunks::<8>().0.iter().map(|bytes| f64::from_le_bytes(*bytes)).collect();
    let mut pacer = Pacer::default();
    let mut output = stdout().lock();
    for case in numbers.as_chunks::<24>().0 {
        for value in answer(case, &mut pacer) {
            output.write_all(&value.to_le_bytes())?;
        }
    }
    Ok(())
}
