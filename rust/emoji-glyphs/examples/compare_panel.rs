#[path = "../tests/cases/mod.rs"]
mod cases;

use std::io::Write;

fn main() -> std::io::Result<()> {
    let path = std::env::args().nth(1).expect("a file of cases");
    let file = std::fs::read(path)?;
    let mut rest = file.as_slice();
    let mut out = std::io::stdout().lock();
    while let Some((head, tail)) = rest.split_first_chunk::<4>() {
        let (case, tail) = tail.split_at(u32::from_le_bytes(*head) as usize);
        let answer = cases::answer(case);
        out.write_all(&(answer.len() as u32).to_le_bytes())?;
        out.write_all(&answer)?;
        rest = tail;
    }
    Ok(())
}
