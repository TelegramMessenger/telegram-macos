mod support;

use std::{env, fs};
use support::answer::answer;
use support::cases::{Case, random, recorded};
use support::documents::DOCUMENTS;
use support::recorded::compare;
use telegram_svg::{Command, Playback, prepare, prepared_size};

const ANSWERS: &str = include_str!("answers.txt");
const ANSWERS_WITH_ANGLES: &str = include_str!("angles.txt");

fn uses_angles(case: &Case) -> bool {
    let is_before_a_number = |rest: &[u8]| {
        let next = rest.iter().find(|&&byte| !matches!(byte, b' ' | b',' | 9..=13));
        next.is_some_and(|byte| matches!(byte, b'0'..=b'9' | b'+' | b'-' | b'.' | b'e' | b'E'))
    };
    let arcs = (1..case.data.len()).filter(|&index| case.data[index - 1] | 32 == b'a');
    case.data.windows(4).any(|word| word == b"rota" || word == b"skew")
        || arcs.into_iter().any(|index| is_before_a_number(&case.data[index..]))
}

#[test]
fn answers_are_those_of_the_swift_version() {
    let compared = compare(ANSWERS, recorded(), uses_angles, answer);
    assert!(compared > 3000, "{compared}");
}

fn is_near(command: &Command, expected: &Command) -> bool {
    let are_near = |values: &[f32], expected: &[f32]| {
        values.iter().zip(expected).all(|(value, expected)| (value - expected).abs() < 1e-3)
    };
    match (command, expected) {
        (Command::Move(point), Command::Move(expected)) => are_near(point, expected),
        (Command::Line(point), Command::Line(expected)) => are_near(point, expected),
        (Command::Curve(curve), Command::Curve(expected)) => are_near(curve, expected),
        _ => command == expected,
    }
}

#[test]
fn shapes_with_angles_are_near_those_of_the_swift_version() {
    for line in ANSWERS_WITH_ANGLES.lines() {
        let (index, digits) = line.split_once(' ').expect("an index and bytes");
        let digits: Vec<u8> =
            digits.trim().bytes().map(|digit| char::from(digit).to_digit(16).expect("a digit") as u8).collect();
        let expected: Vec<u8> = digits.chunks(2).map(|pair| pair[0] << 4 | pair[1]).collect();
        let document = DOCUMENTS[index.parse::<usize>().expect("an index")];
        let prepared = prepare(document.as_bytes(), None).expect("a picture");
        assert_eq!((prepared.len(), prepared_size(&prepared)), (expected.len(), prepared_size(&expected)));
        let commands: Vec<Command> = Playback::new(&prepared).expect("a size").collect();
        let expected: Vec<Command> = Playback::new(&expected).expect("a size").collect();
        assert_eq!(commands.len(), expected.len());
        for (command, expected) in commands.iter().zip(&expected) {
            assert!(is_near(command, expected), "{index}: {command:?} {expected:?}");
        }
    }
}

#[test]
fn what_is_prepared_can_be_played() {
    let mut played = 0;
    for case in random(1, 4000) {
        let Ok(prepared) = prepare(&case.data, None) else {
            continue;
        };
        let mut playback = Playback::new(&prepared).expect("a size");
        let commands = playback.by_ref().count();
        if prepared_size(&prepared).is_some() {
            assert!(playback.is_at_end());
            played += usize::from(commands > 0);
        }
    }
    assert!(played > 500, "{played}");
}

#[test]
#[ignore = "writes the cases for the Swift version to the file named by SVG_CASES"]
fn write_the_cases() {
    let path = env::var_os("SVG_CASES").expect("SVG_CASES names a file");
    let cases: Vec<u8> = recorded().iter().flat_map(|(_, cases)| cases).flat_map(|case| case.frame()).collect();
    fs::write(path, cases).expect("the cases are written");
}
