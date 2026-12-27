#![forbid(unsafe_code)]

#[derive(Clone, Copy, Debug)]
pub enum Kind<'a> {
    Url,
    Email,
    TextUrl(&'a str),
    Other,
}

#[derive(Clone, Copy, Debug)]
pub struct Mark<'a> {
    pub start: i64,
    pub end: i64,
    pub kind: Kind<'a>,
}

#[derive(Debug, PartialEq)]
pub struct Link {
    pub url: String,
    pub label: String,
    pub is_email: bool,
}

pub fn links(text: &str, marks: &[Mark]) -> Vec<Link> {
    let units: Vec<u16> = text.encode_utf16().collect();
    marks
        .iter()
        .filter_map(|mark| {
            let label = || {
                let start = usize::try_from(mark.start).ok()?;
                let end = usize::try_from(mark.end).ok()?;
                let part = units.get(start..end).filter(|part| !part.is_empty())?;
                Some(String::from_utf16_lossy(part))
            };
            let link = |url: String, label: String, is_email| Link { url, label, is_email };
            match mark.kind {
                Kind::TextUrl(url) => {
                    let label = label().unwrap_or_else(|| url.to_owned());
                    Some(link(url.to_owned(), label, false))
                }
                Kind::Url | Kind::Email => {
                    let label = label()?;
                    let is_email = matches!(mark.kind, Kind::Email);
                    Some(link(label.clone(), label, is_email))
                }
                Kind::Other => None,
            }
        })
        .collect()
}
