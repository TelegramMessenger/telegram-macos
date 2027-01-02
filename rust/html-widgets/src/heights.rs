use crate::{Fallback, ascii, policy};
use std::{collections::HashMap, sync::Mutex};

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
    pub fn known(&self, key: &str) -> bool {
        self.known.contains_key(key)
    }

    pub fn prepare(&mut self, height: f64, key: &str) -> Change {
        if height <= 0. || height.is_nan() {
            return Change::None;
        }
        if self.last == 0. {
            self.last = height
        }
        match self.known.insert(key.into(), height) {
            None => Change::First,
            Some(old) if old == height => Change::None,
            _ => Change::Changed,
        }
    }

    pub fn show(&mut self, height: f64, live: Option<&str>) -> bool {
        let changed = policy::changed(self.last, height);
        if height > 0. {
            if let Some(name) = live {
                self.known.insert(name.into(), height);
            }
            self.last = height;
        }
        changed
    }

    pub fn height(&self, width: f64, live: Option<&str>) -> Result<Option<f64>, Fallback> {
        let prefix = key(width, "")?;
        if let Some(name) = live
            && name.starts_with(&prefix)
            && let Some(h) = self.known.get(name)
        {
            return Ok(Some(*h));
        }
        let candidates = self.known.iter().filter(|(k, _)| k.starts_with(&prefix));
        Ok(candidates.min_by_key(|(k, _)| *k).map(|(_, h)| *h))
    }

    pub fn expected(&self, width: f64, live: Option<&str>, hint: f64, web_kit: bool) -> Result<f64, Fallback> {
        let minimum = if web_kit { policy::WEB_KIT_FALLBACK } else { 0. };
        Ok(self.height(width, live)?.unwrap_or(if self.last > 0. {
            self.last
        } else if hint <= minimum {
            minimum
        } else {
            hint
        }))
    }

    pub fn forget(&mut self) {
        self.known.clear()
    }
}

#[derive(Default)]
struct Shown {
    heights: Heights,
    live: Option<String>,
}

#[derive(Default)]
pub struct Sizes(Mutex<Shown>);

fn number(bytes: &[u8]) -> Option<f64> {
    Some(f64::from_bits(u64::from_le_bytes(bytes.try_into().ok()?)))
}

impl Sizes {
    pub fn run(&self, request: &[u8]) -> Option<Vec<u8>> {
        let (&operation, rest) = request.split_first()?;
        let mut shown = self.0.lock().ok()?;
        let Shown { heights, live } = &mut *shown;
        let bits = |value: f64| value.to_bits().to_le_bytes().to_vec();
        Some(match operation {
            1 => vec![u8::from(heights.known(std::str::from_utf8(rest).ok()?))],
            2 => {
                *live = Some(std::str::from_utf8(rest).ok()?.into());
                Vec::new()
            }
            3 => heights.height(number(rest)?, live.as_deref()).ok()?.map_or_else(Vec::new, bits),
            4 => {
                let (width, rest) = rest.split_at_checked(8)?;
                let (hint, web_kit) = rest.split_at_checked(8)?;
                let [web_kit @ (0 | 1)] = web_kit else {
                    return None;
                };
                bits(heights.expected(number(width)?, live.as_deref(), number(hint)?, *web_kit == 1).ok()?)
            }
            5 => {
                let (height, key) = rest.split_at_checked(8)?;
                let change = heights.prepare(number(height)?, std::str::from_utf8(key).ok()?);
                vec![match change {
                    Change::None => 0,
                    Change::First => 1,
                    Change::Changed => 2,
                }]
            }
            6 => vec![u8::from(heights.show(number(rest)?, live.as_deref()))],
            7 if rest.is_empty() => {
                heights.forget();
                Vec::new()
            }
            _ => return None,
        })
    }
}
