mod support;

use code_highlight::{Span, Tokenizer, decode};
use support::cases::{Random, Rules, grammar, single};

fn spans(tokenizer: &mut Tokenizer, code: &str) -> Option<Vec<Span>> {
    decode(&tokenizer.tokenize("javascript", code)?, code)
}

fn bilingual(pattern: &str) -> Vec<u8> {
    grammar(&[pattern.into()], &[vec![Rules { name: "keyword", patterns: vec![0] }]], &[("javascript", 0), ("swift", 0)])
}

fn found(pattern: &str, code: &str) -> Option<Vec<String>> {
    let units: Vec<_> = code.encode_utf16().collect();
    let [one, two] = [single(pattern), bilingual(pattern)].map(|data| spans(&mut Tokenizer::new(data)?, code));
    assert_eq!(one, two, "{pattern}");
    one?.into_iter().map(|span| String::from_utf16(&units[span.range]).ok()).collect()
}

#[test]
fn patterns_find_the_expected_text() {
    for (pattern, code, expected) in [
        ("/a|ab/,,", "ab b", "a"),
        ("/(?:a|ab)(?:c|bcd)/,,", "abcd", "abcd"),
        ("/a{2,3}/,,", "aaaaaaa a", "aaaaaa"),
        ("/a{2}b{0,1}/,,", "aab aa", "aabaa"),
        ("/a{,2}/,,", "aa a{,2}", "a{,2}"),
        ("/<.+?>/,,", "<a><b>", "<a><b>"),
        ("/<.+>/,,", "x<a> <b>x", "<a> <b>"),
        ("/x*?y/,,", "zxxy", "xxy"),
        ("/a*+b/,,", "aaab", "aaab"),
        ("/a*+a/,,", "aaa", ""),
        ("/(['\"])(?:\\\\.|(?!\\1)[^\\\\])*\\1/,,", "'a\"\\'b' \"c", "'a\"\\'b'"),
        ("/(a)|b\\1/,,", "ba b", "a"),
        ("/(?:(a)|b)*\\1c/,,", "abac", "abac"),
        ("/\\w+(?=\\()/,,", "f(g)h(", "fh"),
        ("/\\b\\w+(?!\\w|:)/,,", "ab: cd", "cd"),
        ("/(?=(a+))\\1b/,,", "aab", "aab"),
        ("/(?!(a)b)./,,", "ab", "b"),
        ("/^a/,,", "a\na", "a"),
        ("/^a/m,,", "a\na", "aa"),
        ("/a$/,,", "a\na", "a"),
        ("/a$/m,,", "a\r\na", "aa"),
        ("/a.b/,,", "a\nba\rba\u{c}ba b", "a b"),
        ("/\\bfoo\\b/,,", "foo_ foo(food", "foo"),
        ("/\\Boo\\b/,,", "foo oo", "oo"),
        ("/[a-c]+/i,,", "aBCd", "aBC"),
        ("/[^a-c]+/i,,", "aBxC", "x"),
        ("/STRASSE/i,,", "Strasse", "Strasse"),
        ("/(x)\\1/i,,", "xX", "xX"),
        ("/[\\]\\-^]+/,,", "a]-^b", "]-^"),
        ("/[]a]+/,,", "]a", "]a"),
        ("/[^]]+/,,", "a]", "a"),
        ("/[+-]/,,", "a-b", "-"),
        ("/[\\w.-]+/,,", "a.b-c d", "a.b-cd"),
        ("/\\x41\\t\\S/,,", "A\tb", "A\tb"),
        ("/[\\x80-\\xFF]+/,,", "aéя", "éя"),
        ("/\\u00e9+/,,", "eéé", "éé"),
        ("/[\\u2190\\u2191x]/,,", "a↑x←", "↑x←"),
        ("/[^\\u2190a]+/,,", "aéb", "éb"),
        ("/\\ud83d\\ude00/,,", "a😀", "😀"),
        ("/[\\ud800-\\udbff][\\udc00-\\udfff]/,,", "a😀b", "😀"),
        ("/[\\uD800-\\uDFFF]{2}/,,", "é😀", "😀"),
        ("/(?:a*)*b/,,", "aab", "aab"),
        ("/(?:a?){3}b/,,", "ab", "ab"),
        ("/(?:a|b*?)+c/,,", "abac", "abac"),
        ("/(?:ab?)*?c/,,", "aabc", "aabc"),
        ("/(?:x{2}|y)+/,,", "xxyxz", "xxy"),
        ("/\\{\\}/,,", "{}", "{}"),
        ("/a{x}/,,", "a{x}", "a{x}"),
        ("/(^|=)b/l,,", "b=b", "bb"),
        ("/(\\s)b/l,,", "ab b", "b"),
        ("/(?:c|(a))b/l,,", "cbab", "cbb"),
        ("/(?:ab|abc|a|abcd|b)e/,,", "abcde abce abe ae ce", "abcdeabceabeae"),
        ("/\\b(?:in|int|if|import|interface|for)\\b/,,", "int inte interface in import imports", "intinterfaceinimport"),
        ("/(?:a|ab|abc|abd|b|)c/,,", "abdc c", "abdcc"),
        ("/(?:x|^|yy|zz|q)a/,,", "a xa yya za", "axayya"),
        ("/(?:[ab]|ac|$|d|e)x?/,,", "acdx", "adx"),
        ("/(?!b)[a-c]+/,,", "bbacb", "acb"),
        ("/(?!ab)[a-c]/,,", "abcaab", "bcab"),
        ("/(?=[bc])(?:ab|c|b.)/,,", "abcab!", "bcb!"),
        ("/a(?!b)/,,", "ab a", "a"),
        ("/a(?=b)/,,", "a ab", "a"),
        ("/(?=(a)|b)\\1c?/,,", "ac", "ac"),
        ("/(?:(?!\\})[^{])+/,,", "a{b}c", "abc"),
        ("/^b|\\bc/,,", "ab b c", "c"),
        ("/z{3}/,,", "zz zzz", "zzz"),
        ("/(?:ab){2,}$/,,", "abab ababab", "ababab"),
    ] {
        assert_eq!(found(pattern, code).unwrap().concat(), expected, "{pattern}");
    }
}

#[test]
fn large_choices_and_capture_numbers() {
    let choices = format!("/(?:{}a)+/,,", "a|b|".repeat(126));
    assert_eq!(found(&choices, "abba").unwrap(), ["abba"]);
    let groups = format!("/(a){}(b)\\1/,,", "()".repeat(15));
    assert_eq!(found(&groups, "aba abb").unwrap(), ["aba"]);
}

#[test]
fn broken_patterns_and_grammars() {
    let rules = |patterns| [vec![Rules { name: "keyword", patterns }]];
    let names = [("javascript", 0), ("swift", 0)];
    for pattern in [
        "/[/,,",
        "/a(/,,",
        "/a)/,,",
        "/*a/,,",
        "/a|+/,,",
        "/^*/,,",
        "/a{3,2}/,,",
        "/[b-a]/,,",
        "/[\\w-.]/,,",
        "/\\2(a)/,,",
        "/\\/,,",
        "/\\xg0/,,",
        "/(?<a>b)/,,",
        "/a/,,0",
    ] {
        assert_eq!(found(pattern, "ab"), None, "{pattern}");
        assert_eq!(Tokenizer::new(bilingual(pattern)).and_then(|mut t| t.tokenize("javascript", "ab")), None, "{pattern}");
    }
    let deep = format!("/{}a{}/,,", "(".repeat(300), ")".repeat(300));
    assert_eq!(found(&deep, "a"), None);
    assert_eq!(Tokenizer::new(bilingual(&deep)).and_then(|mut t| t.tokenize("javascript", "a")), None);
    for pattern in ["/.+/,,0", "/[/,,"] {
        assert!(Tokenizer::new(single(pattern)).unwrap().tokenize("javascript", "value").is_none());
    }
    let whole = grammar(&["/a/,,".into(), "/b/,x,0".into()], &rules(vec![0, 1]), &names);
    for cut in 0..whole.len() {
        assert!(Tokenizer::new(whole[..cut].to_vec()).is_none(), "{cut}");
    }
    assert!(Tokenizer::new(whole).is_some());
    assert!(Tokenizer::new(grammar(&["/a/,,".into()], &rules(vec![1]), &names)).is_none());
    assert!(Tokenizer::new(single("/a/,,7")).is_none());
    assert!(Tokenizer::new(bilingual("/a/,,7")).is_none());
    assert_eq!(Tokenizer::new(bilingual("/a/,,")).unwrap().tokenize("python", "a"), Some(vec![]));
    assert_eq!(Tokenizer::new(single("/a/,,")).unwrap().tokenize("python", "a"), Some(vec![]));
}

#[test]
fn javascript_grammar_rejects_broken_rules_and_excessive_backtracking() {
    let rules = [vec![Rules { name: "keyword", patterns: vec![0] }]];
    let code = "a".repeat(65535) + "!";
    for (pattern, text) in [
        ("/.+/,,0", "value"),
        ("/[/,,", "value"),
        ("/^(a+)+$/,,", &code),
        ("/^(a|aa)+$/,,", &code),
        ("/^(a+a+)+$/,,", &code),
        ("/^([a-zA-Z]+)*$/,,", &code),
    ] {
        let mut data = grammar(&[pattern.into()], &rules, &[("javascript", 0)]);
        let title = data.len() - 12;
        data[title..title + 10].copy_from_slice(b"JavaScript");
        assert_eq!(Tokenizer::new(data).unwrap().tokenize("javascript", text), None, "{pattern}");
    }
}

#[test]
fn nesting_aliases_and_greedy_replacement() {
    let rule = |name, index| Rules { name, patterns: vec![index] };
    let kinds = |patterns: [&str; 2], rules: &[Vec<Rules>], code: &str| {
        let data = grammar(&patterns.map(Vec::from), rules, &[("javascript", 0), ("swift", rules.len() - 1)]);
        spans(&mut Tokenizer::new(data).unwrap(), code)
            .unwrap()
            .into_iter()
            .map(|span| format!("{}:{}", &code[span.range], span.kind.theme_key()))
            .collect::<Vec<_>>()
    };
    let string = "/\"[^\"]*\"/,,";
    let rules = [vec![rule("string", 0), rule("comment", 1)]];
    assert_eq!(kinds([string, "/#.*/y,,"], &rules, "\"a\" # \"b\" c"), ["\"a\":string", "# \"b\" c:comment"]);
    assert_eq!(kinds([string, "/#.*/,,"], &rules, "# \"b\" c"), ["# :comment", "\"b\":string"]);
    assert_eq!(
        kinds(["/\"[^\"]*\"/,,1", "/\\d+/,,"], &[vec![rule("string", 0)], vec![rule("number", 1)]], "\"a1b\" 2"),
        ["\"a:string", "1:number", "b\":string"]
    );
    assert_eq!(kinds(["/a/,number,", "/b/,unknown,"], &[vec![rule("keyword", 0), rule("string", 1)]], "ab"), ["a:number", "b:string"]);
    assert_eq!(
        kinds(
            ["/<[^>]*>/,,", "/\\S+/,,"],
            &[vec![rule("embedded-language", 0), rule("embedded-language-name", 1)], vec![rule("keyword", 1)]],
            "swift <let x>"
        ),
        ["<let:keyword", "x>:keyword"]
    );
}

#[test]
fn work_limit_on_a_full_request() {
    let code = "a".repeat(65535) + "!";
    for pattern in ["^(a+)+$", "^(a|aa)+$", "^(a+a+)+$", "^([a-zA-Z]+)*$", "(?:a|aa)+$", "(?:a*)*[^a]{2}", "(a+)+$", "(?=(?:a|b|ab)+$)a"] {
        assert_eq!(found(&format!("/{pattern}/,,"), &code), None, "{pattern}");
    }
    assert!(found("/(?:a*)*b/,,", &code).unwrap().is_empty());
    for pattern in ["/[^!]+!/,,", "/(?:\\\\.|[^\\\\!])*!/,,"] {
        assert_eq!(found(pattern, &code).unwrap(), [code.as_str()]);
    }
}

enum Node {
    Word(String),
    Set(&'static str),
    Boundary(&'static str),
    Sequence(Vec<Node>),
    Choice(Vec<Node>),
    Repeat(Box<Node>, usize, usize, bool),
    Look(Box<Node>, bool),
}

impl Node {
    fn source(&self) -> String {
        match self {
            Self::Word(word) => word.clone(),
            Self::Set(set) => format!("[{set}]"),
            Self::Boundary(value) => value.to_string(),
            Self::Sequence(items) => items.iter().map(Self::source).collect(),
            Self::Choice(items) => format!("(?:{})", items.iter().map(Self::source).collect::<Vec<_>>().join("|")),
            Self::Repeat(body, min, max, lazy) => format!("(?:{}){{{min},{max}}}{}", body.source(), if *lazy { "?" } else { "" }),
            Self::Look(body, negative) => format!("(?{}{})", if *negative { "!" } else { "=" }, body.source()),
        }
    }

    fn ends(&self, code: &str, at: usize) -> Vec<usize> {
        let word = |i| code.as_bytes().get(i).is_some_and(|&byte| byte != b' ');
        let advance = |places: Vec<usize>, node: &Node| places.into_iter().flat_map(|p| node.ends(code, p)).collect::<Vec<_>>();
        let single = |ok: bool, pos| ok.then_some(pos).into_iter().collect();
        match self {
            Self::Word(text) => single(code[at..].starts_with(text), at + text.len()),
            Self::Set(set) => single(code.as_bytes().get(at).is_some_and(|b| set.as_bytes().contains(b)), at + 1),
            Self::Boundary("^") => single(at == 0, at),
            Self::Boundary("$") => single(at == code.len(), at),
            Self::Boundary(_) => single(word(at.wrapping_sub(1)) != word(at), at),
            Self::Sequence(items) => items.iter().fold(vec![at], advance),
            Self::Choice(items) => items.iter().flat_map(|item| item.ends(code, at)).collect(),
            Self::Look(body, negative) => single(body.ends(code, at).is_empty() == *negative, at),
            Self::Repeat(body, min, max, lazy) => {
                fn repeated(body: &Node, code: &str, at: usize, min: usize, max: usize, lazy: bool) -> Vec<usize> {
                    let mut ends = Vec::new();
                    if min == 0 && lazy {
                        ends.push(at);
                    }
                    if max > 0 {
                        for end in body.ends(code, at) {
                            ends.extend(repeated(body, code, end, min.saturating_sub(1), max - 1, lazy));
                        }
                    }
                    if min == 0 && !lazy {
                        ends.push(at);
                    }
                    ends
                }
                repeated(body, code, at, *min, *max, *lazy)
            }
        }
    }
}

fn solid(random: &mut Random, depth: usize) -> Node {
    match random.below(if depth == 0 { 3 } else { 5 }) {
        0 => Node::Set(random.one(&["ab", "bc", "a ", "abc"])),
        1 | 2 => Node::Word((0..=random.below(3)).map(|_| char::from(b"abc"[random.below(3)])).collect()),
        3 => Node::Choice((0..=random.below(8)).map(|_| solid(random, depth - 1)).collect()),
        _ => Node::Sequence(vec![node(random, depth - 1), solid(random, depth - 1)]),
    }
}

fn node(random: &mut Random, depth: usize) -> Node {
    match random.below(if depth == 0 { 5 } else { 11 }) {
        0 | 1 => solid(random, 0),
        2 => Node::Boundary(random.one(&["^", "$", "\\b", "\\b"])),
        3 | 4 => solid(random, depth),
        5 | 6 => Node::Sequence((0..=random.below(4)).map(|_| node(random, depth - 1)).collect()),
        7 => Node::Choice((0..=random.below(6)).map(|_| node(random, depth - 1)).collect()),
        8 | 9 => {
            let min = random.below(3);
            Node::Repeat(Box::new(solid(random, depth - 1)), min, min + random.below(4), random.below(2) == 0)
        }
        _ => Node::Look(Box::new(node(random, depth - 1)), random.below(2) == 0),
    }
}

#[test]
fn random_patterns_agree_with_a_plain_matcher() {
    let mut random = Random::new(7);
    for _ in 0..3000 {
        let expression = node(&mut random, 3);
        let pattern = format!("/{}/y,,", expression.source());
        let mut tokenizers = [single(&pattern), bilingual(&pattern)].map(|data| Tokenizer::new(data).unwrap());
        for _ in 0..4 {
            let code: String = (0..=random.below(12)).map(|_| char::from(b"abc ab"[random.below(6)])).collect();
            let first = (0..code.len()).find_map(|start| expression.ends(&code, start).first().map(|&end| start..end));
            let [actual, other] = tokenizers.each_mut().map(|tokenizer| spans(tokenizer, &code).unwrap());
            assert_eq!(actual, other, "{pattern} in {code}");
            match first {
                Some(range) if !range.is_empty() => {
                    assert_eq!(actual.first().map(|s| s.range.start), Some(range.start), "{pattern} in {code}")
                }
                None => assert!(actual.is_empty(), "{pattern} in {code}"),
                _ => {}
            }
        }
    }
}

#[test]
fn case_insensitive_character_ranges_preserve_ascii_bounds() {
    for (pattern, code, expected) in [
        ("/[@-\\[]+/i,,", "@AaZz[0", "@AaZz["),
        ("/[^@-\\[]+/i,,", "@AaZz[0!", "0!"),
    ] {
        assert_eq!(found(pattern, code), Some(vec![expected.to_owned()]), "{pattern} in {code}");
    }
}
