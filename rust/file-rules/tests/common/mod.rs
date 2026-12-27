use std::fmt::Write;
use telegram_file_rules::{Rules, filter, label, media_kinds, suggested_name};

fn hex(out: &mut String, text: &str) {
    for byte in text.bytes() {
        let _ = write!(out, "{byte:02x}");
    }
    out.push(' ');
}

fn some(out: &mut String, value: Option<&str>) {
    match value {
        Some(value) => hex(out, value),
        None => out.push_str("nil "),
    }
}

pub fn answers(bytes: &[u8]) -> Option<String> {
    let (mut rest, mut out) = (bytes, String::new());
    let mut part = || -> Option<&str> {
        let (length, tail) = rest.split_at_checked(4)?;
        let (part, tail) = tail.split_at_checked(u32::from_le_bytes(length.try_into().ok()?) as usize)?;
        rest = tail;
        std::str::from_utf8(part).ok()
    };
    while let Some(name) = part() {
        let extensions: Vec<&str> = part()?.split('\0').skip(1).collect();
        let types: Vec<&str> = part()?.split('\0').skip(1).collect();
        for rules in [Rules::Linux, Rules::Windows] {
            some(&mut out, suggested_name(rules, name, &extensions).as_deref());
            match filter(rules, &extensions) {
                Some((title, extensions)) => {
                    hex(&mut out, &title);
                    extensions.iter().for_each(|extension| hex(&mut out, extension));
                }
                None => out.push_str("nil "),
            }
        }
        some(&mut out, label(name));
        match media_kinds(&types) {
            Some(kinds) => kinds.iter().for_each(|kind| {
                let _ = write!(out, "{kind} ");
            }),
            None => out.push_str("nil "),
        }
        out.push('\n');
    }
    Some(out)
}
