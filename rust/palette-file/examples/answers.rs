//! One input per line, in hex; prints what `compare.py` also asks of the Swift reader.

use std::fmt::Write as _;
use std::io::{BufRead, Write as _};
use telegram_palette_file::{Color, PaletteFile, Theme, Wallpaper, patched, read};

const KEYS: [&str; 2] = ["basicAccent", "background"];

fn text(out: &mut String, value: &str) {
    for byte in value.bytes() {
        let _ = write!(out, "{byte:02x}");
    }
}

fn color(out: &mut String, color: Color) {
    for value in [color.red, color.green, color.blue, color.alpha] {
        let _ = write!(out, " {:016x}", value.to_bits());
    }
    out.push(';');
}

fn theme(theme: Theme) -> &'static str {
    match theme {
        Theme::Day => "day",
        Theme::DayClassic => "dayClassic",
        Theme::Dark => "dark",
        Theme::NightAccent => "nightAccent",
        Theme::System => "system",
        Theme::Monochrome => "monochrome",
        Theme::MonochromeDark => "monochromeDark",
    }
}

fn file(out: &mut String, file: &PaletteFile) {
    out.push_str("ok ");
    text(out, &file.name);
    let _ = write!(out, " {} {} {} ", theme(file.parent), file.is_dark, file.tinted);
    match &file.wallpaper {
        None => out.push('-'),
        Some(Wallpaper::None) => out.push_str("none"),
        Some(Wallpaper::Builtin) => out.push_str("builtin"),
        Some(Wallpaper::Url(url)) => {
            out.push_str("url ");
            text(out, url);
        }
        Some(Wallpaper::Color(value)) => color(out, *value),
    }
    out.push(' ');
    text(out, &file.copyright);
    out.push_str(" A");
    for accent in &file.accent_list {
        out.push('[');
        color(out, accent.accent);
        match &accent.messages {
            None => out.push('-'),
            Some(list) => list.iter().for_each(|&value| color(out, value)),
        }
        out.push(']');
    }
    out.push_str(" E");
    for (key, value) in &file.entries {
        text(out, key);
        color(out, *value);
    }
    out.push_str(" O");
    file.outgoing.iter().for_each(|&value| color(out, value));
    out.push_str(" B");
    match file.check_builtin(&KEYS) {
        Ok(()) => out.push_str("ok"),
        Err(error) => text(out, &error),
    }
}

fn main() {
    let mut stdout = std::io::stdout().lock();
    for line in std::io::stdin().lock().lines() {
        let line = line.expect("a line");
        let (patch, line) = match line.strip_prefix('p') {
            Some(rest) => (true, rest),
            None => (false, line.as_str()),
        };
        let data: Vec<u8> =
            (0..line.len() / 2).map(|at| u8::from_str_radix(&line[at * 2..at * 2 + 2], 16).expect("hex")).collect();
        let mut out = String::new();
        if patch {
            out.push_str("ok");
            for (_, value) in patched(&[("k", &String::from_utf8_lossy(&data))]) {
                color(&mut out, value);
            }
            writeln!(stdout, "{out}").expect("stdout");
            continue;
        }
        match read(&data) {
            Ok(value) => file(&mut out, &value),
            Err(error) => {
                out.push_str("error ");
                text(&mut out, &error);
            }
        }
        writeln!(stdout, "{out}").expect("stdout");
    }
}
