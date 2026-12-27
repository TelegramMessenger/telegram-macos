#[path = "../tests/common/mod.rs"]
mod common;

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let [input, output, rest @ ..] = &arguments[..] else {
        return Err("an input file and an output file".into());
    };
    if !rest.is_empty() {
        let (total, time) = common::timed(&std::fs::read(input)?, 50).ok_or("damaged input")?;
        println!("{} {total}", time.as_secs_f64() * 1000.0 / 50.0);
        return Ok(());
    }
    let answers = common::answers(&std::fs::read(input)?).ok_or("damaged input")?;
    std::fs::write(output, answers)?;
    Ok(())
}
