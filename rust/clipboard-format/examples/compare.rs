#[path = "../tests/common/mod.rs"]
mod common;

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let [input, output] = &arguments[..] else {
        return Err("an input file and an output file".into());
    };
    let answers = common::answers(&std::fs::read(input)?).ok_or("damaged input")?;
    std::fs::write(output, answers)?;
    Ok(())
}
