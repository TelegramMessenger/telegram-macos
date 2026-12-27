use std::fmt::Write;
use telegram_text_paste::{PastedText, Style};

pub fn answer(p: &PastedText<'_>) -> String {
    fn hex(out: &mut String, s: &str) {
        for byte in s.bytes() {
            write!(out, "{byte:02x}").unwrap();
        }
    }
    let mut out = String::new();
    hex(&mut out, &p.text);
    out.push('|');
    for (i, (range, style)) in p.styles.iter().enumerate() {
        if i != 0 {
            out.push(',');
        }
        write!(out, "{}-{}:", range.start, range.end).unwrap();
        match style {
            Style::Bold => out.push('b'),
            Style::Italic => out.push('i'),
            Style::Code => out.push('c'),
            Style::Underline => out.push('u'),
            Style::Strikethrough => out.push('s'),
            Style::Url(url) => {
                out.push('l');
                hex(&mut out, url);
            }
        }
    }
    out.push('|');
    for (i, id) in p.attachments.iter().enumerate() {
        if i != 0 {
            out.push(',');
        }
        write!(out, "{id}").unwrap();
    }
    out
}
