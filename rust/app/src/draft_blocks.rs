use loom_bridge::{LoomBridgeAnswer, bytes};
use loom_mini_app_rules::json::{Json, Number, parse};
use std::collections::HashMap;
use std::hash::{BuildHasher, RandomState};
use std::ops::Range;
use telegram_characters::canonical;
use telegram_draft_blocks::{Block, Draft, Format, Mark, Style, convert as make_blocks};
use telegram_formulas::article_formulas;

const PARAGRAPH: &str = r#""style":"body","paragraph":{"alignment":"natural","firstLineIndent":0,"headIndent":0,"paragraphSpacingBefore":0,"paragraphSpacingAfter":0,"lineHeightMultiple":1}"#;
const STYLES: [&str; 6] = [
    "bold",
    "italic",
    "underline",
    "strikethrough",
    "inlineCode",
    "spoiler",
];

pub fn convert(task: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| match task {
        0 => document(input),
        1 => formulas(input),
        _ => None,
    })
}

fn field<'a>(value: &'a mut Json, key: &str) -> Option<&'a mut Json> {
    let Json::Object(pairs) = value else {
        return None;
    };
    pairs
        .iter_mut()
        .find(|pair| pair.0 == key)
        .map(|pair| &mut pair.1)
}

fn list(value: Option<&mut Json>) -> Option<&mut Vec<Json>> {
    let Json::Array(items) = value? else {
        return None;
    };
    Some(items)
}

fn extract_blocks(blocks: &mut Vec<Json>) -> Option<()> {
    for block in blocks {
        let kind = block.get("type")?.string()?.to_owned();
        let value = field(block, "value")?;
        match kind.as_str() {
            "paragraph" | "pullQuote" => extract_runs(list(field(value, "runs"))?)?,
            "details" => {
                extract_runs(list(field(value, "title"))?)?;
                extract_blocks(list(field(value, "children"))?)?;
            }
            "blockQuote" => extract_blocks(list(field(value, "children"))?)?,
            "table" => {
                for row in list(field(value, "rows"))? {
                    for cell in list(field(row, "cells"))? {
                        extract_blocks(list(field(cell, "blocks"))?)?;
                    }
                }
            }
            "media" | "code" | "buttonRow" => {}
            _ => return None,
        }
    }
    Some(())
}

fn extract_runs(runs: &mut Vec<Json>) -> Option<()> {
    for run in std::mem::take(runs) {
        let text = run.get("text")?.string()?;
        let attributes = run.get("attributes")?;
        let kept = attributes.get("formula").is_some()
            || attributes.get("emoji").is_some()
            || attributes.get("inlineCode").and_then(Json::boolean) == Some(true);
        let found = if kept {
            Vec::new()
        } else {
            article_formulas(&[text])
        };
        if found.is_empty() {
            runs.push(run);
            continue;
        }
        let attributes = attributes.written();
        let part = |text: &str, formula: Option<&str>| {
            let mut copy = read(attributes.as_bytes())?;
            let Json::Object(pairs) = &mut copy else {
                return None;
            };
            if let Some(formula) = formula {
                pairs.push(("formula".to_owned(), Json::String(formula.to_owned())));
            }
            Some(Json::Object(vec![
                ("text".to_owned(), Json::String(text.to_owned())),
                ("attributes".to_owned(), copy),
            ]))
        };
        let mut done = 0;
        for found in found {
            if found.range.start > done {
                runs.push(part(&text[done..found.range.start], None)?);
            }
            runs.push(part("\u{fffc}", Some(&text[found.latex]))?);
            done = found.range.end;
        }
        if text.len() > done {
            runs.push(part(&text[done..], None)?);
        }
    }
    Some(())
}

fn escaped(json: &str) -> String {
    json.replace('\u{feff}', "\\ufeff")
}

fn read(json: &[u8]) -> Option<Json> {
    parse(escaped(std::str::from_utf8(json).ok()?).as_bytes())
}

fn formulas(input: &[u8]) -> Option<Vec<u8>> {
    let mut blocks = read(input)?;
    let Json::Array(list) = &mut blocks else {
        return None;
    };
    extract_blocks(list)?;
    Some(escaped(&blocks.written()).into_bytes())
}

fn whole(value: Option<&Json>) -> Option<i64> {
    match value?.number()? {
        Number::Signed(value) => Some(value),
        Number::Decimal {
            negative,
            mantissa,
            exponent,
        } => {
            let scale = 10u128.checked_pow(exponent.try_into().ok()?)?;
            let value = i128::try_from(mantissa.checked_mul(scale)?).ok()?;
            i64::try_from(if negative { -value } else { value }).ok()
        }
        _ => None,
    }
}

fn link(kind: i64, entity: &Json) -> Option<Option<String>> {
    Some(match kind {
        10 => Some(entity.get("url")?.string()?.to_owned()),
        11 => {
            let peer = whole(entity.get("peerId"))? as u64;
            let user = peer >> 35 << 32 | peer & 0xffff_ffff;
            (peer >> 32 & 7 == 0).then(|| format!("tg://user?id={user}"))
        }
        19 => {
            let date = whole(entity.get("date"))?;
            let format = whole(entity.get("format"))
                .map_or_else(String::new, |format| format!("&f={format}"));
            Some(format!("tg://timestamp?t={date}{format}"))
        }
        _ => None,
    })
}

fn quoted(text: &str) -> String {
    Json::String(text.to_owned()).written()
}

struct Writer<'a> {
    units: Vec<u16>,
    entities: &'a [Json],
    links: Vec<Option<String>>,
    draft: &'a Draft,
    emoji: HashMap<(usize, usize, usize), String>,
    random: RandomState,
    ids: u64,
    out: String,
}

impl Writer<'_> {
    fn text(&self, range: Range<usize>) -> String {
        quoted(&String::from_utf16_lossy(&self.units[range]))
    }

    fn id(&mut self) -> String {
        self.ids += 1;
        let (high, low) = (
            self.random.hash_one(self.ids),
            self.random.hash_one(!self.ids),
        );
        format!(
            "\"{:08X}-{:04X}-4{:03X}-{:04X}-{:012X}\"",
            high >> 32,
            high >> 16 & 0xffff,
            high & 0xfff,
            low >> 48 & 0x3fff | 0x8000,
            low & 0xffff_ffff_ffff
        )
    }

    fn run(&mut self, at: usize) -> Option<()> {
        let draft = self.draft;
        let run = &draft.runs[at];
        let mut attributes = Vec::new();
        for (bit, name) in STYLES.iter().enumerate() {
            if run.flags & 1 << bit != 0 {
                attributes.push(format!("\"{name}\":true"));
            }
        }
        if let Some(link) = run.link.and_then(|mark| self.links.get(mark)?.as_deref()) {
            attributes.push(format!("\"link\":{}", quoted(link)));
        }
        let text = match &run.emoji {
            Some(found) => {
                let key = (found.mark, found.alt_text.start, found.alt_text.end);
                if !self.emoji.contains_key(&key) {
                    let file = whole(self.entities.get(found.mark)?.get("f"))?;
                    let alt = self.text(found.alt_text.clone());
                    let reference = format!(
                        "\"emoji\":{{\"id\":\"{file}\",\"instanceID\":{},\"altText\":{alt}}}",
                        self.id()
                    );
                    self.emoji.insert(key, reference);
                }
                attributes.push(self.emoji[&key].clone());
                "\"\u{fffc}\"".to_owned()
            }
            None => self.text(run.text.clone()),
        };
        self.out += &format!(
            "{{\"text\":{text},\"attributes\":{{{}}}}}",
            attributes.join(",")
        );
        Some(())
    }

    fn paragraph(&mut self, runs: Range<usize>) -> Option<()> {
        let id = self.id();
        self.out +=
            &format!("{{\"type\":\"paragraph\",\"value\":{{\"id\":{id},{PARAGRAPH},\"runs\":[");
        for at in runs.clone() {
            if at > runs.start {
                self.out.push(',');
            }
            self.run(at)?;
        }
        self.out += "]}}";
        Some(())
    }

    fn blocks(&mut self, range: Range<usize>) -> Option<()> {
        let mut at = range.start;
        while at < range.end {
            if at > range.start {
                self.out.push(',');
            }
            let draft = self.draft;
            match &draft.blocks[at] {
                &Block::Quote {
                    mark, ref children, ..
                } => {
                    let collapsed = self
                        .entities
                        .get(mark)
                        .and_then(|entity| entity.get("cl")?.boolean());
                    let id = self.id();
                    self.out += &format!(
                        "{{\"type\":\"blockQuote\",\"value\":{{\"id\":{id},\"children\":["
                    );
                    self.blocks(children.clone())?;
                    self.out += &format!("],\"collapsed\":{}}}}}", collapsed == Some(true));
                    at = children.end;
                    continue;
                }
                &Block::Code { ref text, mark } => {
                    let language = self
                        .entities
                        .get(mark)
                        .and_then(|entity| entity.get("language")?.string());
                    let language = language.filter(|name| !name.is_empty()).map(quoted);
                    let language =
                        language.map_or_else(String::new, |name| format!("\"language\":{name},"));
                    let (id, text) = (self.id(), self.text(text.clone()));
                    self.out += &format!(
                        "{{\"type\":\"code\",\"value\":{{\"id\":{id},{language}\"runs\":[{{\"text\":{text},\"attributes\":{{}}}}]}}}}"
                    );
                }
                Block::Paragraph { runs, .. } => self.paragraph(runs.clone())?,
            }
            at += 1;
        }
        Some(())
    }
}

fn document(input: &[u8]) -> Option<Vec<u8>> {
    let input = read(input)?;
    let units: Vec<u16> = input.get("text")?.string()?.encode_utf16().collect();
    let Json::Array(entities) = input.get("entities")? else {
        return None;
    };
    let mut keys: HashMap<String, usize> = HashMap::new();
    let mut links = Vec::with_capacity(entities.len());
    let mut marks = Vec::with_capacity(entities.len());
    for entity in entities {
        let kind = whole(entity.get("_rawValue"))?;
        let link = link(kind, entity)?;
        let format = match (kind, &link) {
            (_, Some(url)) => {
                let next = keys.len();
                Format::Link {
                    equality_key: *keys.entry(canonical(url).into_owned()).or_insert(next),
                }
            }
            (6, _) => Format::Style(Style::Bold),
            (7, _) => Format::Style(Style::Italic),
            (15, _) => Format::Style(Style::Underline),
            (13, _) => Format::Style(Style::Strikethrough),
            (8, _) => Format::Style(Style::InlineCode),
            (17, _) => Format::Style(Style::Spoiler),
            (18, _) => Format::Emoji,
            (14, _) => Format::Quote,
            (9, _) => Format::Pre,
            _ => Format::Ignored,
        };
        let start = isize::try_from(whole(entity.get("start"))?).ok()?;
        let end = isize::try_from(whole(entity.get("end"))?).ok()?;
        marks.push(Mark {
            range: start..end,
            format,
        });
        links.push(link);
    }
    let draft = make_blocks(&units, &marks);
    let count = draft.blocks.len();
    let random = RandomState::new();
    let mut writer = Writer {
        units,
        entities,
        links,
        draft: &draft,
        emoji: HashMap::new(),
        random,
        ids: 0,
        out: "[".to_owned(),
    };
    if count == 0 {
        writer.paragraph(0..0)?;
    } else {
        writer.blocks(0..count)?;
    }
    writer.out.push(']');
    Some(escaped(&writer.out).into_bytes())
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::find;

    fn answer(task: u64, input: &[u8]) -> Option<Vec<u8>> {
        let answer = convert(task, input);
        let text = format!("{answer:?}");
        if answer.state != 0 {
            return None;
        }
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        Some(find::<Vec<u8>>(id)?.to_vec())
    }

    #[test]
    fn a_typed_byte_order_mark_is_kept() {
        let mark = "\u{feff}";
        let input = format!(r#"{{"text":"{mark}{mark}a\n{mark}b","entities":[]}}"#);
        let blocks = String::from_utf8(answer(0, input.as_bytes()).unwrap()).unwrap();
        assert_eq!(blocks.matches("\\ufeff").count(), 3);
        assert!(!blocks.contains(mark));
        let out = String::from_utf8(answer(1, blocks.as_bytes()).unwrap()).unwrap();
        assert_eq!(out.matches("\\ufeff").count(), 3);
    }

    #[test]
    fn document_answers_blocks_and_refuses_broken_input() {
        let input = r#"{"text":"ab\nc","entities":[{"_rawValue":14,"start":3,"end":4,"cl":true},{"_rawValue":11,"start":0,"end":1,"peerId":34359738375},{"_rawValue":9,"start":1,"end":2,"language":""}]}"#;
        let text = String::from_utf8(answer(0, input.as_bytes()).unwrap()).unwrap();
        assert!(
            text.contains(r#""link":"tg:\/\/user?id=4294967303""#),
            "{text}"
        );
        assert!(
            text.contains(r#""type":"blockQuote","value":{"id":""#),
            "{text}"
        );
        assert!(text.contains(r#""collapsed":true"#), "{text}");
        assert!(answer(0, &input.as_bytes()[..input.len() - 1]).is_none());
        assert!(answer(0, br#"{"text":"a","entities":[{"start":0,"end":1}]}"#).is_none());
        assert!(answer(2, input.as_bytes()).is_none());
    }

    #[test]
    fn every_style_entity_marks_its_own_run() {
        let entities: Vec<String> = [6, 7, 15, 13, 8, 17]
            .iter()
            .enumerate()
            .map(|(at, kind)| format!(r#"{{"_rawValue":{kind},"start":{at},"end":{}}}"#, at + 1))
            .collect();
        let input = format!(r#"{{"text":"abcdef","entities":[{}]}}"#, entities.join(","));
        let out = parse(&answer(0, input.as_bytes()).unwrap()).unwrap();
        let Json::Array(blocks) = out else { panic!() };
        let Some(Json::Array(runs)) = blocks[0].get("value").unwrap().get("runs") else {
            panic!()
        };
        assert_eq!(runs.len(), STYLES.len());
        for ((run, name), text) in runs.iter().zip(STYLES).zip(["a", "b", "c", "d", "e", "f"]) {
            assert_eq!(run.get("text").and_then(Json::string), Some(text));
            let expected = format!(r#"{{"{name}":true}}"#);
            assert_eq!(run.get("attributes").unwrap().written(), expected);
        }
    }

    fn paragraph(text: &str, attributes: &str) -> String {
        format!(
            r#"{{"type":"paragraph","value":{{"runs":[{{"attributes":{{{attributes}}},"text":{}}}]}}}}"#,
            quoted(text)
        )
    }

    fn runs(block: &str) -> Vec<(String, Option<String>, bool)> {
        let out = parse(&answer(1, format!("[{block}]").as_bytes()).unwrap()).unwrap();
        let Json::Array(blocks) = out else { panic!() };
        let Some(Json::Array(runs)) = blocks[0].get("value").unwrap().get("runs") else {
            panic!()
        };
        runs.iter()
            .map(|run| {
                let attributes = run.get("attributes").unwrap();
                let formula = attributes
                    .get("formula")
                    .and_then(Json::string)
                    .map(str::to_owned);
                (
                    run.get("text").unwrap().string().unwrap().to_owned(),
                    formula,
                    attributes.get("bold").is_some(),
                )
            })
            .collect()
    }

    #[test]
    fn price_ranges_stay_text_while_formulas_are_extracted() {
        let cases: [(&str, &[&str]); 9] = [
            ("$5-$10", &[]),
            ("$5/$8", &[]),
            ("$5-$10 or $x$", &["x"]),
            ("$x$", &["x"]),
            ("$E=mc^2$", &["E=mc^2"]),
            ("$x$ be", &["x"]),
            ("$x$-axis", &["x"]),
            ("$x$\u{4e00}", &["x"]),
            ("3$\\times$3", &["\\times"]),
        ];
        for (text, formulas) in cases {
            let result = runs(&paragraph(text, ""));
            assert_eq!(
                result
                    .iter()
                    .filter_map(|run| run.1.as_deref())
                    .collect::<Vec<_>>(),
                formulas,
                "{text}"
            );
            if formulas.is_empty() {
                assert_eq!(
                    result.iter().map(|run| run.0.as_str()).collect::<String>(),
                    text
                );
            }
        }
    }

    #[test]
    fn formulas_split_runs_in_every_container_and_keep_the_rest() {
        let bold = runs(&paragraph("\u{e9} $x^2$ and $$ y $$", r#""bold":true"#));
        let expected = [
            ("\u{e9} ", None),
            ("\u{fffc}", Some("x^2")),
            (" and ", None),
            ("\u{fffc}", Some("y")),
        ];
        assert_eq!(
            bold,
            expected.map(|(text, formula)| (text.to_owned(), formula.map(str::to_owned), true))
        );
        for attributes in [
            r#""inlineCode":true"#,
            r#""formula":"z""#,
            r#""emoji":{"id":"1"}"#,
        ] {
            assert_eq!(
                runs(&paragraph("$x$", attributes))[0].0,
                "$x$",
                "{attributes}"
            );
        }
        let inner = paragraph("$x$", "");
        let run = r#"{"attributes":{},"text":"$x$"}"#;
        let input = format!(
            r#"[{{"type":"blockQuote","value":{{"children":[{inner}]}}}},{{"type":"details","value":{{"title":[{run}],"children":[{inner}]}}}},{{"type":"table","value":{{"rows":[{{"cells":[{{"blocks":[{inner}]}}]}}]}}}},{{"type":"pullQuote","value":{{"runs":[{run}],"author":[{run}]}}}},{{"type":"code","value":{{"runs":[{run}]}}}}]"#
        );
        let text = String::from_utf8(answer(1, input.as_bytes()).unwrap()).unwrap();
        assert_eq!(text.matches(r#""formula":"x""#).count(), 5, "{text}");
        assert_eq!(text.matches(r#""text":"$x$""#).count(), 2, "{text}");
        assert!(answer(1, &input.as_bytes()[..input.len() - 1]).is_none());
        assert!(answer(1, br#"[{"type":"other","value":{}}]"#).is_none());
    }
}
