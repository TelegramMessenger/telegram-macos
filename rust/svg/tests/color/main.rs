mod answer;
mod cases;
mod documents;
mod looks;
#[path = "../support/random.rs"]
mod random;
#[path = "../support/recorded.rs"]
mod support;

use answer::answer;
use cases::{Case, recorded};
use std::{env, fs};
use support::compare;
use telegram_svg::color::{Name, Tree};

const ANSWERS: &str = include_str!("answers.txt");

fn uses_angles(case: &Case) -> bool {
    let Ok(tree) = Tree::read(case.data.clone()) else {
        return false;
    };
    let has_angle = |value: &[u8]| value.windows(4).any(|word| word == b"rota" || word == b"skew");
    (0..tree.elements().len()).filter_map(|index| tree.declarations(index, |_| true)).any(|declarations| {
        declarations.iter().any(|it| it.name == Name::Transform && has_angle(tree.text(it.value())))
    })
}

#[test]
fn trees_and_looks_are_those_of_the_swift_version() {
    let compared = compare(ANSWERS, recorded(), uses_angles, answer);
    assert!(compared > 2000, "{compared}");
}

#[test]
#[ignore = "writes the cases for the Swift version to the file named by SVG_CASES"]
fn write_the_cases() {
    let path = env::var_os("SVG_CASES").expect("SVG_CASES names a file");
    let cases: Vec<u8> = recorded().iter().flat_map(|(_, cases)| cases).flat_map(|case| case.frame()).collect();
    fs::write(path, cases).expect("the cases are written");
}
