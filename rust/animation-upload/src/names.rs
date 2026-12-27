use std::borrow::Cow;
use telegram_characters::cluster_end;

pub fn upload_key<'a>(name: &'a str, extension: &str) -> Cow<'a, str> {
    match extension {
        "" | "tgs" => name.into(),
        ext => format!("{name}.{ext}").into(),
    }
}

pub fn name_hint<'a>(file_name: Option<&'a str>, caption: &'a str) -> Option<&'a str> {
    let caption = caption.trim_matches(|c: char| c.is_whitespace() || c == '\u{200b}');
    for text in [file_name.unwrap_or_default(), caption] {
        for suffix in [".tgs.gz", ".tgs", ".bin"] {
            if let Some(prefix) = text.strip_suffix(suffix) {
                if prefix.is_ascii() {
                    return Some(prefix);
                }
                let mut end = 0;
                while end < prefix.len() {
                    end = cluster_end(text, end);
                }
                if end == prefix.len() {
                    return Some(prefix);
                }
            }
        }
    }
    None
}
