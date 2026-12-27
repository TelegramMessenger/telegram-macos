#[path = "../../tests/cases/mod.rs"]
mod cases;
mod speed;

use cases::{Case, KINDS, angles};

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let kind = arguments
        .first()
        .ok_or("shapes, crowds, letters, damaged, compact or blends with FROM TO, or a speed with REPEATS")?;
    let numbers = arguments[1..].iter().map(|number| number.parse()).collect::<Result<Vec<u64>, _>>()?;
    match (kind.as_str(), numbers.as_slice()) {
        ("angles", []) => println!("{}", angles()),
        ("arcs", [from, to]) => {
            println!(
                "{} cases need the sine of the system",
                (*from..*to).filter(|seed| Case::new(*seed).has_arcs).count()
            );
        }
        (name, [repeats]) => speed::run(name, *repeats)?,
        (kind, [from, to]) => {
            let (_, answer) = KINDS.iter().find(|(name, _)| *name == kind).ok_or("no such kind")?;
            let answers: Vec<String> = (*from..*to).map(answer).collect();
            answers.chunks(10).for_each(|row| println!("{}", row.join(" ")));
        }
        _ => return Err("too few or too many numbers".into()),
    }
    Ok(())
}
