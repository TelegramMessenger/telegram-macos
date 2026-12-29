use crate::base64;
use crate::seal::{EXPORT_ID, FILE_ID, SALT, hexadecimal};
use crate::sha256::Digest;
use std::fmt::Write;

const FORMAT_VERSION: u32 = 1;
const ENTRY_CANDIDATES: [&str; 2] = ["export_results.html", "messages.html"];
const PAGE: &str = include_str!("viewer.html");
const CONFIGURATION_PLACE: &str = "__TGX_CONFIGURATION__";

pub struct IndexedFile {
    pub path: String,
    pub id: [u8; FILE_ID],
    pub size: u64,
    pub chunks: u64,
}

pub struct Configuration<'a> {
    pub salt: &'a [u8; SALT],
    pub iterations: u32,
    pub check: Digest,
    pub export_id: &'a [u8; EXPORT_ID],
    pub index_id: [u8; FILE_ID],
    pub index_chunks: u64,
    pub chunk_size: usize,
}

fn entry(files: &[IndexedFile]) -> Option<&str> {
    let paths = || files.iter().map(|file| file.path.as_str());
    let is_page = |path: &&str| !path.contains('/') && (path.ends_with(".html") || path.ends_with(".htm"));
    let candidate = ENTRY_CANDIDATES.into_iter().find(|candidate| paths().any(|path| path == *candidate));
    candidate.or_else(|| paths().filter(is_page).min())
}

pub fn index(files: &[IndexedFile]) -> String {
    let mut text = String::from("{\"entry\":");
    match entry(files) {
        Some(path) => quote(path, &mut text),
        None => text.push_str("null"),
    }
    text.push_str(",\"files\":[");
    for (place, file) in files.iter().enumerate() {
        text.push_str(if place == 0 { "[" } else { ",[" });
        quote(&file.path, &mut text);
        let _ = write!(text, ",\"{}\",{},{}]", hexadecimal(&file.id), file.size, file.chunks);
    }
    let _ = write!(text, "],\"v\":{FORMAT_VERSION}}}");
    text
}

fn quote(value: &str, text: &mut String) {
    text.push('"');
    for letter in value.chars() {
        match letter {
            '"' | '\\' | '/' => text.extend(['\\', letter]),
            '\u{8}' => text.push_str("\\b"),
            '\u{c}' => text.push_str("\\f"),
            '\n' => text.push_str("\\n"),
            '\r' => text.push_str("\\r"),
            '\t' => text.push_str("\\t"),
            '\0'..' ' => {
                let _ = write!(text, "\\u{:04x}", u32::from(letter));
            }
            _ => text.push(letter),
        }
    }
    text.push('"');
}

fn page_html(configuration: &str) -> String {
    let safe = configuration.replace('<', "\\u003c");
    PAGE.replace(CONFIGURATION_PLACE, &safe)
}

impl Configuration<'_> {
    pub fn page(&self) -> String {
        let mut salt = Vec::new();
        base64::encode(self.salt, &mut salt);
        let salt = String::from_utf8_lossy(&salt).replace('/', "\\/");
        let configuration = format!(
            concat!(
                r#"{{"chunk":{},"cipher":"AES-256-CTR+HMAC-SHA256","export":"{}","format":{},"#,
                r#""index":{{"chunks":{},"id":"{}"}},"#,
                r#""kdf":{{"check":"{}","iterations":{},"name":"PBKDF2-HMAC-SHA256+HKDF-Expand","salt":"{}"}}}}"#
            ),
            self.chunk_size,
            hexadecimal(self.export_id),
            FORMAT_VERSION,
            self.index_chunks,
            hexadecimal(&self.index_id),
            hexadecimal(&self.check),
            self.iterations,
            salt
        );
        page_html(&configuration)
    }
}

#[cfg(test)]
mod tests {
    use super::page_html;

    #[test]
    fn a_configuration_cannot_end_the_script() {
        let page = page_html(r#"{"x":"</script><script>alert(1)</script>"}"#);
        assert!(!page.contains("</script><script>alert(1)"));
        assert!(page.contains(r#"{"x":"\u003c/script>\u003cscript>alert(1)\u003c/script>"}"#));
    }
}
