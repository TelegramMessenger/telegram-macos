use crate::{Fallback, ascii, policy};
use std::collections::HashMap;

pub fn key(width: f64, theme: &str) -> Result<String, Fallback> {
    if !(i64::MIN as f64..-(i64::MIN as f64)).contains(&width.trunc()) {
        return Err(Fallback::Width);
    }
    Ok(format!("{}|{theme}", width as i64))
}

pub fn matching<'a, T>(
    width: f64,
    live: Option<&str>,
    layouts: impl IntoIterator<Item = (&'a str, &'a T)>,
) -> Result<Option<&'a T>, Fallback> {
    let prefix = key(width, "")?;
    let mut first = None;
    let live = live.map(ascii).transpose()?;
    for (name, value) in layouts {
        if ascii(name)?.starts_with(&prefix) {
            if Some(name) == live {
                return Ok(Some(value));
            }
            first.get_or_insert(value);
        }
    }
    Ok(first)
}

#[derive(Default)]
pub struct Heights {
    known: HashMap<String, f64>,
    last: f64,
}

#[derive(Debug, PartialEq)]
pub enum Change {
    None,
    First,
    Changed,
}

impl Heights {
    pub fn known(&self, key: &str) -> Result<bool, Fallback> {
        Ok(self.known.contains_key(ascii(key)?))
    }

    pub fn prepare(&mut self, height: f64, key: &str) -> Result<Change, Fallback> {
        let key = ascii(key)?;
        if height <= 0. || height.is_nan() {
            return Ok(Change::None);
        }
        if self.last == 0. {
            self.last = height
        }
        Ok(match self.known.insert(key.into(), height) {
            None => Change::First,
            Some(old) if old == height => Change::None,
            _ => Change::Changed,
        })
    }

    pub fn show(&mut self, height: f64, live: Option<&str>) -> Result<bool, Fallback> {
        let changed = policy::changed(self.last, height);
        if height > 0. {
            if let Some(name) = live {
                self.known.insert(ascii(name)?.into(), height);
            }
            self.last = height;
        }
        Ok(changed)
    }

    pub fn height(&self, width: f64, live: Option<&str>) -> Result<Option<f64>, Fallback> {
        let prefix = key(width, "")?;
        if let Some(name) = live
            && ascii(name)?.starts_with(&prefix)
            && let Some(h) = self.known.get(name)
        {
            return Ok(Some(*h));
        }
        let mut candidates = self.known.iter().filter(|(k, _)| k.starts_with(&prefix));
        let first = candidates.next().map(|(_, h)| *h);
        if candidates.next().is_some() {
            return Err(Fallback::LayoutOrder);
        }
        Ok(first)
    }

    pub fn expected(&self, width: f64, live: Option<&str>, hint: f64, web_kit: bool) -> Result<f64, Fallback> {
        let minimum = if web_kit { policy::WEB_KIT_FALLBACK } else { 0. };
        Ok(self.height(width, live)?.unwrap_or(if self.last > 0. {
            self.last
        } else if hint < minimum {
            minimum
        } else {
            hint
        }))
    }

    pub fn forget(&mut self) {
        self.known.clear()
    }
}
