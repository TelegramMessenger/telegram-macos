mod support;

use code_highlight::{Tokenizer, decode};

const LANGUAGES: [&str; 16] = [
    "rust", "csharp", "fsharp", "kotlin", "ocaml", "nim", "haskell", "idris", "julia", "d", "elm", "odin", "reason", "rescript",
    "squirrel", "zig",
];

#[test]
fn a_literal_of_one_character_outside_ascii_is_colored_like_an_ascii_one() {
    let mut tokenizer = Tokenizer::new(support::grammars()).unwrap();
    let mut wrong = Vec::new();
    for language in LANGUAGES {
        for character in ["é", "·", "я", "€", "中", "🐻"] {
            let literal = format!("'{character}'");
            let code = format!("x = [ {literal}, 'b' ]\n");
            let reply = tokenizer.tokenize(language, &code);
            let Some(spans) = reply.and_then(|reply| decode(&reply, &code)) else {
                wrong.push(format!("{language} {literal} no reply, the block gets no color"));
                continue;
            };
            let units: Vec<u16> = code.encode_utf16().collect();
            let texts: Vec<String> = spans.into_iter().map(|span| String::from_utf16_lossy(&units[span.range])).collect();
            if !texts.contains(&literal) || !texts.contains(&"'b'".to_owned()) {
                wrong.push(format!("{language} {literal} {texts:?}"));
            }
        }
    }
    assert!(wrong.is_empty(), "{}", wrong.join("\n"));
}
