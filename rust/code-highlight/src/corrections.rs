const BASH_STRING: &str = r#"(^|[^\\](?:\\\\)*)"(?:\\[\s\S]|\$\([^)]+\)|\$(?!\()|`[^`]+`|[^"\\`$])*""#;

const BASH_EXPANSION: &str = r#"\$\{[^}]+\}"#;

const CORRECTIONS: [(&str, &str, &str); 2] = [
    (
        BASH_STRING,
        r#"\$\([^)]+\)"#,
        r#"\$\((?:[^()"'\\]*(?:(?:\\[\s\S]|"(?:\\[\s\S]|[^"\\\r\n])*"|'[^'\r\n]*'|'\r?\n[^']*'|\((?:[^()]|\([^()]*\))*\))[^()"'\\]*)*\)|(?![^()"'\\]*(?:(?:\\[\s\S]|"(?:\\[\s\S]|[^"\\\r\n])*"|'[^'\r\n]*'|'\r?\n[^']*'|\((?:[^()]|\([^()]*\))*\))[^()"'\\]*)*\))[^)]+\))"#,
    ),
    (BASH_EXPANSION, BASH_EXPANSION, r#"\$\{[\w@*#!$\[\]]+:?[-+=?]"(?:\\[^\r\n]|[^"\\\r\n])*"\}|\$\{[^}]+\}"#),
];

pub(crate) fn corrected(source: &[u8]) -> Option<Vec<u8>> {
    let original = str::from_utf8(source).ok()?;
    let mut text = None;
    for (_, old, new) in CORRECTIONS.iter().filter(|(pattern, ..)| *pattern == original) {
        text = Some(text.as_deref().unwrap_or(original).replace(old, new));
    }
    text.map(String::into_bytes)
}
