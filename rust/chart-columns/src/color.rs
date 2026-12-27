use telegram_characters::cluster_end;

const PALETTE: [(&str, &str); 13] = [
    ("red", "#FF3B30"),
    ("green", "#34C759"),
    ("blue", "#007AFF"),
    ("golden", "#FFCC00"),
    ("yellow", "#FFCC00"),
    ("lightgreen", "#7ED321"),
    ("lightblue", "#5AC8FA"),
    ("seablue", "#35AFDC"),
    ("orange", "#FF9500"),
    ("violet", "#AF52DE"),
    ("emerald", "#50E3C2"),
    ("pink", "#FF2D55"),
    ("indigo", "#5E5CE6"),
];

pub fn color(literal: &str) -> Option<String> {
    let (first, last) = ends(literal);
    let name = first.to_lowercase();
    if let Some((_, color)) = PALETTE.iter().find(|(known, _)| *known == name) {
        return Some((*color).to_owned());
    }
    if !(last.len() == 6 || last.len() == 8) || !last.is_ascii() {
        return None;
    }
    let value = match last.strip_prefix('-') {
        Some(digits) => (u32::from_str_radix(digits, 16) == Ok(0) && !digits.starts_with('+')).then_some(0)?,
        None => u32::from_str_radix(last, 16).ok()?,
    };
    let value = if last.len() == 8 { value >> 8 } else { value };
    Some(format!("#{value:06X}"))
}

fn ends(text: &str) -> (&str, &str) {
    if !text.contains('#') {
        return (text, text);
    }
    let (mut at, mut first, mut last) = (0, None, 0);
    while at < text.len() {
        let end = cluster_end(text, at).max(at + 1);
        if &text[at..end] == "#" {
            first.get_or_insert(at);
            last = end;
        }
        at = end;
    }
    (&text[..first.unwrap_or(text.len())], &text[last..])
}
