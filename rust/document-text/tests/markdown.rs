mod common;
#[path = "common/source.rs"]
mod source;

use common::{Case, compare};
use source::{Source, addresses};
use telegram_document_text::{Address, Span, markdown};

const MARKS: &str = "*¦**¦***¦_¦__¦~¦~~¦`¦``¦```¦[¦]¦(¦)¦<¦>¦!¦![¦^[¦\\¦\\*¦&¦&amp;¦&#65;¦&#x41;¦&#0;¦&nope;¦\"¦'¦|¦:¦=¦-¦--\
¦---¦+¦#¦$¦$$¦\\(¦\\)¦\\[¦\\]¦/¦//¦.¦,¦;¦?¦@¦%¦%20¦ ¦  ¦\t¦\n¦\n\n¦  \n¦\\\n¦\n> ¦\n- ¦\n1. ¦\n    ¦\n# ¦\n```\n¦\n~~~\n\
¦\n| a | b |\n|---|:-:|\n| 1 | 2 |\n¦</b>¦<b>¦<br/>¦<div>¦</div>¦<!-- x -->¦<?x?>¦<![CDATA[x]]>¦<!X y>¦<a href=\"x\">\
¦<a href='x' b=c d>¦<script>¦</script>¦<pre>¦</pre>¦<td>¦<x-y>¦<http://a.b>¦<me@a.b>¦[a]¦[a]: /u 'T'\n¦[a][b]\
¦[b]: <x y> \"t\n u\"\n¦^[k]: v\n¦^[t][k]¦^[t](x)¦[a](/u)¦[a](<x y> 'T')¦![i](/p \"T\")¦[a](http://x.y)¦\\|";
const WORDS: &str = "a¦b¦word¦Text¦1¦23¦www.a.com¦http://a.b/c¦https://é.com/x?y=(z)¦ftp://q.w¦me@x.org¦mailto:me@x.org\
¦xmpp:a@b.c/d¦a_b_c¦x*y¦tg://resolve?domain=x";
const LETTERS: &str = "\u{301}¦\u{600}¦\u{200d}¦\u{a0}¦\u{200b}¦\u{2028}¦\u{85}¦\r¦\r\n¦\0¦\u{3000}¦\u{202e}¦\u{903}¦\u{ad}¦\u{b}\
¦\u{c}¦\u{1680}¦\u{110bd}¦é¦e\u{301}¦İ¦ß¦ǅ¦ﬁ¦Å¦\u{212b}¦한¦\u{1112}\u{1161}\u{11ab}¦漢¦½¦٣¦\u{20e3}¦\u{fe0f}¦—¦«¦“¦。¦😀\
¦\u{fffc}¦\u{ffff}¦𝒳¦\u{e33}";
const LINES: &str = "# H¦## H ##¦### ¦#H¦Title\n===¦Title\n---¦---¦***¦* a¦- a¦+ b¦- [ ] t¦10) x¦1. a¦2. b¦999999999. x¦1234567890. x\
¦    code¦\tcode¦ \tcode¦> q¦>q¦>> qq¦> - a¦- > b¦-¦1.¦```swift¦```¦~~~~ a b¦~~~~¦``` a`b¦| a | b |¦|---|---|¦a | b¦--- | :--\
¦|:-:|¦| 1 | 2 | 3 |¦| x¦|¦$$¦$$x+1$$¦b $$¦\\[¦x^2 \\]¦\\[ y \\]¦$a+b$¦$5 and $6$¦\\(z\\) \\(q¦<div>¦</div>¦<!-- c¦-->¦<pre>\
¦</pre>¦<script>x</script>¦<b>i</b>¦<?p¦?>¦¦  ¦\t¦[r]: /url \"t\"¦[r]:¦/url2¦'title'¦[R]¦text [r] text¦^[r]: {x}¦^[abc][r]\
¦lazy¦  indented¦     five¦a  ¦b\\¦<td>x</td>¦&lt;¦# *e* `c`¦a\tb";
const PREFIXES: &str = "> ¦>¦- ¦  ¦    ¦   ¦\t¦1. ¦ ¦* ¦> > ¦-\t¦  - ";
const FORMULAS: &str =
    "$¦$$¦\\¦\\(¦\\)¦\\[¦\\]¦`¦``¦ ¦\n¦\n$$\n¦\n```\n¦a¦1¦9¦0¦x^2¦{¦}¦5\u{301}¦9\u{301}¦\n\n¦    $$¦   \\]\n";
const TICKS: &str = "`¦`¦\u{1fef}¦\u{1fef}¦$a$¦\\(b\\)¦\\¦\u{301}¦\u{600}¦ ";
const EQUAL_LETTERS: &str = "\u{105c9}=\u{105d2}\u{307}¦\u{105e4}=\u{105da}\u{307}¦\u{11383}=\u{11382}\u{113c9}¦\u{11385}=\u{11384}\u{113bb}\
¦\u{1138e}=\u{1138b}\u{113c2}¦\u{11391}=\u{11390}\u{113c9}¦\u{113c5}=\u{113c2}\u{113c2}¦\u{113c7}=\u{113c2}\u{113b8}\
¦\u{113c8}=\u{113c2}\u{113c9}¦\u{16121}=\u{1611e}\u{1611e}¦\u{16122}=\u{1611e}\u{16129}¦\u{16123}=\u{1611e}\u{1611f}\
¦\u{16124}=\u{16129}\u{1611f}¦\u{16125}=\u{1611e}\u{16120}¦\u{16126}=\u{16121}\u{1611f}¦\u{16127}=\u{16122}\u{1611f}\
¦\u{16128}=\u{16121}\u{16120}¦\u{16d68}=\u{16d67}\u{16d67}¦\u{16d69}=\u{16d63}\u{16d67}¦\u{16d6a}=\u{16d69}\u{16d67}";
const HTML: &str = "<p>¦</p>¦<br>¦<b>¦<pre>¦</pre>¦<td>¦</td>¦<th x='>'>¦<script>¦</script>¦<style a=\"¦\">¦</style >¦<!--¦-->¦<?\
¦?>¦<![CDATA[¦]]>¦<!d>¦<h1>¦<DIV>¦<x-y:z>¦</¦<¦&amp;¦&nbsp;¦&#65;¦&#x1F600;¦&#+66;¦&#x+42;¦&#xD800;¦&#0;¦&#99999999999;¦&\0amp;\
¦&amp¦&copy;¦&;¦&#;¦&#x;¦&#00000000000000000000000000065;¦&#000000000000000000000000000065;¦&#13;¦&#10;¦&#32;¦&hellip;¦&hellipx;\
¦ ¦  ¦\n¦\r\n¦\t¦\u{c}¦\u{b}¦a¦text¦\"¦'¦>¦é¦漢¦\0";

fn mixed(source: &mut Source, most: usize, shares: &[(usize, &'static str)]) -> String {
    let count = 1 + source.random.below(most);
    let whole = shares.iter().map(|(share, _)| share).sum();
    (0..count)
        .map(|_| {
            let mut place = source.random.below(whole);
            let list = shares.iter().find(|(share, _)| {
                let is_here = place < *share;
                place = place.saturating_sub(*share);
                is_here
            });
            source.pick(list.unwrap().1)
        })
        .collect()
}

fn inline(source: &mut Source, most: usize) -> String {
    mixed(source, most, &[(11, MARKS), (7, WORDS), (2, LETTERS)])
}

fn document(source: &mut Source) -> String {
    let mut text = String::new();
    for _ in 0..=source.random.below(13) {
        for _ in 0..source.random.below(8) / 5 {
            text += source.pick(PREFIXES);
        }
        text += &match source.random.below(3) {
            0 => inline(source, 7),
            _ => source.pick(LINES).to_owned(),
        };
        text += source.pick("\n¦\n¦\n¦\n¦\r\n¦\n\n¦\r");
    }
    text
}

fn case(mode: &str, input: impl Into<Vec<u8>>) -> Case {
    (mode.to_owned(), input.into())
}

fn random_cases() -> Vec<Case> {
    let mut source = Source::new(4495);
    let mut cases = Vec::new();
    for (start, end) in [("", ""), ("> ", ""), ("- ", "  ")] {
        for line in ["===", " ===", "b", "    b", "|-|", "[b]: /b\n===\nb"] {
            let text = format!("{start}[a]:\n{end} /u\n{end}{line}\n{end} [a]\n{end}c");
            cases.push(case("document", text));
        }
    }
    for _ in 0..1200 {
        cases.push(case("document", document(&mut source)));
        cases.push(case("md", document(&mut source)));
        cases.push(case("md", inline(&mut source, 14)));
        cases.push(case("prepare", mixed(&mut source, 18, &[(9, FORMULAS), (1, LETTERS)])));
    }
    for _ in 0..600 {
        cases.push(case("blocks", mixed(&mut source, 15, &[(1, HTML)])));
        let document = document(&mut source);
        cases.push(case("document", source.damaged(document)));
    }
    for index in 0..60 {
        let units = document(&mut source);
        let units = std::iter::once(0xfeff).chain(units.encode_utf16());
        let bytes: Vec<u8> = match index % 2 {
            0 => units.flat_map(u16::to_le_bytes).collect(),
            _ => units.flat_map(u16::to_be_bytes).collect(),
        };
        let end = bytes.len() - index % 5;
        cases.push(case("document", &bytes[..end]));
    }
    for _ in 0..8 {
        let mut bytes = document(&mut source).into_bytes();
        bytes.truncate(120);
        for end in 0..=bytes.len() {
            cases.push(case("document", &bytes[..end]));
        }
    }
    for (letter, parts) in EQUAL_LETTERS.split('¦').filter_map(|pair| pair.split_once('=')) {
        cases.push(case("document", format!("[{letter}]: /u\n\n[{parts}] [x](y '{letter}')[x](y '{parts}')")));
    }
    for _ in 0..600 {
        cases.push(case("prepare", mixed(&mut source, 12, &[(1, TICKS)])));
    }
    cases
}

fn limit_cases() -> Vec<Case> {
    let mut cases = Vec::new();
    let mut add = |mode: &str, limit: usize, input: &dyn Fn(usize) -> String| {
        for count in [limit - 1, limit, limit + 1] {
            cases.push(case(mode, input(count)));
        }
    };
    let lines = |count: usize, line: &str| format!("{line}\n").repeat(count);
    add("prepare", 2_097_152, &|count| lines(count / 64, &"a".repeat(63)) + &"b".repeat(count % 64));
    add("prepare", 32_768, &|count| "я".repeat(count) + "\nend");
    add("prepare", 32_766, &|count| "a".repeat(count) + "😀");
    add("prepare", 65, &|count| ">".repeat(count) + "\u{301}");
    add("prepare", 65, &|count| "> ".repeat(count) + "x");
    add("prepare", 96, &|count| " ".repeat(count) + "x");
    add("prepare", 97, &|count| " ".repeat(count) + "\u{301}x");
    add("prepare", 24, &|count| "\t".repeat(count) + "x");
    add("prepare", 8_000, &|count| lines(count / 2, "<b></b>") + &"<br>".repeat(count % 2));
    add("prepare", 64, &|count| "<b>".repeat(count) + &"<br><x/>".repeat(9));
    add("prepare", 200, &|count| lines(count, "$x$ \\(y"));
    add("prepare", 256, &|count| format!("${}$ $${0}$$", "é".repeat(count)));
    add("prepare", 4_096, &|count| format!("$$\n{}\n\n  \n$$\n", "x".repeat(count)));
    add("prepare", 4_090, &|count| format!("$$\n {}\n abcd  \n$$\n", "x".repeat(count)));
    add("prepare", 4_000, &|count| lines(5, &format!("$${}$$", "x".repeat(count))));
    add("prepare", 40_000, &|count| "```\n".to_owned() + &lines(count, "") + "~~~");
    add("md", 128, &|count| "> ".repeat(count) + "x");
    add("md", 63, &|count| "- ".repeat(count) + "x");
    add("md", 10_000, &|count| lines(count, "a\n"));
    add("md", 99_999, &|count| lines(count, "-"));
    add("md", 2, &|count| lines(count, "999999999. x"));
    add("blocks", 64, &|count| format!("x<{}>y", "b".repeat(count)));
    add("md", 5_000, &|count| lines(count, "a\n\n<p>b\n"));
    add("md", 20_000, &|count| "*a*b".repeat(count / 2) + &"`c`".repeat(count % 2));
    add("md", 400_000, &|count| "a".repeat(count - 2) + "😀");
    add("md", 400_000, &|count| lines(1, "```") + &"é".repeat(count - 1));
    add("md", 32_768, &|count| format!("~~~{}\nx", "h".repeat(count)));
    add("md", 32, &|count| format!("{}\n{}\n", "|a".repeat(count), "|-".repeat(count)));
    add("md", 1_010, &|count| format!("[{0}]: /u\n\n[{0}] [x][{0}]", "l".repeat(count)));
    add("md", 32, &|count| format!("[a]({}x{})", "(".repeat(count), ")".repeat(count)));
    add("md", 80, &|count| format!("{0}a{0} {0}b{0}", "`".repeat(count)));
    add("md", 10, &|count| format!("http://a_b{}.c_d", ".x".repeat(count)));
    add("md", 33, &|count| format!("<{}:x>", "s".repeat(count)));
    add("md", 63, &|count| format!("<a@{}.b>", "s".repeat(count)));
    add("md", 9, &|count| format!("{}. a", "9".repeat(count)));
    add("md", 5, &|count| format!("{0} a\n<{0}", "#".repeat(count)));
    add("md", 1_000, &|count| format!("[r]: /{}\n\n{}", "u".repeat(98), "[r]".repeat(count)));
    add("md", 260, &|count| "*a _b ".repeat(count) + &"c* d_ ".repeat(count));
    add("md", 8_180, &|count| format!("[a](https://x.y/{0}) [b](tg:{0})", "p".repeat(count)));
    add("md", 1_300, &|count| "<a b=\"".repeat(count));
    add("md", 1_400, &|count| "\\[x](y ".repeat(count) + &"[x](y ".repeat(count));
    cases
}

struct Answer(Vec<u8>);

impl Answer {
    fn number(&mut self, value: usize) {
        self.0.extend(format!("{value} ").bytes());
    }

    fn text(&mut self, text: Option<&[u8]>) {
        match text {
            Some(text) => {
                self.number(text.len());
                self.0.extend_from_slice(text);
            }
            None => self.0.push(b'-'),
        }
        self.0.push(b' ');
    }

    fn prepared(&mut self, data: &[u8]) -> Option<Vec<u8>> {
        let Some(prepared) = markdown::prepare(data) else {
            self.0.push(b'-');
            return None;
        };
        self.text(Some(&prepared.text));
        for (index, formula) in prepared.formulas.iter().enumerate() {
            self.0.push(b'\n');
            self.text(Some(format!("TGMDMATH{index}TGMD").as_bytes()));
            self.number(formula.is_block.into());
            self.text(Some(&formula.latex));
        }
        Some(prepared.text.into_owned())
    }

    fn markdown(&mut self, source: &[u8], ask: impl FnMut(&[u8]) -> Option<Address>) {
        let (markdown, steps) = markdown::read(source, ask);
        self.number(steps);
        let Some(markdown) = markdown else {
            self.0.push(b'-');
            return;
        };
        let string = |span: Span| &markdown.strings[span.range()];
        self.text(Some(&markdown.text));
        for run in &markdown.runs {
            self.0.push(b'\n');
            self.number(run.location as usize);
            self.number(run.length as usize);
            self.number(run.style.into());
            self.text(run.link.map(string));
            self.text(None);
            self.text(run.title.map(string));
            let mut id = run.component as usize;
            while id > 0 {
                let component = &markdown.components[id - 1];
                self.0.push(b'/');
                self.number(id);
                self.number(component.kind as usize);
                self.number(component.value as usize);
                self.text(component.hint.map(string));
                for &column in &markdown.columns[component.columns.range()] {
                    self.number(column.into());
                }
                id = component.parent as usize;
            }
        }
    }
}

fn compare_with_swift(name: &str, cases: &[Case]) {
    let addresses = addresses("addresses");
    let ask = |address: &[u8]| match addresses[address].split_last()? {
        (_, b"") => None,
        (safe, text) => Some(Address { text: text.to_vec(), is_safe: *safe == b'1' }),
    };
    compare(name, cases, |mode, input| {
        let mut answer = Answer(Vec::new());
        match mode {
            "prepare" => drop(answer.prepared(input)),
            "md" => answer.markdown(String::from_utf8_lossy(input).as_bytes(), ask),
            "document" => {
                if let Some(text) = answer.prepared(input) {
                    answer.markdown(&text, ask);
                }
            }
            _ => markdown::html_blocks(String::from_utf8_lossy(input).as_bytes(), |text, is_code| {
                answer.0.push(is_code.into());
                answer.0.extend_from_slice(text);
                answer.0.push(0);
            }),
        }
        answer.0
    });
}

#[test]
fn random_documents_match_swift() {
    compare_with_swift("markdown", &random_cases());
}

#[test]
fn limits_match_swift() {
    compare_with_swift("markdown-limits", &limit_cases());
}

#[test]
fn a_mark_at_the_start_goes_except_on_apple() {
    let prepared = markdown::prepare(b"\xef\xbb\xbf# a").unwrap();
    let kept = if cfg!(target_vendor = "apple") { "\u{feff}# a" } else { "# a" };
    assert_eq!(prepared.text, kept.as_bytes());
}

#[test]
fn indented_code_keeps_its_dollars() {
    for code in [
        "    export PATH=\"$HOME/bin:$PATH\"\n",
        "\t$a$\n\n    \\(b\\)\n",
        "a\n\n    $$\n    b\n    $$\n",
        "> a\n>\n>     $$b$$\n",
        "- a\n\n      $b$\n",
        "1. a\n   - b\n\n         \\[ c \\]\n",
    ] {
        let prepared = markdown::prepare(format!("{code}\n$x$").as_bytes()).unwrap().text.into_owned();
        assert_eq!(String::from_utf8(prepared).unwrap(), format!("{code}\nTGMDMATH0TGMD"));
    }
    for text in [
        "a\n    $x$",
        "- a\n\n    $x$",
        "1. a\n\n    $$x$$",
        "1. a\n   - b\n\n     $x$",
        "$$\n\n    x\n$$",
        "    a\r$x$",
        "    a\rb\n    $x$",
    ] {
        assert_eq!(markdown::prepare(text.as_bytes()).unwrap().formulas[0].latex, b"x", "{text}");
    }
    let wide: Vec<u8> = "\u{feff}- a\n\n    $x$".encode_utf16().flat_map(u16::to_le_bytes).collect();
    assert_eq!(markdown::prepare(&wide).unwrap().formulas[0].latex, b"x");
}

#[test]
fn a_composed_letter_names_the_same_link_as_its_two_parts() {
    for target in ["/u", "https://example.org/u"] {
        let source = format!("[\u{105c9}]: {target}\n\n[x][\u{105d2}\u{0307}]");
        let (page, _) = markdown::read(source.as_bytes(), |_| panic!("unexpected address"));
        let page = page.unwrap();
        assert_eq!(page.text, b"x");
        let link = page.runs[0].link.map(|span| &page.strings[span.range()]);
        assert_eq!(link, target.starts_with("https://").then_some(target.as_bytes()));
    }
}

#[test]
fn the_greek_grave_accent_opens_and_closes_inline_code() {
    let code = markdown::prepare("a \u{1fef}$x$\u{1fef} b".as_bytes()).unwrap();
    assert!(code.formulas.is_empty());
    let mixed = markdown::prepare("`$x$\u{1fef} b $y$".as_bytes()).unwrap();
    assert_eq!(mixed.formulas.len(), 1);
    assert_eq!(mixed.formulas[0].latex, b"y");
}

#[test]
fn every_named_html_entity_is_read_as_text() {
    let read = |source: &str| {
        let page = markdown::read(source.as_bytes(), |_| None).0.unwrap();
        let styles = page.runs.iter().fold(0, |styles, run| styles | run.style);
        (String::from_utf8(page.text).unwrap(), styles)
    };
    let plain = |source, text: &str| assert_eq!(read(source), (text.to_owned(), 0), "{source}");
    plain("a&vert;b &lbrace;x&rbrace; &Dcaron; &approx;", "a|b {x} \u{10e} \u{2248}");
    plain("&CounterClockwiseContourIntegral; &ThickSpace;|", "\u{2233} \u{205f}\u{200a}|");
    plain("&ast;a&ast; &lowbar;b&lowbar; &grave;c&grave;", "*a* _b_ `c`");
    plain("&lbrack;d&rbrack;&lpar;/u&rpar; &num; e", "[d](/u) # e");
    plain("&vert &nope; &Vert2; \\&vert;", "&vert &nope; &Vert2; &vert;");
    assert_eq!(read("`&vert;`"), ("&vert;".to_owned(), markdown::style::CODE));
    assert_eq!(read("```\n&vert;\n```").0, "&vert;\n");
    assert_eq!(read("    &vert;").0, "&vert;\n");
    let page = markdown::read(b"[a](https://e.org/&lowbar;)", |_| None).0.unwrap();
    assert_eq!(&page.strings[page.runs[0].link.unwrap().range()], b"https://e.org/_");
}

#[test]
fn raw_html_blocks_read_every_named_entity() {
    let page = markdown::read(b"<p>a&vert;b &lbrace;x&rbrace; &sect; &eacute; &NotEqualTilde;</p>", |_| None).0.unwrap();
    assert_eq!(String::from_utf8(page.text).unwrap(), "a|b {x} \u{a7} \u{e9} \u{2242}\u{338}");
    let page = markdown::read(b"<p>&vert &nope; &amp &#0; end</p>", |_| None).0.unwrap();
    assert_eq!(String::from_utf8(page.text).unwrap(), "&vert &nope; &amp &#0; end");
}

#[test]
fn a_web_address_keeps_its_dollars() {
    let cases: &[(&str, &[&str])] = &[
        ("[a](b) $x$", &["x"]),
        ("[a](b)($x$)", &["x"]),
        ("f($x$)", &["x"]),
        ("x=$y$", &["y"]),
        ("/$x$", &["x"]),
        ("$5 and $6", &[]),
        ("costs $5 and ($x$)", &["5 and ("]),
        ("$$x+y$$", &["x+y"]),
        ("a $$x$$ b", &["x"]),
        ("[a](https://e.org/) $x$", &["x"]),
        ("[a](https://e.org/)($x$)", &["x"]),
        ("[a](https://e.org/),f($x$)", &["x"]),
        ("[a](https://e.org/):y=$x$", &["x"]),
        ("([a](https://e.org/),$n$=$m$)", &["n", "m"]),
        ("参见[论文](https://arxiv.org/abs/1706.03762)，其中f($x$)为函数", &["x"]),
        ("参见[论文](https://arxiv.org/abs/1706.03762)，$a$/$b$为比例", &["a", "b"]),
        ("来源https://e.org，其中x=$y$", &["y"]),
        ("| https://e.org|($x$)|", &["x"]),
        ("|[a](https://e.org)|($x$)|", &["x"]),
        ("`https://e.org`($x$)", &["x"]),
        ("<https://e.org>($x$)", &["x"]),
        ("https://e.org ($x$)", &["x"]),
        ("**[a](https://e.org)**: $a$/$b$", &["a", "b"]),
        ("[a](https://e.org)—f($x$)", &["x"]),
        ("[x](https://a.io/$v$) and ($y$)", &["y"]),
        ("[a](https://en.wikipedia.org/wiki/A_(b))($x$)", &["x"]),
        ("[$x$](https://e.org/) and $y$=$z$", &["x", "y", "z"]),
        ("https://e.org/$$x$$", &[]),
        ("[users](https://graph.microsoft.com/v1.0/users?$select=id&$top=5)", &[]),
        ("[u](https://e.org/u?$select=id&$top=5)($x$)", &["x"]),
        ("<https://e.org/odata?$filter=a&$top=2>", &[]),
        ("see https://e.org/a_(b)?$x=1&$y=2 now", &[]),
        ("[a]: https://e.org/?$x=1&$y=2", &[]),
        ("[x](https://a.io/$v$/y)", &[]),
        ("https://e.org/f(a)?$x=1&$y=2", &[]),
        ("\"https://e.org\":($x$)", &["x"]),
        ("[a](http://e.org)\\($x$\\)", &["$x$"]),
        ("[a](https://e.org)$x$=$y$", &["x", "y"]),
        ("$x$ [a](https://e.org), $y$, f($z$)", &["x", "y", "z"]),
        ("[u](https://e.org/?ids[]=1&$select=a&$top=5)", &[]),
        ("$$\nx+y\n$$", &["x+y"]),
    ];
    for &(text, formulas) in cases {
        let prepared = markdown::prepare(text.as_bytes()).unwrap();
        let found: Vec<_> = prepared.formulas.iter().map(|formula| String::from_utf8_lossy(&formula.latex)).collect();
        assert_eq!(found, formulas, "{text}");
        if formulas.is_empty() {
            assert_eq!(String::from_utf8_lossy(&prepared.text), text);
        }
    }
}

#[test]
fn an_invoice_link_does_not_take_a_dollar_sign_from_the_price() {
    for link in [
        "[Pay](https://t.me/$Ab_12-z)",
        "[Pay]( https://t.me/$Ab_12-z )",
        "<https://t.me/$Ab_12-z>",
        "[Pay](<HTTPS://T.ME/$Ab_12-z>)",
    ] {
        let source = format!("{link} for US$ 10");
        let prepared = markdown::prepare(source.as_bytes()).unwrap();
        assert_eq!(&*prepared.text, source.as_bytes(), "{link}");
        assert!(prepared.formulas.is_empty());
        let source = format!("{link} ($x$)");
        let prepared = markdown::prepare(source.as_bytes()).unwrap();
        assert_eq!(prepared.formulas.len(), 1);
        assert_eq!(prepared.formulas[0].latex, b"x");
    }
    let source = markdown::prepare(b"[Pay](https://t.me/$Ab_12-z) for US$ 10").unwrap();
    let page = markdown::read(&source.text, |_| None).0.unwrap();
    assert_eq!(page.text, b"Pay for US$ 10");
    assert_eq!(&page.strings[page.runs[0].link.unwrap().range()], b"https://t.me/$Ab_12-z");
}

#[test]
fn a_formula_glued_to_a_bare_address_is_read() {
    let cases: &[(&str, &[&str])] = &[
        ("https://e.org/=$x$", &["x"]),
        ("https://e.org/?$x$", &["x"]),
        ("https://e.org/?a=1&$x$", &["x"]),
        ("https://e.org/$x$", &["x"]),
        ("**https://e.org/**=$x$", &["x"]),
        ("https://e.org,$a$/$b$", &["a", "b"]),
        ("see https://e.org/=$x + y$, then $z$", &["x + y", "z"]),
        ("| https://e.org/=$x$|", &["x"]),
        ("来源https://e.org/=$x$。", &["x"]),
    ];
    for &(text, formulas) in cases {
        let prepared = markdown::prepare(text.as_bytes()).unwrap();
        let found: Vec<_> = prepared.formulas.iter().map(|formula| String::from_utf8_lossy(&formula.latex)).collect();
        assert_eq!(found, formulas, "{text}");
    }
}

#[test]
fn html_block_text_and_code_boundaries() {
    let short_tag = format!("<{}>a", "b".repeat(64));
    let long_tag = format!("<{}>", "b".repeat(65));
    let short_entity = format!("&#{}65;", "0".repeat(29));
    let long_entity = format!("&#{}65;", "0".repeat(30));
    for (html, blocks) in [
        ("<p title='a > b'>One</p><p title=\"it's\">Two</p>", vec!["One", "Two"]),
        ("<p title='a>One</p>Two", vec!["One", "Two"]),
        ("<p title='<b>One</p>'>Two", vec!["Two"]),
        ("a <b 'c' d", vec!["a <b 'c' d"]),
        ("<pre>\r\n\n a\n\n b \r\n\n</pre>\n c", vec!["code: a\n\n b ", "c"]),
        ("<pre>\n\r\n</pre>", vec![]),
        ("<pre>&#10;\na&#10;</pre>", vec!["code:a"]),
        ("<pre>a<br>\nb<div>\n</div></pre>", vec!["code:a", "code:b"]),
        ("<pre>\n<!-- a -->\nb", vec!["code:b"]),
        ("a<!-- b --> c <!-- d", vec!["a c"]),
        ("a<?b?>c<![CDATA[d]]>e<!doctype f>g<!h", vec!["aceg"]),
        ("a<!->b", vec!["a<!->b"]),
        ("a<script>b</scripts></ SCRIPT></SCRIPT c>d<style>e", vec!["ad"]),
        ("a<script>b</script", vec!["a"]),
        ("a<script>b</", vec!["a"]),
        ("<td>a<td>b<th>c</th></td>d", vec!["a b cd"]),
        (&short_tag, vec!["a"]),
        (&long_tag, vec![long_tag.as_str()]),
        ("&amp;&lt;&#65;&#x42;&#X43;&nbsp;&#0;&#xD800;&;&no;& a;", vec!["&<ABC\u{a0}&#0;&#xD800;&;&no;& a;"]),
        (&short_entity, vec!["A"]),
        (&long_entity, vec![long_entity.as_str()]),
    ] {
        let mut actual = Vec::new();
        markdown::html_blocks(html.as_bytes(), |bytes, code| {
            let prefix = if code { "code:" } else { "" };
            actual.push(format!("{prefix}{}", std::str::from_utf8(bytes).unwrap()));
        });
        assert_eq!(actual, blocks, "{html:?}");
    }
}

#[test]
fn html_block_unclosed_attributes_do_not_expand_text() {
    for html in [format!("<div>{}</div>", "<a title=\"x> ".repeat(40000)), format!("<div>{}", "<b ".repeat(60000))] {
        let mut units = 0;
        markdown::html_blocks(html.as_bytes(), |bytes, _| units += std::str::from_utf8(bytes).unwrap().encode_utf16().count());
        assert!(units <= html.encode_utf16().count());
    }
}

#[test]
fn fence_indentation_and_quote_boundaries() {
    let tabs = "\t".repeat(24);
    let quotes = "> ".repeat(64);
    for (prefix, accepted) in [
        (format!("{tabs}{quotes}"), true),
        (format!("{tabs} {quotes}"), false),
        (format!("{tabs}{quotes}>"), false),
        (format!("{tabs}{quotes}>\u{301}"), true),
        (format!("{tabs} \u{301}"), true),
    ] {
        assert_eq!(markdown::prepare(format!("{prefix}text").as_bytes()).is_some(), accepted, "{prefix:?}");
    }
}

#[test]
fn fence_preflight_limits_and_html_blocks() {
    let indent = " ".repeat(97) + "hello";
    let quote = "> ".repeat(65) + "hello";
    for line in [&indent, &quote] {
        assert!(markdown::prepare(format!("~~~~\n~~~\n{line}\n~~~~").as_bytes()).is_some());
        assert!(markdown::prepare(format!("~~~~\n~~~~\n{line}").as_bytes()).is_none());
        assert!(markdown::prepare(format!("    ~~~~\n{line}").as_bytes()).is_none());
        assert!(markdown::prepare(line.as_bytes()).is_none());
    }
    assert!(markdown::prepare(format!("~~~~\n{}\n~~~~", "a".repeat(32769)).as_bytes()).is_none());
    assert!(markdown::prepare(format!("<div>\n~~~~\n~~~\n{indent}\n</div>").as_bytes()).is_none());
    assert!(markdown::prepare(format!("<div>\n~~~\n~~~suffix\n{quote}\n</div>").as_bytes()).is_none());
}

#[test]
fn fence_depth_only_counts_containers_outside_literal_text() {
    let quotes = "> ".repeat(65);
    let nested = format!("{quotes}~~~\n{quotes}x\n{quotes}~~~");
    assert!(markdown::prepare(nested.as_bytes()).is_none());
    let literal = format!("~~~\n{quotes}x\n~~~");
    assert_eq!(markdown::prepare(literal.as_bytes()).unwrap().text, literal.as_bytes());
}

#[test]
fn fence_openings_and_line_endings_control_formula_recognition() {
    for opening in ["    ~~~", "\t~~~", "```bad`info"] {
        let input = format!("{opening}\n\n\\(y\\)");
        let prepared = markdown::prepare(input.as_bytes()).unwrap();
        assert_eq!(prepared.formulas.len(), 1);
        assert_eq!(prepared.formulas[0].latex, b"y");
    }
    let unclosed = b"~~~\n\\(x\\)";
    let literal = markdown::prepare(unclosed).unwrap();
    assert_eq!(literal.text, unclosed.as_slice());
    assert!(literal.formulas.is_empty());
    let prepared = markdown::prepare(b"~~~\r\n\\(x\\)\r\n~~~\r\n\\(y\\)").unwrap();
    assert_eq!(prepared.formulas.len(), 1);
    assert_eq!(prepared.formulas[0].latex, b"y");
}

#[test]
fn hostile_markdown_work_grows_with_input_length() {
    let check = |name: &str, documents: [String; 2]| {
        let [small, large] = documents.map(|document| {
            markdown::read(document.as_bytes(), |_| panic!("unexpected URL lookup for {name}")).1
        });
        assert!(small < 40 * 2_000, "{name}: {small}");
        assert!(large < 9 * small + 1_000, "{name}: {small} to {large}");
    };
    let sizes = [2_000usize, 16_000];
    for part in [
        "[", "[a](", "[](a", "![[]()", "[a](<b", "[a](b \"", "[a](b (c ",
        "^[a](", "^[a][b]", "*a **b ", "*a_ ", "a**b", "***a** ", "~~a ~b ",
        "a <!-- ", "a<!--a---> ", "a <?", "a <![CDATA[", "a <!A ", "<a b", "<a b=\"", "</a ",
        "&", "\\", "`a``b", "```\n", "www.a_b ", "http://a", "a@", "mailto:",
        ">>>>>>>>a\n", "- a\n\n", "1. a\n", "> a\nb\n", "[a]: u 'x\n", "a|b\n", "a|b\n-|\n", "<a>\n", "\t",
    ] {
        check(part, sizes.map(|n| part.repeat(n / part.len())));
    }
    check("nested links", sizes.map(|n| "[".repeat(n / 2) + &"]".repeat(n / 2)));
    check("nested emphasis", sizes.map(|n| "*".repeat(n / 2) + "a" + &"*".repeat(n / 2)));
    check("growing code marks", sizes.map(|n| {
        (1..=(n * 2).isqrt()).map(|width| format!("e{}", "`".repeat(width))).collect()
    }));
    let list: String = (0..20).map(|depth| format!("{}* a\n", "  ".repeat(depth))).collect();
    check("nested lists", sizes.map(|n| list.repeat(n / 460)));
    check("definitions in use", sizes.map(|n| {
        let definitions: String = (0..n / 24).map(|id| format!("[a{id}]: u\n")).collect();
        definitions + "\n" + &"[a0] ".repeat(n / 12)
    }));
    check("underlined paragraph", sizes.map(|n| "a\n".repeat(n / 2) + "="));
    check("mail after a long name", sizes.map(|n| "a_".repeat(n / 2) + "@"));
    check("brackets after a site", sizes.map(|n| format!("www.a.b/{}", ")".repeat(n))));
    check("references after a site", sizes.map(|n| format!("www.a.b/{}", "&a;".repeat(n / 3))));
    check("raw text", sizes.map(|n| format!("<pre>\n{}", "<-".repeat(n / 2))));
    check("stars and tildes", sizes.map(|n| format!("*{}", "~".repeat(50)).repeat(n / 51)));
}

#[test]
fn markdown_refuses_excessive_nesting_and_run_counts() {
    let quotes = ">".repeat(127);
    assert!(markdown::read(format!("{quotes}a").as_bytes(), |_| None).0.is_some());
    for source in [
        ">".repeat(129) + "a",
        "- ".repeat(65) + "a",
        format!("{quotes}a\n{}", "b\n".repeat(20_000)),
        "a\n\n".repeat(20_001),
    ] {
        assert!(markdown::read(source.as_bytes(), |_| None).0.is_none(), "{} bytes", source.len());
    }
}

#[test]
fn escaped_and_numeric_at_signs_preserve_email_run_lengths() {
    let plain = markdown::read(b"see name@example.org now", |_| None).0.unwrap();
    assert_eq!(plain.runs.len(), 3);
    for address in ["name\\@example.org", "name&#64;example.org"] {
        let source = format!("see {address} now");
        let parsed = markdown::read(source.as_bytes(), |_| None).0.unwrap();
        assert_eq!(parsed.text, plain.text, "{address}");
        assert!(parsed.runs.iter().map(|r| r.length).eq(plain.runs.iter().map(|r| r.length)), "{address}");
    }
}

#[test]
fn preflight_distinguishes_a_real_fence_from_a_combining_mark() {
    let quotes = ">".repeat(65);
    let combining = format!(" \u{0301}```\n{quotes}x");
    let fenced = format!("  ```\n{quotes}x\n```");
    assert!(markdown::prepare(combining.as_bytes()).is_none());
    assert!(markdown::prepare(fenced.as_bytes()).is_some());
}

#[test]
fn preflight_checks_quote_indent_byte_and_html_limits() {
    let multibyte = "ж".repeat(32_768);
    let void_tags = "<BR><img src=\"x\"><source><hr/>".repeat(40) + "<div>ok</div>";
    for (source, accepted) in [
        (">".repeat(64) + "ok", true),
        (">".repeat(65) + "no", false),
        (" ".repeat(96) + "ok", true),
        (" ".repeat(97) + "no", false),
        (multibyte.clone(), true),
        (multibyte + "a", false),
        (void_tags, true),
        ("<div>".repeat(64), true),
        ("<div>".repeat(65), false),
    ] {
        assert_eq!(markdown::prepare(source.as_bytes()).is_some(), accepted, "{} bytes", source.len());
    }
}

#[test]
fn prepared_line_endings_preserve_a_utf16_mark_and_a_literal_formula() {
    let utf16: Vec<u8> = "\u{feff}Hi\r\nOk".encode_utf16().flat_map(u16::to_le_bytes).collect();
    assert_eq!(markdown::prepare(&utf16).unwrap().text, "\u{feff}Hi\nOk".as_bytes());
    let prepared = markdown::prepare(b"`\r\r\n$x$\n$y$").unwrap();
    assert_eq!(prepared.text, b"`\r\n$x$\nTGMDMATH0TGMD".as_slice());
}
