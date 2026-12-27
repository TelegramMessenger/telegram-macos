#![forbid(unsafe_code)]

use std::fmt::Write as _;
use std::hint::black_box;
use std::io::Read as _;
use std::time::Instant;
use telegram_assistant_motion::{
    Clip, Pose, Position, Run, Scene, Style, exit, frame_count, loop_runs, program, sample,
};

const STYLES: [Style; 3] = [Style::Blue, Style::Clear, Style::Yellow];
const SCENES: [Scene; 3] = [Scene::Chat, Scene::Laptop, Scene::Detective];
const POSES: [Pose; 4] = [Pose::Rest, Pose::Chat, Pose::Laptop, Pose::Detective];

fn number(clip: Clip) -> usize {
    let style = STYLES.iter().position(|&value| value == clip.style).unwrap_or(0);
    style * 3 + SCENES.iter().position(|&value| value == clip.scene).unwrap_or(0)
}

fn write_runs(out: &mut String, runs: &[Run]) {
    let _ = write!(out, " {}", runs.len());
    for run in runs {
        let rate = run.rate.to_bits();
        let _ = write!(out, " {},{},{},{rate:016x}", number(run.clip), run.range.start, run.range.end);
    }
}

fn answer(line: &str, out: &mut String) {
    let mut words = line.split(' ');
    let mut next = || words.next().expect("word");
    let kind = next();
    let has_position = next() == "1";
    let clip: usize = next().parse().expect("clip");
    let index: i64 = next().parse().expect("index");
    let rate = f64::from_bits(u64::from_str_radix(next(), 16).expect("rate"));
    let style = STYLES[next().parse::<usize>().expect("style")];
    let pose = POSES[next().parse::<usize>().expect("pose")];
    let clip = Clip { style: STYLES[clip / 3], scene: SCENES[clip % 3] };
    let position = Position { clip, index };
    match kind {
        "sample" => {
            let _ = write!(out, "{} {}", frame_count(clip), sample(clip, index));
        }
        "loop" => write_runs(out, &loop_runs(clip)),
        "exit" => write_runs(out, &exit(position, rate)),
        _ => {
            let value = program(has_position.then_some(position), style, pose);
            write_runs(out, &value.runs);
            write_runs(out, &value.loop_runs);
        }
    }
    out.push('\n');
}

fn bench(kind: &str, rounds: i64) {
    let start = Instant::now();
    let mut total = 0i64;
    for round in 0..rounds {
        let clip = Clip { style: STYLES[(round % 3) as usize], scene: SCENES[(round % 3) as usize] };
        let position = Position { clip, index: black_box(round % 620) };
        if kind == "sample" {
            total += sample(position.clip, position.index);
        } else {
            let pose = POSES[(round % 4) as usize];
            let value = program(Some(position), STYLES[(round / 7 % 3) as usize], pose);
            for run in value.runs.iter().chain(&value.loop_runs) {
                total += run.range.end - run.range.start;
            }
        }
    }
    println!("{:.3} {total}", start.elapsed().as_secs_f64() * 1000.0);
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.len() == 2 {
        return bench(&args[0], args[1].parse().expect("rounds"));
    }
    let mut input = String::new();
    std::io::stdin().read_to_string(&mut input).expect("input");
    let mut out = String::new();
    for line in input.lines() {
        answer(line, &mut out);
    }
    print!("{out}");
}
