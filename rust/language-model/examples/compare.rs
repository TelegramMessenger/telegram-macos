#![forbid(unsafe_code)]

use std::io::{self, BufRead, Write};
use telegram_language_model::{ARABIC, CYRILLIC, DEVANAGARI, LATIN};

fn main() -> io::Result<()> {
    let models = [&LATIN, &CYRILLIC, &ARABIC, &DEVANAGARI];
    let mut output = io::BufWriter::new(io::stdout().lock());
    for line in io::stdin().lock().split(b'\n') {
        let line = line?;
        let text = String::from_utf8_lossy(&line);
        let mut fields = text.split(' ');
        let model = models[fields.next().unwrap().parse::<usize>().unwrap()];
        let words: Vec<_> = fields.collect();
        for word in &words {
            write!(output, "{}", u8::from(model.lists(word)))?;
        }
        for (code, score) in model.languages.iter().zip(model.probabilities(&words)) {
            write!(output, " {code}={:x}", score.to_bits())?;
        }
        writeln!(output)?;
    }
    output.flush()
}
