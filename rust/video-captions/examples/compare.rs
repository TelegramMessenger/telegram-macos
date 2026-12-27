#[path = "../tests/corpus/mod.rs"]
mod corpus;

use std::io::{BufWriter, Write};

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let arguments: Vec<_> = std::env::args().skip(1).collect();
    let [suite, from, to, mode @ ..] = arguments.as_slice() else {
        return Err("suite FROM TO [raw]".into());
    };
    let raw = mode == ["raw"];
    let mut stream = BufWriter::new(std::io::stdout().lock());
    for seed in from.parse()?..to.parse()? {
        let answer = corpus::evaluate(suite, seed, raw).ok_or("unknown suite")?;
        if raw {
            stream.write_all(&answer.bytes)?;
        } else {
            writeln!(stream, "{seed} {:x}", answer.hash)?;
        }
    }
    Ok(())
}
