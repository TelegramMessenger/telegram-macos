#[path = "../tests/common/mod.rs"]
mod common;

use common::{answer, cases, summary};
use std::io::{Read, Write};

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let mut output = std::io::BufWriter::new(std::io::stdout().lock());
    match arguments.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["recorded"] => {
            for (_, cases) in cases::groups() {
                for (kind, input) in cases {
                    output.write_all(&[kind])?;
                    write(&mut output, &input)?;
                }
            }
        }
        ["random", seed, count] => {
            let mut random = cases::Random::new(seed.parse()?);
            for _ in 0..count.parse()? {
                let (kind, input) = random.case();
                output.write_all(&[kind])?;
                write(&mut output, &input)?;
            }
        }
        ["answers"] => {
            let mut cases = Vec::new();
            std::io::stdin().read_to_end(&mut cases)?;
            let mut rest = &cases[..];
            while let [kind, a, b, c, d, more @ ..] = rest {
                let (input, more) = more.split_at(u32::from_le_bytes([*a, *b, *c, *d]) as usize);
                write(&mut output, answer(*kind, input).as_bytes())?;
                rest = more;
            }
        }
        ["summary"] => {
            let mut input = std::io::BufReader::new(std::io::stdin().lock());
            let lines = summary(|_, _| {
                let mut size = [0; 4];
                input.read_exact(&mut size).unwrap();
                let mut answer = vec![0; u32::from_le_bytes(size) as usize];
                input.read_exact(&mut answer).unwrap();
                answer
            });
            output.write_all(lines.as_bytes())?;
        }
        _ => return Err("compare recorded | random <seed> <count> | answers | summary".into()),
    }
    Ok(output.flush()?)
}

fn write(output: &mut impl Write, bytes: &[u8]) -> std::io::Result<()> {
    output.write_all(&(bytes.len() as u32).to_le_bytes())?;
    output.write_all(bytes)
}
