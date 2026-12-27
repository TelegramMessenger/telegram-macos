#![forbid(unsafe_code)]

use std::io::{self, Read, Write};
use telegram_html_preview::summarize;

fn main() -> io::Result<()> {
    let mut cases = Vec::new();
    io::stdin().read_to_end(&mut cases)?;
    let mut input = cases.as_slice();
    let mut out = io::BufWriter::new(io::stdout().lock());
    while !input.is_empty() {
        let size = u32::from_le_bytes(input[..4].try_into().unwrap()) as usize;
        let result = summarize(&input[4..4 + size]);
        out.write_all(&(result.text.len() as u32).to_le_bytes())?;
        out.write_all(result.text.as_bytes())?;
        out.write_all(&[result.widget.into()])?;
        input = &input[4 + size..];
    }
    out.flush()
}
