#![forbid(unsafe_code)]

mod cards;
mod records;
mod selection;
mod rank;
pub use rank::map_rank;

pub use cards::*;
pub use records::*;
pub use selection::*;

#[derive(Debug, PartialEq, Eq)]
pub enum Refusal {
    TextComparison,
    DuplicateField,
    InvalidScore,
    PartCount,
    RecordDepth,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Bucket {
    Unavailable,
    Data,
    Image,
    Point,
    Starter,
    Other,
}

#[derive(Clone, Copy, Default)]
pub struct Ids {
    pub peer: bool,
    pub message: bool,
}

impl Ids {
    pub fn require(&mut self, kind: &str, omittable: bool, nullable: bool) {
        if !omittable && !nullable {
            self.peer |= kind == "peerId";
            self.message |= kind == "messageId";
        }
    }
}

pub struct Entry<'a> {
    pub id: &'a str,
    pub bucket: Bucket,
    pub kind: &'a str,
    pub strong: &'a str,
    pub normal: &'a str,
    pub choices: &'a [&'a str],
    pub weak: &'a [&'a str],
    pub card: &'a [(&'a str, Field<'a>)],
    pub sample: Option<Sample<'a>>,
    pub covers: &'a [&'a [&'a str]],
    pub needs: Ids,
    pub provides: Ids,
    pub live: bool,
}

pub struct Section<'a> {
    pub id: &'a str,
    pub title: &'a str,
    pub kind: &'a str,
    pub names: &'a str,
    pub keywords: String,
    pub text: String,
    pub prior: f64,
}

impl<'a> Entry<'a> {
    pub fn section(&self, known: &[Known<'a>]) -> Result<Section<'a>, Refusal> {
        let mut records = Records::new(known);
        let shape = self.sample.map(|s| records.shape(s)).transpose()?;
        let definitions = records.definitions()?;
        let mut fields = self.card.to_vec();
        if let Some(result) = &shape {
            fields.retain(|(k, _)| *k != "returns");
            fields.push(("returns", Field::Text(result)));
        }
        let pairs: Vec<_> = definitions.iter().map(|(k, v)| (*k, v.as_str())).collect();
        if !pairs.is_empty() {
            fields.retain(|(k, _)| *k != "records");
            fields.push(("records", Field::Record(&pairs)));
        }
        let mut text = card_text(&fields)?;
        let mut weak = self.weak.join(" ");
        if let Some(sample) = self.sample {
            let keys = collect_keys(sample)?;
            if !keys.is_empty() {
                if !self.weak.is_empty() {
                    weak.push(' ');
                }
                weak.push_str(&keys.join(" "));
            }
        }
        if !weak.is_empty() {
            text.push_str("\nFields: ");
            text.push_str(&weak);
        }
        let title = self
            .card
            .iter()
            .find_map(|&(key, field)| match (key, field) {
                ("name", Field::Text(name)) => Some(name),
                _ => None,
            })
            .unwrap_or(self.id);
        let mut keywords = self.normal.to_owned();
        for choice in self.choices {
            keywords.push(' ');
            keywords.push_str(choice);
        }
        Ok(Section {
            id: self.id,
            title,
            kind: self.kind,
            names: self.strong,
            keywords,
            text,
            prior: if self.live { 1.05 } else { 1.0 },
        })
    }

    pub fn covered(&self, terms: &[Term<'_>]) -> Result<bool, Refusal> {
        if !self.covers.is_empty() && terms.iter().any(|t| t.phrase && !t.text.is_ascii()) {
            return Err(Refusal::TextComparison);
        }
        for phrase in self.covers {
            if phrase.iter().any(|w| !w.is_ascii()) {
                return Err(Refusal::TextComparison);
            }
            if !phrase.is_empty() && phrase.iter().all(|w| terms.iter().any(|t| t.phrase && t.text == *w)) {
                return Ok(true);
            }
        }
        Ok(false)
    }
}
