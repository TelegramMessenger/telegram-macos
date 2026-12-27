#[path = "../tests/support/mod.rs"]
mod support;

use std::fs;

use code_highlight::{SUPPORTED, Tokenizer};
use support::answers::answers;
use support::cases::{EDGES, Group, edge, long, random_code, random_patterns, recorded, single};

fn main() {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let grammars = support::grammars();
    let mut first = Group::new("grammars");
    first.grammars(&grammars);
    let groups = match arguments[1].as_str() {
        "recorded" => recorded(&SUPPORTED, &grammars),
        "patterns" => (0..32).map(|index| random_patterns(number(&arguments[2]) + index, number(&arguments[3]) as usize / 32)).collect(),
        "code" => {
            let seed = number(&arguments[2]);
            let group = |(index, name): (usize, &&str)| random_code(seed + index as u64, name, number(&arguments[3]) as usize, 900);
            std::iter::once(first).chain(SUPPORTED.iter().enumerate().map(group)).collect()
        }
        "edges" => return edges(),
        "long" => vec![first, long(65536)],
        _ => panic!("recorded, patterns <seed> <count>, code <seed> <count of each language>, long"),
    };
    let mut file = Vec::new();
    groups.iter().for_each(|group| group.write(&mut file));
    fs::write(&arguments[0], file).unwrap();
    let shown = std::env::var("SHOW").ok();
    let mut tokenizer: Option<Tokenizer> = None;
    for group in groups {
        let line = answers(&group.name, group.count, &group.cases, &mut tokenizer, |index, result| {
            if shown.as_ref() == Some(&group.name) {
                eprintln!(
                    "{} {index} {}",
                    group.name,
                    result.map_or("nil".to_owned(), |bytes| bytes.iter().map(|byte| format!("{byte:x}")).collect::<Vec<_>>().join(" "))
                );
            }
        });
        println!("{line}");
    }
}

fn number(text: &str) -> u64 {
    text.parse().unwrap()
}

fn edges() {
    std::thread::scope(|scope| {
        for (pattern, unit, tail, ..) in EDGES {
            scope.spawn(move || println!("{pattern} {:?}", fill(pattern, unit, tail)));
        }
    });
}

fn fill(pattern: &str, unit: &str, tail: &str) -> Vec<usize> {
    let mut tokenizer = Tokenizer::new(single(pattern)).unwrap();
    let mut passes = |counts: &[usize]| tokenizer.tokenize("javascript", &edge(unit, tail, counts, 0)).is_some();
    let (mut counts, mut size) = (vec![], 1);
    while size < 40 && passes(&[size + 1]) {
        size += 1;
    }
    while size > 0 {
        counts.push(size);
        if !passes(&counts) {
            counts.pop();
            size -= 1;
        }
    }
    counts
}
