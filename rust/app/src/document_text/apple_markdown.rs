use telegram_document_text::markdown::{self, Markdown};

use super::resolved;

const BLOCKS: &[&str] = &[
    "- ",
    "* ",
    "1. ",
    "2) ",
    "> ",
    "# ",
    "## ",
    "    ",
    "  ",
    " ",
    "\t",
    "\n",
    "\n\n",
    "```\n",
    "~~~ x\n",
    "---\n",
    "===\n",
    "***",
    "a\n",
    "b",
    "|",
    "| a | b |\n",
    "|-|:-:|\n",
    "-|-\n",
    "[a]: /u\n",
    "[b]: <https://example.org/x> 't'\n",
    "^[c]: d\n",
    "<div>\n",
    "</div>",
    "<!-- ",
    "-->",
    "<pre>\n",
    "</pre>",
    "x\ny",
    "\\",
];
const INLINES: &[&str] = &[
    "*",
    "**",
    "***",
    "_",
    "__",
    "~",
    "~~",
    "`",
    "``",
    "[",
    "]",
    "(",
    ")",
    "![",
    "^[",
    "](u)",
    "](https://example.org/v 't')",
    "[a]",
    "[b][]",
    "[c]",
    "<b>",
    "</b>",
    "<x y='",
    "'",
    "\"",
    "\\",
    "&amp;",
    "&#42;",
    "&",
    ";",
    "a",
    "b",
    " ",
    "  \n",
    "\n",
    "é",
    "“",
    "🙂",
    "www.a.b ",
    "http://a.b ",
    "a@b.c",
    "_a",
    "!",
    "-",
    "<http://q.r>",
    "\u{a0}",
    "\\\n",
    "<!--",
    "--->",
    "<?",
    "?>",
    "<![CDATA[",
    "]]>",
];

struct Generator(u64);

impl Generator {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        (self.0 ^ (self.0 >> 32)).wrapping_mul(0xd6e8_feb8_6659_fd93)
    }

    fn below(&mut self, bound: u64) -> u64 {
        let mut product = u128::from(self.next()) * u128::from(bound);
        if (product as u64) < bound {
            let threshold = bound.wrapping_neg() % bound;
            while (product as u64) < threshold {
                product = u128::from(self.next()) * u128::from(bound);
            }
        }
        (product >> 64) as u64
    }
}

fn generated() -> Vec<String> {
    let mut random = Generator(3299);
    let mut documents: Vec<String> = (0..6_000)
        .map(|count| {
            (0..1 + random.below(18))
                .map(|_| {
                    let pieces = match (count + random.below(3)) % 3 {
                        0 => BLOCKS,
                        _ => INLINES,
                    };
                    pieces[random.below(pieces.len() as u64) as usize]
                })
                .collect()
        })
        .collect();
    let address = format!("https://a.com/{}", "x".repeat(1_000));
    documents.extend(
        [
            "*a *b* c*",
            "[**bold**](https://a.com)",
            "[a]: https://a.com\n| a | b |\n|---|---|\n| 1 | 2 |\n\n[a]",
            "[x]: https://a.com/(\n\n[x]",
            "- [x] done",
            "a@b.c@d",
        ]
        .map(str::to_owned),
    );
    documents.push(format!("[a]: {address}\n\n{}", "[a] ".repeat(1_000)));
    documents
}

fn word(out: &mut Vec<u8>, value: usize) {
    out.extend_from_slice(&(value as u32).to_le_bytes());
}

fn slice(out: &mut Vec<u8>, bytes: &[u8]) {
    word(out, bytes.len());
    out.extend_from_slice(bytes);
}

fn optional(out: &mut Vec<u8>, bytes: Option<&[u8]>) {
    match bytes {
        Some(bytes) => {
            out.push(1);
            slice(out, bytes);
        }
        None => out.push(0),
    }
}

fn canonical(markdown: Option<&Markdown>) -> Vec<u8> {
    let Some(markdown) = markdown else { return vec![0] };
    let mut out = vec![1];
    slice(&mut out, &markdown.text);
    word(&mut out, markdown.runs.len());
    for run in &markdown.runs {
        word(&mut out, run.location as usize);
        word(&mut out, run.length as usize);
        word(&mut out, run.style.into());
        optional(&mut out, run.link.map(|link| &markdown.strings[link.range()]));
        optional(&mut out, run.title.map(|title| &markdown.strings[title.range()]));
        let mut path = Vec::new();
        let mut identity = run.component as usize;
        while identity > 0 {
            path.push(identity);
            identity = markdown.components[identity - 1].parent as usize;
        }
        word(&mut out, path.len());
        for identity in path {
            let component = &markdown.components[identity - 1];
            word(&mut out, identity);
            word(&mut out, component.kind as usize);
            word(&mut out, component.value as usize);
            optional(&mut out, component.hint.map(|hint| &markdown.strings[hint.range()]));
            slice(&mut out, &markdown.columns[component.columns.range()]);
        }
    }
    out
}

fn digest(source: &[u8], answer: &[u8]) -> [u8; 8] {
    let mut bytes = Vec::new();
    slice(&mut bytes, source);
    bytes.extend_from_slice(answer);
    bytes
        .iter()
        .fold(0xcbf2_9ce4_8422_2325_u64, |hash, &byte| (hash ^ u64::from(byte)).wrapping_mul(0x0100_0000_01b3))
        .to_le_bytes()
}

#[test]
fn generated_documents_read_as_with_the_reader_of_apple() {
    let recorded = include_bytes!("../../tests/apple-markdown");
    let documents = generated();
    assert_eq!(recorded.len(), documents.len() * 8);
    let mut read = 0;
    let differing: Vec<&String> = documents
        .iter()
        .zip(recorded.chunks(8))
        .filter(|(document, expected)| {
            let markdown = markdown::read(document.as_bytes(), resolved).0;
            read += usize::from(markdown.is_some());
            digest(document.as_bytes(), &canonical(markdown.as_ref())) != **expected
        })
        .map(|(document, _)| document)
        .collect();
    assert!(differing.is_empty(), "{} differ, the first is {:?}", differing.len(), differing.first());
    assert!(read > 5_000);
}

#[test]
fn chosen_documents_differ_from_the_reader_of_apple_only_where_listed() {
    let mut recorded = &include_bytes!("../../tests/apple-markdown-edges")[..];
    let mut differing = Vec::new();
    let mut count = 0;
    while let Some((length, rest)) = recorded.split_first_chunk::<4>() {
        let (source, rest) = rest.split_at(u32::from_le_bytes(*length) as usize);
        let (expected, rest) = rest.split_at(8);
        let markdown = markdown::prepare(source).and_then(|prepared| markdown::read(&prepared.text, resolved).0);
        if digest(source, &canonical(markdown.as_ref())) != expected {
            differing.push(count);
            let links = markdown.iter().flat_map(|markdown| &markdown.runs).filter(|run| run.link.is_some()).count();
            assert_eq!(links, 0, "{:?}", String::from_utf8_lossy(source));
        }
        count += 1;
        recorded = rest;
    }
    let mut listed = DIFFERING.to_vec();
    if !cfg!(target_vendor = "apple") {
        listed.push(BYTE_ORDER_MARK_ALONE);
    }
    assert_eq!((count, differing), (DOCUMENTS, listed));
}

const DOCUMENTS: usize = 40;
const BYTE_ORDER_MARK_ALONE: usize = 24;
const DIFFERING: &[usize] = &[0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];
