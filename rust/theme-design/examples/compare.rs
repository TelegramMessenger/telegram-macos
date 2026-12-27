//! Reads themes, one in a line, and writes what is made of each, for compare.py.
//!
//! A line: accent or `-`, bubbles, tint, asked colours, base accent, dark, classic, tinted, base text, palette.
//! Lists are separated by `,`, names and texts are hex, numbers of the palette are the bits of doubles.

use std::io::{BufRead, Write};

use telegram_theme_design::{Base, Design, Theme, Tint};

fn text(hex: &str) -> String {
    let bytes = (0..hex.len() / 2).map(|at| u8::from_str_radix(&hex[2 * at..2 * at + 2], 16).unwrap()).collect();
    String::from_utf8(bytes).unwrap()
}

fn number(digits: &str) -> u32 {
    u32::from_str_radix(digits, 16).unwrap()
}

fn list(word: &str) -> impl Iterator<Item = &str> {
    word.split(',').filter(|item| !item.is_empty())
}

pub fn answer(line: &str) -> String {
    let words: Vec<_> = line.split(' ').collect();
    let bubbles: Vec<_> = list(words[1]).map(number).collect();
    let tint = [Tint::Neutral, Tint::Soft, Tint::Rich][number(words[2]) as usize];
    let asked: Vec<_> = list(words[3]).map(|item| item.split_once('=').unwrap()).collect();
    let names: Vec<_> = asked.iter().map(|(name, value)| (text(name), number(value))).collect();
    let colors: Vec<_> = names.iter().map(|(name, value)| (name.as_str(), *value)).collect();
    let accent = (words[0] != "-").then(|| number(words[0]));
    let [dark, classic, tinted] = [words[5], words[6], words[7]].map(|word| word == "1");
    let base = Base { accent: number(words[4]), dark, classic, tinted };
    let design = Design::new(Theme { accent, bubbles: &bubbles, tint, colors: &colors }, base);
    let palette: Vec<_> = list(words[9])
        .map(|item| {
            let (name, value) = item.split_once('=').unwrap();
            let parts: Vec<_> = value.split(':').filter_map(|bits| u64::from_str_radix(bits, 16).ok()).collect();
            (text(name), <[u64; 4]>::try_from(parts).ok().map(|parts| parts.map(f64::from_bits)))
        })
        .collect();
    let palette: Vec<_> = palette.iter().map(|(name, value)| (name.as_str(), *value)).collect();
    let written = design.text(&text(words[8]), &palette);
    let hex: String = written.bytes().map(|byte| format!("{byte:02x}")).collect();
    let bubbles: Vec<_> = design.bubbles.iter().map(|color| format!("{color:x}")).collect();
    let wallpaper: Vec<_> = design.wallpaper().iter().map(|color| format!("{color:x}")).collect();
    let tint = u8::from(design.use_palette_tint);
    format!("{:x} {} {tint} {} {hex}", design.accent, bubbles.join(","), wallpaper.join(","))
}

fn main() -> std::io::Result<()> {
    let mut output = std::io::stdout().lock();
    for line in std::io::stdin().lock().lines() {
        writeln!(output, "{}", answer(&line?))?;
    }
    Ok(())
}
