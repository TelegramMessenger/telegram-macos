const BASH_STRING: &str = r#"(^|[^\\](?:\\\\)*)"(?:\\[\s\S]|\$\([^)]+\)|\$(?!\()|`[^`]+`|[^"\\`$])*""#;

const BASH_COMMENT: &str = r#"(^|[^"{\\$])#.*"#;

const BASH_EXPANSION: &str = r#"\$\{[^}]+\}"#;

const BASH_VARIABLE: &str = r#"\$\((?:\([^)]+\)|[^()])+\)|`[^`]+`"#;

const PHP_NOWDOC: &str = r#"<<<'([^']+)'[\r\n](?:.*[\r\n])*?\1;"#;

const PHP_HEREDOC: &str = r#"<<<(?:"([^"]+)"[\r\n](?:.*[\r\n])*?\1;|([a-z_]\w*)[\r\n](?:.*[\r\n])*?\2;)"#;

const SQL_STRING: &str = r#"(^|[^@\\])("|')(?:\\[\s\S]|(?!\2)[^\\]|\2\2)*\2"#;

const CORRECTIONS: &[(&str, &str, &str)] = &[
    (SQL_STRING, r#"("|')(?:\\[\s\S]|(?!\2)[^\\]|\2\2)*\2"#, r#"(?:("|')(?:\\[\s\S]|(?!\2)[^\\]|\2\2)*\2|\$\$[^$\r\n]*\$\$)"#),
    (PHP_NOWDOC, r"\1;", r"[ \t]*\1(?![a-zA-Z0-9_\x80-\xFF]);?"),
    (PHP_HEREDOC, r"\1;", r"[ \t]*\1(?![a-zA-Z0-9_\x80-\xFF]);?"),
    (PHP_HEREDOC, r"\2;", r"[ \t]*\2(?![a-zA-Z0-9_\x80-\xFF]);?"),
    (
        BASH_VARIABLE,
        r#"\$\((?:\([^)]+\)|[^()])+\)"#,
        r#"\$\([^()"'\r\n]*"(?:[^"\\\r\n()]*\(){2}[^"\\\r\n]*"[^()"'\r\n]*\)|\$\((?:\([^)]+\)|[^()])+\)"#,
    ),
    (
        BASH_STRING,
        r#"\$\([^)]+\)"#,
        r#"\$\((?:[^()"'\\]*(?:(?:\\[\s\S]|"(?:\\[\s\S]|[^"\\\r\n])*"|'[^'\r\n]*'|'\r?\n[^']*'|\((?:[^()]|\([^()]*\))*\))[^()"'\\]*)*\)|(?![^()"'\\]*(?:(?:\\[\s\S]|"(?:\\[\s\S]|[^"\\\r\n])*"|'[^'\r\n]*'|'\r?\n[^']*'|\((?:[^()]|\([^()]*\))*\))[^()"'\\]*)*\))[^)]+\))"#,
    ),
    (BASH_EXPANSION, BASH_EXPANSION, r#"\$\{[\w@*#!$\[\]]+:?[-+=?]"(?:\\[^\r\n]|[^"\\\r\n])*"\}|\$\{[^}]+\}"#),
    (BASH_COMMENT, r#"[^"{\\$]"#, r#"[\s;&|()<>]"#),
];

const PERCENT_COMMENT: &[u8] = br"(^|[^\\](?:\\\\)*)%.*";

pub(crate) const OWN_COMMENTS: [(&[u8], &[u8]); 4] = [
    (b"latex", PERCENT_COMMENT),
    (b"arff", PERCENT_COMMENT),
    (b"metafont", PERCENT_COMMENT),
    (b"yaml", br"(^|\s)#.*"),
];

const ONE_CHARACTER: [(&str, &str); 15] = [
    (r#"'(?:[^\r\n'\\]|\\.|\\[Uux][\da-fA-F]{1,8})'"#, r#"[^\r\n'\\]"#),
    (r#"'(?:\\(?:\W|\w+)|[^\\])'"#, r#"[^\\]"#),
    (r#"'(?:[^\\'\r\n]|\\(?:[abfnrtv\\']|\d+|x[0-9a-fA-F]+|u\{[0-9a-fA-F]+\}))'"#, r#"[^\\'\r\n]"#),
    (r#"'(?:[^\\']|\\(?:.|\d{3}|x[a-fA-F\d]{2}|u[a-fA-F\d]{4}|U[a-fA-F\d]{8}))'B?"#, r#"[^\\']"#),
    (
        r#"'(?:[^\\']|\\(?:[abfnrtv\\"'&]|\^[A-Z@\[\]^_]|ACK|BEL|BS|CAN|CR|DC1|DC2|DC3|DC4|DEL|DLE|EM|ENQ|EOT|ESC|ETB|ETX|FF|FS|GS|HT|LF|NAK|NUL|RS|SI|SO|SOH|SP|STX|SUB|SYN|US|VT|\d+|o[0-7]+|x[0-9a-fA-F]+))'"#,
        r#"[^\\']"#,
    ),
    (r#"(^|[^\w'])'(?:\\[^\r\n][^'\r\n]*|[^\\\r\n])'"#, r#"[^\\\r\n]"#),
    (r#"'(?:[^'\\\r\n]|\\(?:.|u[a-fA-F0-9]{0,4}))'"#, r#"[^'\\\r\n]"#),
    (r#"'(?:[^\\\r\n']|\\(?:.|[ox]?[0-9a-f]{1,3}))'"#, r#"[^\\\r\n']"#),
    (r#"'(?:\\(?:.|[0Uux][0-9A-Fa-f]{1,6})|[^\n\r'\\])'"#, r#"[^\n\r'\\]"#),
    (r#"'(?:\\x[\da-f]{2}|\\o[0-3][0-7][0-7]|\\\d{3}|\\.|[^'\\\r\n])'"#, r#"[^'\\\r\n]"#),
    (r#"'(?:[^\r\n\\]|\\(?:.|\w+))'"#, r#"[^\r\n\\]"#),
    (r#"b?'(?:\\(?:x[0-7][\da-fA-F]|u\{(?:[\da-fA-F]_*){1,6}\}|.)|[^\\\r\n\t'])'"#, r#"[^\\\r\n\t']"#),
    (r#"(^|[^\\"'])'(?:[^\\']|\\(?:[xuU][0-9a-fA-F]{0,8}|[\s\S]))'"#, r#"[^\\']"#),
    (r#"'(?:\\(?:\d+|x[\da-fA-F]{0,2}|.)|[^'])'"#, r#"[^']"#),
    (r#"(^|[^\\])'(?:[^'\\\r\n]|[\uD800-\uDFFF]{2}|\\(?:.|x[a-fA-F\d]{2}|u\{[a-fA-F\d]{1,6}\}))'"#, r#"[^'\\\r\n]"#),
];

const OUTSIDE_ASCII: &str = r#"[\xC0-\xF4][\x80-\xBF]{1,3}"#;

pub(crate) fn corrected(source: &[u8]) -> Option<Vec<u8>> {
    let original = str::from_utf8(source).ok()?;
    let mut text = None;
    if original.starts_with(r"((?:^|[^<])<<-?\s*)") {
        let ends = original.replace(r"(?:\r?\n|\r)\", r"(?:\r?\n|\r)\t*\");
        text = Some(ends.replace(r"\s*)(\w", r"\s*)\\?(\w").replace(r"(\w+)", r"(\w+(?:-\w+)*)"));
    }
    for (_, old, new) in CORRECTIONS.iter().filter(|(pattern, ..)| *pattern == original) {
        text = Some(text.as_deref().unwrap_or(original).replace(old, new));
    }
    if [r#""(?:`[\s\S]|[^`"])*""#, r#"'(?:[^']|'')*'"#].contains(&original) {
        let quote = &original[..1];
        text = Some(format!(r#"@{quote}[ \t]*\r?\n(?:[\s\S]*?\r?\n)??{quote}@|{original}"#));
    }
    if original == r"(^|[^\\])(?:\/\*[\s\S]*?\*\/|\/\/.*)" {
        text = Some(original.replace(r"(^|[^\\])", r"(^|[^\\](?=\/\*)|[^\\:(\/](?=\/\/))"));
    }
    for (_, class) in ONE_CHARACTER.iter().filter(|(pattern, _)| *pattern == original) {
        text = Some(original.replace(class, &format!("(?:{OUTSIDE_ASCII}|{class})")));
    }
    if original.contains(r#"@"(?:""|\\[\s\S]|"#) || original.contains(r#"@\$)"(?:""|\\[\s\S]|"#) {
        let verbatim = original.replace(r#"(?:""|\\[\s\S]|"#, r#"(?:""|"#);
        text = Some(verbatim.replace(r#"[^\\"])*""#, r#"[^"])*""#).replace(r#"[^\\"{])*""#, r#"[^"{])*""#));
    }
    if original == r#""(?:[^"\\]|\\.)*""# {
        text = Some(format!(r#"#?\\"(?![^\s()\[\]{{}},;])|{original}"#));
    }
    text.map(String::into_bytes)
}
