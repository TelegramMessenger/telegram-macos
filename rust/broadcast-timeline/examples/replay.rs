#[path = "../tests/replay/mod.rs"]
mod replay;

use std::io::{Read, stdin};

fn main() -> std::io::Result<()> {
    let mut text = String::new();
    stdin().lock().read_to_string(&mut text)?;
    let (count, different) = replay::replay(&text);
    println!("{count} recordings, {} differences", different.len());
    for place in different.iter().take(5) {
        println!("{place}");
    }
    Ok(())
}
