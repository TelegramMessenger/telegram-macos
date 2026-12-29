#![forbid(unsafe_code)]

mod language;
mod xml;

use std::collections::HashMap;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Error {
    InvalidXml,
    EmptyRegistry,
}

#[derive(Debug, Default)]
pub struct Registry {
    languages: HashMap<String, Vec<String>>,
}

impl Registry {
    pub fn parse(data: &[u8]) -> Result<Self, Error> {
        Ok(Self {
            languages: parse_ordered(data)?.into_iter().collect(),
        })
    }

    pub fn entries(&self) -> &HashMap<String, Vec<String>> {
        &self.languages
    }

    pub fn languages(&self, id: &str) -> &[String] {
        self.languages
            .get(id)
            .or_else(|| {
                let (index, _) = id.bytes().enumerate().find(|&(i, b)| {
                    b == b'+'
                        && (i + 1 == id.len() || telegram_characters::cluster_end(id, i) == i + 1)
                })?;
                self.languages.get(&id[..index])
            })
            .map_or(&[], Vec::as_slice)
    }

    pub fn resolve<'a>(
        &'a self,
        layouts: &str,
        variants: &str,
        active_group: isize,
    ) -> (Vec<&'a str>, Option<&'a str>) {
        let mut variants = variants.split(',');
        let mut ordered = Vec::new();
        let mut current = None;
        let mut id = String::new();
        for (index, layout) in layouts.split(',').enumerate() {
            let variant = variants.next().unwrap_or_default();
            id.clear();
            id.push_str(layout);
            id.push('+');
            id.push_str(variant);
            let codes = self.languages(&id);
            if index as isize == active_group {
                current = codes.first().map(String::as_str);
            }
            for code in codes {
                if !ordered.contains(&code.as_str()) {
                    ordered.push(code.as_str());
                }
            }
        }
        (ordered, current)
    }
}

pub fn parse_ordered(data: &[u8]) -> Result<Vec<(String, Vec<String>)>, Error> {
    let input = String::from_utf8_lossy(data);
    let mut reader = RulesReader::default();
    xml::read(&input, &mut reader)?;
    if reader.entries.is_empty() {
        return Err(Error::EmptyRegistry);
    }
    Ok(reader.entries)
}

#[derive(Default)]
struct RulesReader {
    entries: Vec<(String, Vec<String>)>,
    layout: String,
    name: String,
    codes: Vec<String>,
}

impl RulesReader {
    fn begin(&mut self, tag: &str) {
        match tag {
            "layout" => self.layout.clear(),
            "configItem" => {
                self.name.clear();
                self.codes.clear();
            }
            _ => {}
        }
    }

    fn finish(&mut self, path: &[&str], tag: &str, text: &str) {
        let value = text.trim_matches(|c: char| c.is_whitespace() || c == '\u{200b}');
        match tag {
            "name" if path.last() == Some(&"configItem") => value.clone_into(&mut self.name),
            "iso639Id" if path.last() == Some(&"languageList") => {
                if let Some(code) = language::code(value) {
                    self.codes.push(code.to_owned());
                }
            }
            "configItem" if !self.name.is_empty() => {
                let id = match path {
                    ["xkbConfigRegistry", "layoutList", "layout"] => {
                        self.layout.clone_from(&self.name);
                        self.name.clone()
                    }
                    [
                        "xkbConfigRegistry",
                        "layoutList",
                        "layout",
                        "variantList",
                        "variant",
                    ] if !self.layout.is_empty() && !self.codes.is_empty() => {
                        format!("{}+{}", self.layout, self.name)
                    }
                    _ => return,
                };
                self.entries.push((id, std::mem::take(&mut self.codes)));
            }
            _ => {}
        }
    }
}
