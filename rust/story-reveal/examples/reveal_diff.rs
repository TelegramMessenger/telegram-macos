use std::io::{BufRead, BufWriter, Write};
use std::time::Instant;
use telegram_story_reveal::{Axis, Decision, Input, Momentum, Phase, Presentation, StoryReveal};

fn number(field: &str) -> f64 {
    f64::from_bits(u64::from_str_radix(field, 16).unwrap_or(0))
}

fn bits(value: f64) -> String {
    if value.is_nan() { " nan".to_owned() } else { format!(" {:x}", value.to_bits()) }
}

#[derive(Clone, Copy)]
enum Op {
    Handle(Input, f64),
    Scroll(f64, f64),
    Set(bool, bool, f64),
    Finish(f64),
    Advance(f64),
    Enable(bool),
    Take,
    Stop,
}

fn op(text: &str) -> Option<Op> {
    let f: Vec<&str> = text.split(' ').collect();
    let flag = |i: usize| f[i] == "1";
    let phases =
        [Phase::None, Phase::MayBegin, Phase::Began, Phase::Changed, Phase::Stationary, Phase::Ended, Phase::Cancelled];
    let momenta = [Momentum::None, Momentum::Began, Momentum::Changed, Momentum::Ended];
    Some(match f[0] {
        "h" => Op::Handle(
            Input {
                phase: phases[f[1].parse::<usize>().ok()?],
                momentum: momenta[f[2].parse::<usize>().ok()?],
                delta_x: number(f[3]),
                delta_y: number(f[4]),
                precise: flag(5),
                time: number(f[6]),
            },
            number(f[7]),
        ),
        "s" => Op::Scroll(number(f[1]), number(f[2])),
        "r" => Op::Set(flag(1), flag(2), number(f[3])),
        "f" => Op::Finish(number(f[1])),
        "a" => Op::Advance(number(f[1])),
        "e" => Op::Enable(flag(1)),
        "t" => Op::Take,
        _ => Op::Stop,
    })
}

fn apply(model: &mut StoryReveal, op: Op) -> String {
    match op {
        Op::Handle(input, offset) => u8::from(model.handle(input, offset) == Decision::Consumed).to_string(),
        Op::Scroll(offset, time) => {
            model.table_did_scroll(offset, time);
            String::new()
        }
        Op::Set(revealed, animated, time) => {
            model.set_revealed(revealed, animated, time);
            String::new()
        }
        Op::Finish(time) => {
            model.finish_if_partial(time);
            String::new()
        }
        Op::Advance(time) => u8::from(model.advance(time)).to_string(),
        Op::Enable(enabled) => {
            model.set_enabled(enabled);
            String::new()
        }
        Op::Take => model.take_table_delta().map_or("-".to_owned(), bits),
        Op::Stop => {
            model.stop_glide();
            String::new()
        }
    }
}

fn state(model: &StoryReveal, out: &mut String) {
    out.push_str(&bits(model.fraction()));
    match model.spring() {
        Some(s) => [s.omega, s.target, s.from, s.velocity, s.start].iter().for_each(|v| out.push_str(&bits(*v))),
        None => out.push_str(" -"),
    }
    match model.glide() {
        Some(g) => [g.start, g.from_fraction, g.from_offset, g.speed, g.duration()]
            .iter()
            .for_each(|v| out.push_str(&bits(*v))),
        None => out.push_str(" -"),
    }
    out.push_str(&bits(model.glide_offset()));
    out.push_str(&bits(model.pending_table_delta()));
    out.push_str(&model.caught_target().map_or(" -".to_owned(), bits));
    out.push_str(&bits(model.last_time()));
    let axis = match model.axis() {
        Axis::Undecided => 0,
        Axis::Vertical => 1,
        Axis::Horizontal => 2,
    };
    out.push_str(&format!(" {axis} {} {}", u8::from(model.drives_header()), model.sample_count()));
    match model.presentation() {
        Presentation::Revealed => out.push_str(" R"),
        Presentation::Concealed => out.push_str(" C"),
        Presentation::Moving { fraction, opening, tracking } => {
            out.push_str(&format!(" M{} {} {}", bits(fraction), u8::from(opening), u8::from(tracking)))
        }
    }
}

/// The state after each event of one line, as compare.py writes it.
pub fn replay(line: &str) -> String {
    let mut parts = line.split(';');
    let start = parts.next().unwrap_or("00");
    let mut model = StoryReveal::new(start.starts_with('1'), start.ends_with('1'));
    let mut text = String::new();
    for one in parts.filter_map(op) {
        text.push_str(&apply(&mut model, one));
        state(&model, &mut text);
        text.push(';');
    }
    text
}

fn main() {
    let bench = std::env::args().any(|argument| argument == "bench");
    let mut out = BufWriter::new(std::io::stdout().lock());
    for line in std::io::stdin().lock().lines().map_while(Result::ok) {
        let mut parts = line.split(';');
        let start = parts.next().unwrap_or("00");
        let new = || StoryReveal::new(start.starts_with('1'), start.ends_with('1'));
        let ops: Vec<Op> = parts.filter_map(op).collect();
        if bench {
            let reps = (100_000 / (ops.len() + 1)).max(1);
            let mut times: Vec<f64> = (0..15)
                .map(|_| {
                    let start = Instant::now();
                    for _ in 0..reps {
                        let mut model = new();
                        for one in std::hint::black_box(&ops) {
                            match *one {
                                Op::Handle(input, offset) => {
                                    std::hint::black_box(model.handle(input, offset));
                                }
                                Op::Advance(time) => {
                                    model.advance(time);
                                }
                                other => {
                                    apply(&mut model, other);
                                }
                            }
                        }
                        std::hint::black_box(model.fraction());
                    }
                    start.elapsed().as_secs_f64() * 1e6 / reps as f64
                })
                .collect();
            times.sort_by(f64::total_cmp);
            let _ = writeln!(out, "{:.3}", times[7]);
            continue;
        }
        let _ = writeln!(out, "{}", replay(&line));
    }
}
