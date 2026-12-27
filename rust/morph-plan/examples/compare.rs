use std::fmt::Write;
use telegram_morph_plan::{Plan, Rect, Spring, State};

pub fn answer(line: &str) -> String {
    let mut words = line.split_ascii_whitespace();
    let kind = words.next().expect("a kind");
    let numbers: Vec<f64> = words.map(|word| f64::from_bits(u64::from_str_radix(word, 16).expect("bits"))).collect();
    let mut out = String::new();
    let mut put = |values: &[f64]| {
        for &value in values {
            if value.is_nan() {
                out.push_str(" nan");
            } else {
                write!(out, " {:x}", value.to_bits()).expect("written");
            }
        }
    };
    if kind == "s" {
        let spring = Spring { omega: numbers[0], damping: numbers[1] };
        let (x, v) = spring.solve(numbers[2], numbers[3], numbers[4]);
        put(&[x, v, spring.settling_time(numbers[3], numbers[4], numbers[5])]);
        return out;
    }
    let part = |at: usize| State::from_values(std::array::from_fn(|index| numbers[at + index]));
    let rect = Rect { x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3] };
    let from = if kind == "r" { State::from_rect(rect, numbers[4], numbers[5]) } else { part(0) };
    let plan = Plan::new(from, part(6), part(12), numbers[18] > 0.0);
    let t = numbers[19];
    put(&from.values());
    put(&[plan.duration]);
    put(&plan.state(t).values());
    put(&plan.velocity(t).values());
    let shape = plan.state(t).rect();
    put(&[shape.x, shape.y, shape.width, shape.height, plan.state(t).corner_radius()]);
    let times = plan.times();
    put(&[times.len() as f64, times[times.len() - 1], times[times.len() / 2]]);
    out
}

#[allow(dead_code)]
fn main() {
    let text = std::io::read_to_string(std::io::stdin()).expect("lines");
    for line in text.lines() {
        println!("{}", answer(line));
    }
}
