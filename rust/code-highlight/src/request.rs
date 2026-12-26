use crate::limits::{MAXIMUM_CODE_BYTES, normalized_language};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Request<'a> {
    pub language: String,
    pub code: &'a str,
}

impl<'a> Request<'a> {
    pub fn new(code: &'a str, language: &str) -> Option<Self> {
        if code.len() > MAXIMUM_CODE_BYTES {
            return None;
        }
        Some(Self { language: normalized_language(language)?, code })
    }

    pub fn parse(payload: &'a [u8]) -> Option<Self> {
        let (&count, rest) = payload.split_first()?;
        let (language, rest) = rest.split_at_checked(usize::from(count))?;
        let (count, code) = rest.split_first_chunk()?;
        if code.len() > MAXIMUM_CODE_BYTES || code.len() != u32::from_le_bytes(*count) as usize {
            return None;
        }
        fn text(bytes: &[u8]) -> Option<&str> {
            let text = str::from_utf8(bytes).ok()?;
            Some(if cfg!(target_vendor = "apple") { text } else { text.strip_prefix('\u{feff}').unwrap_or(text) })
        }
        let language = text(language)?;
        Self::new(text(code)?, language).filter(|request| request.language == language)
    }

    pub fn payload(&self) -> Vec<u8> {
        let count = self.code.len() as u32;
        [&[self.language.len() as u8], self.language.as_bytes(), &count.to_le_bytes(), self.code.as_bytes()].concat()
    }
}
