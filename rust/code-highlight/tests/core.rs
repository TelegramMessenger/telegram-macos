mod support;

use code_highlight::{MAXIMUM_SPANS, Recovery, Request, SUPPORTED, Span, TokenKind, Tokenizer, decode, normalized_language};
use support::snippets::SNIPPETS;

fn tokenizer() -> Tokenizer {
    Tokenizer::new(support::grammars()).unwrap()
}

fn packet(words: &[u32]) -> Vec<u8> {
    words.iter().flat_map(|word| word.to_le_bytes()).collect()
}

fn spans(tokenizer: &mut Tokenizer, language: &str, code: &str) -> Vec<Span> {
    decode(&tokenizer.tokenize(language, code).unwrap(), code).unwrap()
}

#[test]
fn requests_have_explicit_byte_counts() {
    assert_eq!(Request::new("é", "C").unwrap().payload(), [1, 0x63, 2, 0, 0, 0, 0xc3, 0xa9]);
    for code in ["", "let 🐻 = \"e\u{301}\0\"", &"x".repeat(65536)] {
        let request = Request::new(code, "swift").unwrap();
        assert_eq!(Request::parse(&request.payload()), Some(request));
    }
    let mut payload = Request::new("é", "swift").unwrap().payload();
    for cut in 0..payload.len() {
        assert!(Request::parse(&payload[..cut]).is_none());
    }
    payload.push(0);
    for bytes in [
        &[1, 0x63, 1, 0, 0, 0, 0xc3][..],
        &[1, 0x63, 255, 255, 255, 255, 0],
        &[1, 0xff, 0, 0, 0, 0],
        &[1, 0x43, 0, 0, 0, 0],
        &[0; 5],
        &[255, 0x63, 0, 0, 0, 0],
        &payload,
    ] {
        assert!(Request::parse(bytes).is_none());
    }
    for lang in ["../../swift", "/tmp/grammars.dat", "swift\0python", "not-a-real-language", &"a".repeat(65536)] {
        assert!(Request::new("a", lang).is_none());
    }
    for (unit, count) in [("a", 65536), ("🐻", 16384)] {
        assert!(Request::new(&unit.repeat(count), "swift").is_some());
        assert!(Request::new(&unit.repeat(count + 1), "swift").is_none());
    }
}

#[test]
fn request_decoding_matches_foundation_at_a_byte_order_mark() {
    let code = Request::new("\u{feff}a", "c").unwrap().payload();
    let language = [4, 0xef, 0xbb, 0xbf, b'c', 1, 0, 0, 0, b'a'];
    if cfg!(target_vendor = "apple") {
        assert_eq!(Request::parse(&code).unwrap().code, "\u{feff}a");
        assert_eq!(Request::parse(&language), None);
    } else {
        assert_eq!(Request::parse(&code), Request::new("a", "c"));
        assert_eq!(Request::parse(&language), Request::new("a", "c"));
    }
}

#[test]
fn theme_keys_and_utf16_boundaries() {
    let keys = "comment block-comment prolog doctype cdata punctuation property tag boolean number constant symbol deleted selector attr-name string char builtin inserted operator entity url atrule attr-value keyword function-definition class-name function regex important variable";
    assert_eq!(TokenKind::all().count(), keys.split_whitespace().count());
    for (i, key) in keys.split_whitespace().enumerate() {
        assert_eq!(TokenKind::from_raw(i as u32 + 1).unwrap().theme_key(), key);
    }
    let read = |words: &[u32], code: &str| decode(&packet(words), code);
    assert_eq!(read(&[0, 3, 25, 4, 2, 16], "let 🐻 = 1").unwrap().len(), 2);
    assert_eq!(read(&[], "plain"), Some(vec![]));
    assert_eq!(read(&[0, 2, 1, 2, 2, 16], "abcd").unwrap().len(), 2);
    assert_eq!(read(&[0, 2, 1], "🐻").unwrap().len(), 1);
    let ascii = "x".repeat(65536);
    assert_eq!(read(&[65535, 1, 1], &ascii).unwrap()[0].range, 65535..65536);
    assert!(read(&[65535, 2, 1], &ascii).is_none());
    let mixed = "aЖ🐻b";
    assert_eq!(read(&[1, 3, 1], mixed).unwrap()[0].range, 1..4);
    for (words, code) in [
        (&[1, 2, 1][..], mixed),
        (&[3, 1, 1], mixed),
        (&[0, 1, 1], "🐻"),
        (&[1, 1, 1], "🐻"),
        (&[0, 1, 0], "a"),
        (&[0, 1, 1000], "a"),
        (&[0, 1, u32::MAX], "a"),
        (&[0, 0, 1], "a"),
        (&[4, 1, 1], "abcd"),
        (&[0, 5, 1], "abcd"),
        (&[u32::MAX, 1, 1], "abcd"),
        (&[1, u32::MAX, 1], "abcd"),
        (&[0, 1, 1, 1, 1, 0], "abcd"),
        (&[0, 3, 1, 2, 1, 1], "abcd"),
        (&[2, 1, 1, 0, 1, 1], "abcd"),
    ] {
        assert!(read(words, code).is_none(), "{words:?}");
    }
    for count in 1..24 {
        if count != 12 {
            assert!(decode(&vec![0; count], "let value = 1").is_none());
        }
        if count < 12 {
            let mut short = packet(&[0, 3, 25]);
            short.resize(12 + count, 0);
            assert!(decode(&short, "let value = 1").is_none());
        }
    }
    let excess: Vec<_> = (0..=MAXIMUM_SPANS as u32).flat_map(|i| [i, 1, 1]).collect();
    assert!(read(&excess, &"a".repeat(MAXIMUM_SPANS + 1)).is_none());
}

#[test]
fn random_wire_packets() {
    let mut state = 0x1f012a345987bcde_u64;
    for size in 0..2048 {
        let bytes: Vec<_> = (0..size % 193)
            .map(|_| {
                state ^= state << 13;
                state ^= state >> 7;
                state ^= state << 17;
                state as u8
            })
            .collect();
        if let Some(spans) = decode(&bytes, "let 🐻 = \"e\u{301}\"\n") {
            assert!(spans.len() <= MAXIMUM_SPANS);
            assert_eq!(bytes.len() % 12, 0);
        }
    }
}

#[test]
fn python_3_labels_use_python_syntax() {
    let mut tokenizer = tokenizer();
    let code = "for i in range(5):\n    print(i)";
    let diff = "@@ -0,0 +1,2 @@\n+for i in range(5):\n+    print(i)\n";
    for (label, canonical, source) in [("python3", "python", code), ("Py3", "python", code), ("diff-python3", "diff-python", diff)] {
        let expected = spans(&mut tokenizer, canonical, source);
        assert!(!expected.is_empty(), "{canonical}");
        let actual = tokenizer.tokenize(label, source).and_then(|reply| decode(&reply, source));
        assert_eq!(actual, Some(expected), "{label}");
    }
}

#[test]
fn golang_labels_use_go_syntax() {
    let code = "import \"fmt\"\n";
    let diff = "@@ -0,0 +1 @@\n+import \"fmt\"\n";
    let mut tokenizer = tokenizer();
    for (label, canonical, source) in [("golang", "go", code), ("GoLang", "go", code), ("diff-golang", "diff-go", diff)] {
        let expected = spans(&mut tokenizer, canonical, source);
        assert!(!expected.is_empty(), "{canonical}");
        let request = Request::new(source, label).unwrap_or_else(|| panic!("missing highlighting request for {label}"));
        assert_eq!(request.language, canonical);
        assert_eq!(Request::parse(&request.payload()), Some(request));
        assert_eq!(spans(&mut tokenizer, label, source), expected, "{label}");
    }
}

#[test]
fn punctuation_in_labels_and_diff() {
    let mut tokenizer = tokenizer();
    for (label, id, code) in [("C++", "cpp", "int answer = 42;"), ("C#", "csharp", "int answer = 42;"), ("F#", "fsharp", "let answer = 42")]
    {
        let diff = format!("@@ -1 +1 @@\n {code}\n+{code}\n");
        for (prefix, code) in [("", code), ("DiFf-", diff.as_str())] {
            let name = format!("{prefix}{label}");
            let key = format!("{}{id}", prefix.to_lowercase());
            let expected = tokenizer.tokenize(&key, code).unwrap();
            assert!(!expected.is_empty());
            assert_eq!(normalized_language(&name), Some(key));
            assert_eq!(tokenizer.tokenize(&name, code), Some(expected));
        }
    }
    assert_eq!(normalized_language("Diff-Swift").as_deref(), Some("diff-swift"));
    for label in ["C+++", "F##", "diff-C+++", "diff-diff-C++", "diff-", "-swift", "diff-unknown", "diff-diff-swift", "diff-swift\0"] {
        assert_eq!(normalized_language(label), None);
    }
}

#[test]
fn exact_snippet_spans() {
    let mut tokenizer = tokenizer();
    assert!(SUPPORTED.len() > 400);
    for (language, code, expected) in SNIPPETS.into_iter().chain([
        (
            "swift",
            "let 名 = \"🐻👩🏽‍💻e\u{301}\0\" // Привет 🚀\nfunc run() -> Int { return 42 }\n",
            "0 3 25 6 1 20 8 14 16 23 12 1 36 4 25 41 3 28 44 2 6 47 2 20 50 3 27 54 1 6 56 6 25 63 2 10 66 1 6",
        ),
        ("diff-swift", "@@ -1,2 +1,2 @@\n let a = 1\n-let b = 2\n+let b = 3\n", "17 3 25 23 1 20 25 1 10 27 11 13 38 11 19"),
    ]) {
        let reply = tokenizer.tokenize(language, code).unwrap();
        let actual = decode(&reply, code)
            .unwrap()
            .iter()
            .map(|s| format!("{} {} {}", s.range.start, s.range.len(), s.kind as u8))
            .collect::<Vec<_>>()
            .join(" ");
        assert_eq!(actual, expected, "{language}");
        assert!(decode(&reply[..reply.len() - 1], code).is_none());
    }
}

#[test]
fn palette_limits_and_concurrent_requests() {
    let mut tokenizer = tokenizer();
    for (lang, code) in [("swift", "let value = 42\n"), ("javascript", "const value = true;\n"), ("python", "value = True\n")] {
        assert!(!spans(&mut tokenizer, lang, code).is_empty());
    }
    let code = "let bear = \"🐻\0e\u{301}\"\nlet value = 42\n";
    let at = code[..code.find("42").unwrap()].encode_utf16().count();
    assert!(spans(&mut tokenizer, "swift", code).contains(&Span { range: at..at + 2, kind: TokenKind::Number }));
    for (lang, code, kind) in [
        ("javascript", "function run(value) { return value; }", TokenKind::Function),
        ("javascript", "const pattern = /a+/g;", TokenKind::Regex),
        ("css", "a { color: red !important; }", TokenKind::Important),
        ("bash", "echo \"$value\"", TokenKind::Variable),
    ] {
        assert!(spans(&mut tokenizer, lang, code).iter().any(|s| s.kind == kind));
    }
    assert!(tokenizer.tokenize("../../swift", "let x = 1").is_none());
    assert!(tokenizer.tokenize("swift", &"x".repeat(65537)).is_none());
    let shared = std::sync::Mutex::new(tokenizer);
    std::thread::scope(|scope| {
        for worker in 0..4 {
            let shared = &shared;
            scope.spawn(move || {
                for i in (worker..64).step_by(4) {
                    spans(&mut shared.lock().unwrap(), "swift", &format!("let value{i} = {i}\n"));
                }
            });
        }
    });
}

#[test]
fn large_blocks_and_long_lists() {
    let mut tokenizer = tokenizer();
    for (lang, line) in [
        ("swift", "func item(_ value: Int) -> String {\n    let label = \"item \\(value)\"\n    return value > 5 ? label : \"small\"\n}\n"),
        ("python", "def item(value):\n    label = f\"item {value}\"\n    return label if value > 5 else \"small\"\n\n"),
        ("javascript", "function item(value) {\n    const label = `item ${value}`;\n    return value > 5 ? label : \"small\";\n}\n"),
    ] {
        let count = spans(&mut tokenizer, lang, &line.repeat(60000 / line.len())).len();
        assert!((1..MAXIMUM_SPANS).contains(&count));
    }
    let code: String = (0..1400).map(|i| format!("    \"src/*/file{i}/*.swift\",\n")).collect();
    for lang in ["javascript", "python", "go", "bash"] {
        assert!(spans(&mut tokenizer, lang, &code).len() >= 1400);
    }
}

#[test]
fn deep_and_long_code_on_a_small_stack() {
    std::thread::Builder::new()
        .stack_size(512 << 10)
        .spawn(|| {
            let mut tokenizer = tokenizer();
            let nested = "`${".repeat(200) + "1" + &"}`".repeat(200);
            for (lang, code) in [
                ("javascript", nested),
                ("javascript", "(".repeat(60000)),
                ("markup", "<a b='c'>".repeat(6000)),
                ("markdown", "[*_`".repeat(12000)),
                ("bash", "\"$(".repeat(9000)),
                ("swift", "\"\\(".repeat(9000)),
                ("json", "[{\"a\":1},".repeat(6500)),
                ("css", "a{b:url(".repeat(8000)),
            ] {
                let first = tokenizer.tokenize(lang, &code);
                assert_eq!(first, tokenizer.tokenize(lang, &code), "{lang}");
                if let Some(reply) = first {
                    assert!(decode(&reply, &code).is_some());
                }
            }
        })
        .unwrap()
        .join()
        .unwrap();
}

#[test]
fn crash_window_and_retry_delays() {
    let mut state = Recovery::default();
    for (key, time) in [("a", 0.), ("b", 100.), ("c", 600.)] {
        state.crashed(key, "swift", time);
    }
    assert!(!state.contains("other", "swift", 601.));
    state.crashed("d", "swift", 602.);
    assert!(state.contains("other", "swift", 901.));
    assert!(!state.contains("other", "c", 901.));
    assert!(!state.contains("other", "swift", 902.));
    for delay in [0.25, 0.5, 1., 2., 4., 8., 16., 30., 30.] {
        state.record_transient("a", 10.);
        assert!(state.contains("a", "c", 10. + delay - 0.01));
        assert!(!state.contains("a", "c", 10. + delay));
    }
    state.record_transient("a", 310.);
    assert!(!state.contains("a", "c", 310.25));
    state.succeeded("a");
    assert!(!state.contains("a", "c", 310.));
}

#[test]
fn language_aliases_keep_the_diff_prefix_in_requests() {
    for (input, expected) in [("RUST", "rust"), ("Diff-Swift", "diff-swift"), ("DIFF-C++", "diff-cpp"), ("F#", "fsharp")] {
        let request = Request::new("x", input).unwrap();
        assert_eq!(request.language, expected);
        assert_eq!(Request::parse(&request.payload()).as_ref(), Some(&request));
    }
}
