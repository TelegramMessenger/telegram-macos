use loom_bridge::{LoomBridgeAnswer, bytes};
use loom_mini_app_rules::json::{Json, Number, parse};
use std::collections::HashMap;
use std::hash::{BuildHasher, RandomState};
use std::ops::Range;
use telegram_characters::canonical;
use telegram_draft_blocks::{Block, Draft, Format, Mark, Style, convert as make_blocks};
use telegram_formulas::article_formulas;

const PARAGRAPH: &str = r#""style":"body","paragraph":{"alignment":"natural","firstLineIndent":0,"headIndent":0,"paragraphSpacingBefore":0,"paragraphSpacingAfter":0,"lineHeightMultiple":1}"#;
const STYLES: [&str; 6] = ["bold", "italic", "underline", "strikethrough", "inlineCode", "spoiler"];

pub fn convert(task: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| match task {
        0 => document(input),
        1 => formulas(input),
        _ => None,
    })
}

fn formulas(input: &[u8]) -> Option<Vec<u8>> {
    let mut out = Vec::new();
    for found in article_formulas(&[std::str::from_utf8(input).ok()?]) {
        for value in [found.range.start, found.range.end, found.latex.start, found.latex.end] {
            out.extend_from_slice(&(value as u64).to_le_bytes());
        }
    }
    Some(out)
}

fn whole(value: Option<&Json>) -> Option<i64> {
    match value?.number()? {
        Number::Signed(value) => Some(value),
        Number::Decimal { negative, mantissa, exponent } => {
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
            let format = whole(entity.get("format")).map_or_else(String::new, |format| format!("&f={format}"));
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
        let (high, low) = (self.random.hash_one(self.ids), self.random.hash_one(!self.ids));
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
                    let reference = format!("\"emoji\":{{\"id\":\"{file}\",\"instanceID\":{},\"altText\":{alt}}}", self.id());
                    self.emoji.insert(key, reference);
                }
                attributes.push(self.emoji[&key].clone());
                "\"\u{fffc}\"".to_owned()
            }
            None => self.text(run.text.clone()),
        };
        self.out += &format!("{{\"text\":{text},\"attributes\":{{{}}}}}", attributes.join(","));
        Some(())
    }

    fn paragraph(&mut self, runs: Range<usize>) -> Option<()> {
        let id = self.id();
        self.out += &format!("{{\"type\":\"paragraph\",\"value\":{{\"id\":{id},{PARAGRAPH},\"runs\":[");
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
                &Block::Quote { mark, ref children, .. } => {
                    let collapsed = self.entities.get(mark).and_then(|entity| entity.get("cl")?.boolean());
                    let id = self.id();
                    self.out += &format!("{{\"type\":\"blockQuote\",\"value\":{{\"id\":{id},\"children\":[");
                    self.blocks(children.clone())?;
                    self.out += &format!("],\"collapsed\":{}}}}}", collapsed == Some(true));
                    at = children.end;
                    continue;
                }
                &Block::Code { ref text, mark } => {
                    let language = self.entities.get(mark).and_then(|entity| entity.get("language")?.string());
                    let language = language.filter(|name| !name.is_empty()).map(quoted);
                    let language = language.map_or_else(String::new, |name| format!("\"language\":{name},"));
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
    let input = parse(input)?;
    let units: Vec<u16> = input.get("text")?.string()?.encode_utf16().collect();
    let Json::Array(entities) = input.get("entities")? else { return None };
    let mut keys: HashMap<String, usize> = HashMap::new();
    let mut links = Vec::with_capacity(entities.len());
    let mut marks = Vec::with_capacity(entities.len());
    for entity in entities {
        let kind = whole(entity.get("_rawValue"))?;
        let link = link(kind, entity)?;
        let format = match (kind, &link) {
            (_, Some(url)) => {
                let next = keys.len();
                Format::Link { equality_key: *keys.entry(canonical(url).into_owned()).or_insert(next) }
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
        marks.push(Mark { range: start..end, format });
        links.push(link);
    }
    let draft = make_blocks(&units, &marks);
    let count = draft.blocks.len();
    let random = RandomState::new();
    let mut writer = Writer { units, entities, links, draft: &draft, emoji: HashMap::new(), random, ids: 0, out: "[".to_owned() };
    if count == 0 {
        writer.paragraph(0..0)?;
    } else {
        writer.blocks(0..count)?;
    }
    writer.out.push(']');
    Some(writer.out.into_bytes())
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
    fn document_answers_blocks_and_refuses_broken_input() {
        let input = r#"{"text":"ab\nc","entities":[{"_rawValue":14,"start":3,"end":4,"cl":true},{"_rawValue":11,"start":0,"end":1,"peerId":34359738375},{"_rawValue":9,"start":1,"end":2,"language":""}]}"#;
        let text = String::from_utf8(answer(0, input.as_bytes()).unwrap()).unwrap();
        assert!(text.contains(r#""link":"tg:\/\/user?id=4294967303""#), "{text}");
        assert!(text.contains(r#""type":"blockQuote","value":{"id":""#), "{text}");
        assert!(text.contains(r#""collapsed":true"#), "{text}");
        assert!(answer(0, &input.as_bytes()[..input.len() - 1]).is_none());
        assert!(answer(0, br#"{"text":"a","entities":[{"start":0,"end":1}]}"#).is_none());
        assert!(answer(2, input.as_bytes()).is_none());
    }

    #[test]
    fn formulas_answer_byte_ranges_and_refuse_broken_text() {
        let words = |values: &[u64]| values.iter().flat_map(|v| v.to_le_bytes()).collect::<Vec<u8>>();
        assert_eq!(answer(1, "é $x^2$ and $$ y $$".as_bytes()).unwrap(), words(&[3, 8, 4, 7, 13, 20, 16, 17]));
        assert!(answer(1, b"$5 and $10").unwrap().is_empty());
        assert!(answer(1, &[b'$', 0xff]).is_none());
    }
}
