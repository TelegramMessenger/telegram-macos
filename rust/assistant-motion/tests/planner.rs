use std::fmt::Write as _;
use telegram_assistant_motion::{
    Clip, Pose, Position, Run, Scene, Style, exit, frame_count, loop_runs, program, sample,
};

const STYLES: [Style; 3] = [Style::Blue, Style::Clear, Style::Yellow];
const SCENES: [Scene; 3] = [Scene::Chat, Scene::Laptop, Scene::Detective];
const POSES: [Pose; 4] = [Pose::Rest, Pose::Chat, Pose::Laptop, Pose::Detective];

fn number(clip: Clip) -> usize {
    let style = STYLES.iter().position(|&value| value == clip.style).unwrap();
    style * 3 + SCENES.iter().position(|&value| value == clip.scene).unwrap()
}

fn write_runs(out: &mut String, runs: &[Run]) {
    write!(out, " {}", runs.len()).unwrap();
    for run in runs {
        let rate = run.rate.to_bits();
        write!(out, " {},{},{},{rate:016x}", number(run.clip), run.range.start, run.range.end).unwrap();
    }
}

#[test]
fn answers_as_swift_recorded_them() {
    let mut count = 0;
    for row in include_str!("planner.txt").lines() {
        let (line, expected) = row.split_once('|').unwrap();
        let words: Vec<&str> = line.split(' ').collect();
        let value = |at: usize| words[at].parse::<usize>().unwrap();
        let clip = Clip { style: STYLES[value(2) / 3], scene: SCENES[value(2) % 3] };
        let position = Position { clip, index: words[3].parse().unwrap() };
        let mut out = String::new();
        match words[0] {
            "sample" => write!(out, "{} {}", frame_count(clip), sample(clip, position.index)).unwrap(),
            "loop" => write_runs(&mut out, &loop_runs(clip)),
            "exit" => write_runs(&mut out, &exit(position, f64::from_bits(u64::from_str_radix(words[4], 16).unwrap()))),
            _ => {
                let from = (words[1] == "1").then_some(position);
                let answer = program(from, STYLES[value(5)], POSES[value(6)]);
                write_runs(&mut out, &answer.runs);
                write_runs(&mut out, &answer.loop_runs);
            }
        }
        assert_eq!(out, expected, "{line}");
        count += 1;
    }
    assert!(count > 100, "{count}");
}
