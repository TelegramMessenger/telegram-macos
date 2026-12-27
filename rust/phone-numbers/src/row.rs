use crate::pattern::Pattern;
use crate::table::ROWS;
use std::sync::OnceLock;

static READ: [OnceLock<Row>; ROWS.len()] = [const { OnceLock::new() }; ROWS.len()];

#[derive(Debug)]
pub(crate) struct Row {
    regions: &'static str,
    region_patterns: OnceLock<Box<[(&'static str, Pattern)]>>,
    prefix: Option<Pattern>,
    inserted: &'static str,
    valid: Option<Pattern>,
    extension_label: &'static str,
    formats: Box<[Format]>,
}

#[derive(Debug)]
struct Format {
    leading: Option<Pattern>,
    digits: Pattern,
    text: &'static str,
}

fn pattern(text: &str) -> Option<Pattern> {
    (!text.is_empty()).then(|| Pattern::new(text))
}

impl Row {
    pub(crate) fn of(calling_code: u16) -> Option<&'static Self> {
        let index = ROWS.binary_search_by_key(&calling_code, |row| row.0).ok()?;
        Some(READ[index].get_or_init(|| Self::new(ROWS[index].1)))
    }

    fn new(row: &'static str) -> Self {
        let mut fields = row.split(';');
        let mut field = || fields.next().unwrap_or_default();
        let (regions, prefix, inserted, valid, extension_label) = (field(), field(), field(), field(), field());
        let formats: Vec<_> = fields.collect();
        let formats = formats.as_chunks().0.iter();
        Self {
            regions,
            region_patterns: OnceLock::new(),
            prefix: pattern(prefix),
            inserted,
            valid: pattern(valid),
            extension_label: if extension_label.is_empty() { " ext. " } else { extension_label },
            formats: formats
                .map(|&[leading, digits, text]| Format {
                    leading: pattern(leading),
                    digits: Pattern::new(digits),
                    text,
                })
                .collect(),
        }
    }

    pub(crate) fn extension_label(&self) -> &'static str {
        self.extension_label
    }

    pub(crate) fn without_national_prefix(&self, number: &str) -> String {
        let Some(found) = self.prefix.as_ref().and_then(|prefix| prefix.at_start(number)) else {
            return number.to_owned();
        };
        let rest = &number[found.end..];
        let result = match &number[found.group(1)] {
            "" => rest.to_owned(),
            group => [self.inserted, group, rest].concat(),
        };
        let was_valid = self.valid.as_ref().is_some_and(|valid| valid.is_whole(number) && !valid.is_whole(&result));
        if was_valid { number.to_owned() } else { result }
    }

    pub(crate) fn format(&self, number: &str, text: &mut String) {
        let mut formats = self.formats.iter().filter(|format| {
            let leading = format.leading.as_ref();
            leading.is_none_or(|leading| leading.at_start(number).is_some())
        });
        let Some((format, found)) = formats.find_map(|format| Some((format.text, format.digits.whole(number)?))) else {
            text.push_str(number);
            return;
        };
        let mut parts = format.split('$');
        text.push_str(parts.next().unwrap_or_default());
        for part in parts {
            let (group, rest) = part.split_at(1);
            text.push_str(&number[found.group(group.parse().unwrap_or_default())]);
            text.push_str(rest);
        }
    }

    pub(crate) fn region(&self, number: &str) -> Option<&'static str> {
        if !self.regions.contains('/') {
            return Some(self.regions);
        }
        let read = || {
            let fields: Vec<_> = self.regions.split('/').collect();
            fields.as_chunks().0.iter().map(|&[name, numbers]| (name, Pattern::new(numbers))).collect()
        };
        let mut regions = self.region_patterns.get_or_init(read).iter();
        regions.find(|region| region.1.is_whole(number)).map(|region| region.0)
    }
}
