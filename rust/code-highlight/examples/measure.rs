#[path = "../tests/support/mod.rs"]
mod support;

use std::{fs, time::Instant};

use code_highlight::Tokenizer;
use support::answers::{DIGEST, add_answer};

fn main() {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let [mode, grammars, path, rounds] = &arguments[..] else {
        panic!("warm or cold, grammars.dat, code.<language> or a folder of them, rounds")
    };
    let grammars = fs::read(grammars).unwrap();
    let mut paths = if fs::metadata(path).unwrap().is_dir() {
        fs::read_dir(path).unwrap().map(|entry| entry.unwrap().path()).collect()
    } else {
        vec![path.into()]
    };
    paths.sort();
    let samples: Vec<(String, String)> =
        paths.iter().map(|path| (path.extension().unwrap().to_str().unwrap().to_owned(), fs::read_to_string(path).unwrap())).collect();
    let mut tokenizer = Tokenizer::new(grammars.clone()).unwrap();
    let round = |tokenizer: &mut Tokenizer| -> Vec<Option<Vec<u8>>> {
        samples.iter().map(|(language, code)| tokenizer.tokenize(language, code)).collect()
    };
    if mode == "warm" {
        round(&mut tokenizer);
    }
    let (mut times, mut size, mut digest) = (Vec::new(), 0, DIGEST);
    for _ in 0..rounds.parse::<usize>().unwrap() {
        let (start, copy) = if mode == "cold" { (Instant::now(), Some(grammars.clone())) } else { (Instant::now(), None) };
        if let Some(copy) = copy {
            tokenizer = Tokenizer::new(copy).unwrap();
        }
        let replies = round(&mut tokenizer);
        times.push(start.elapsed().as_secs_f64() * 1e6);
        size = replies.iter().flatten().map(|reply| reply.len() / 12).sum();
        digest = DIGEST;
        replies.iter().for_each(|reply| add_answer(&mut digest, reply.as_deref()));
    }
    times.sort_by(f64::total_cmp);
    if let [least, .., worst] = times[..] {
        println!("{least:.1} {:.1} {worst:.1} {size} {digest:x}", times[times.len() / 2]);
    }
}
