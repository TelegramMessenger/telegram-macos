use crate::Refusal;
use std::collections::HashSet;

type Row<'a> = &'a [(&'a str, Sample<'a>)];
pub type Known<'a> = (&'a str, &'a [&'a str]);

#[derive(Clone, Copy)]
pub enum Sample<'a> {
    Null,
    Bool,
    Int,
    Double,
    String(&'a str),
    Spans,
    List(&'a [Sample<'a>]),
    Record(Row<'a>),
}

fn unlist(mut value: Sample<'_>) -> Result<(usize, Sample<'_>), Refusal> {
    let mut n = 0;
    while let Sample::List([first, ..]) = value {
        if n == 128 {
            return Err(Refusal::RecordDepth);
        }
        n += 1;
        value = *first;
    }
    Ok((n, value))
}

pub fn collect_keys(value: Sample<'_>) -> Result<Vec<&str>, Refusal> {
    fn collect<'a>(value: Sample<'a>, depth: usize, out: &mut Vec<&'a str>) -> Result<(), Refusal> {
        if depth < 3
            && let Sample::Record(fields) = unlist(value)?.1
        {
            for &(key, item) in fields {
                out.push(key);
                collect(item, depth + 1, out)?;
            }
        }
        Ok(())
    }
    let mut out = vec![];
    collect(value, 0, &mut out)?;
    Ok(out)
}

pub struct Records<'a> {
    known: &'a [Known<'a>],
    examples: Vec<(&'a str, Row<'a>)>,
}

impl<'a> Records<'a> {
    pub fn new(known: &'a [Known<'a>]) -> Self {
        Self { known, examples: Vec::new() }
    }

    pub fn shape(&mut self, value: Sample<'a>) -> Result<String, Refusal> {
        self.describe(value, 0)
    }

    fn describe(&mut self, value: Sample<'a>, depth: usize) -> Result<String, Refusal> {
        let (lists, value) = unlist(value)?;
        let name = match value {
            Sample::Null => "nil",
            Sample::Bool => "Bool",
            Sample::Int => "Int",
            Sample::Double => "Double",
            Sample::Spans => "Text",
            Sample::List(_) => "[]",
            Sample::String(text) => {
                let mut kind = "String";
                for (prefix, label) in [("peer:", "PeerID"), ("message:", "MessageID"), ("media:", "MediaID")] {
                    if let Some(rest) = text.strip_prefix(prefix) {
                        if rest.starts_with(|c: char| !c.is_ascii()) {
                            return Err(Refusal::TextComparison);
                        }
                        kind = label;
                    }
                }
                kind
            }
            Sample::Record(row) => {
                let mut keys = HashSet::with_capacity(row.len());
                for &(key, _) in row {
                    if !key.is_ascii() {
                        return Err(Refusal::TextComparison);
                    }
                    if !keys.insert(key) {
                        return Err(Refusal::DuplicateField);
                    }
                }
                let mut found = None;
                for &(name, pattern) in self.known {
                    if !name.is_ascii() || pattern.iter().any(|key| !key.is_ascii()) {
                        return Err(Refusal::TextComparison);
                    }
                    if pattern.len() == keys.len() && pattern.iter().all(|key| keys.contains(key)) {
                        if pattern.iter().enumerate().any(|(i, k)| pattern[..i].contains(k)) {
                            return Err(Refusal::DuplicateField);
                        }
                        found = Some(name);
                        break;
                    }
                }
                if let Some(name) = found {
                    if !self.examples.iter().any(|e| e.0 == name) {
                        self.examples.push((name, row));
                    }
                    name
                } else if depth >= 2 {
                    "{…}"
                } else {
                    &format!("{{{}}}", self.fields(row, depth + 1)?)
                }
            }
        };
        Ok(format!("{}{}{}", "[".repeat(lists), name, "]".repeat(lists)))
    }

    fn fields(&mut self, row: Row<'a>, depth: usize) -> Result<String, Refusal> {
        let mut parts = Vec::with_capacity(row.len());
        for &(key, value) in row {
            parts.push(if matches!(value, Sample::Null) {
                format!("{key}?")
            } else {
                format!("{key}: {}", self.describe(value, depth)?)
            });
        }
        Ok(parts.join(", "))
    }

    pub fn definitions(mut self) -> Result<Vec<(&'a str, String)>, Refusal> {
        let mut out = vec![];
        while let Some(&(name, row)) = self.examples.get(out.len()) {
            out.push((name, self.fields(row, 1)?));
        }
        Ok(out)
    }
}
