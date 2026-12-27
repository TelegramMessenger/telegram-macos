mod alphabetic;

const MAX_LINES: usize = 4096;
const MAX_WORDS: usize = 65_536;
const MAX_UNITS: usize = 1024;
const MAX_LANGUAGES: usize = 256;
const MAX_SCRIPTS: usize = 4;

pub struct Word<'a> {
    pub text: &'a str,
    pub frame: [f64; 4],
}

pub struct Page<'a> {
    pub lines: &'a [&'a [Word<'a>]],
    pub angle: f64,
}

#[derive(Debug, PartialEq)]
pub struct Reading {
    pub text: String,
    pub corners: [[f64; 2]; 4],
    pub bounds: [f64; 4],
}

#[derive(Debug, Default, PartialEq)]
pub struct Recognition {
    pub language: Option<usize>,
    pub lines: Vec<Reading>,
}

fn other_script(language: &str) -> bool {
    let language = language.to_lowercase();
    let mut parts = crate::signs::split(&language, b'-', crate::signs::Skip::Nothing).filter(|part| !part.is_empty());
    let Some(code) = parts.next() else { return false };
    matches!(
        code,
        "ar" | "be" | "bg" | "el" | "fa" | "he" | "hi" | "ja" | "kk" | "ko" | "mk" | "ru" | "sr" | "th" | "uk" | "zh"
    ) && !parts.any(|part| part == "latn")
}

fn alphabetic(ch: char) -> bool {
    if ch.is_ascii() {
        return ch.is_ascii_alphabetic();
    }
    alphabetic::BOUNDARIES.partition_point(|&edge| edge <= ch as u32) % 2 == 1
}

fn score(page: &Page<'_>) -> (usize, usize) {
    let (mut own, mut letters) = (0, 0);
    for word in page.lines.iter().flat_map(|line| line.iter()) {
        for ch in word.text.chars().filter(|&ch| alphabetic(ch)) {
            letters += 1;
            if !matches!(ch as u32, 0..=0x36f | 0x1e00..=0x1eff | 0xfb00..=0xfb06) {
                own += 1;
            }
        }
    }
    (own, letters)
}

fn unspaced(ch: char) -> bool {
    matches!(ch as u32, 0x2e80..=0x31ff | 0x3400..=0x9fff | 0xf900..=0xfaff | 0xff00..=0xffef | 0x20000..=0x3ffff)
}

fn reading(words: &[Word<'_>], place: impl Fn(f64, f64) -> [f64; 2]) -> Option<Reading> {
    let mut text = String::with_capacity(words.iter().map(|word| word.text.len() + 1).sum());
    let mut left = f64::INFINITY;
    let mut top = f64::INFINITY;
    let mut right = f64::NEG_INFINITY;
    let mut bottom = f64::NEG_INFINITY;
    for word in words {
        if word.text.is_empty() || !word.frame.iter().all(|n| n.is_finite()) {
            continue;
        }
        if !text.is_empty() && (!text.ends_with(unspaced) || !word.text.starts_with(unspaced)) {
            text.push(' ');
        }
        text.push_str(word.text);
        let [x, y, w, h] = word.frame;
        left = left.min(x).min(x + w);
        right = right.max(x).max(x + w);
        top = top.min(y).min(y + h);
        bottom = bottom.max(y).max(y + h);
    }
    if text.is_empty() {
        return None;
    }
    let corners = [place(left, top), place(right, top), place(left, bottom), place(right, bottom)];
    let axis = |index: usize| {
        let values = corners.map(|point| point[index]);
        let start = values.into_iter().fold(1., f64::min);
        (start, values.into_iter().fold(0., f64::max) - start)
    };
    let (x, width) = axis(0);
    let (y, height) = axis(1);
    Some(Reading { text, corners, bounds: [x, y, width, height] })
}

fn fits_host(text: &str) -> bool {
    text.len() <= MAX_UNITS || (text.len() <= 3 * MAX_UNITS && text.encode_utf16().count() <= MAX_UNITS)
}

impl Page<'_> {
    fn fits(&self) -> bool {
        self.lines.len() <= MAX_LINES
            && self.lines.iter().map(|line| line.len()).sum::<usize>() <= MAX_WORDS
            && self.lines.iter().all(|line| line.iter().all(|word| fits_host(word.text)))
    }

    fn readings(&self, size: [usize; 2]) -> Vec<Reading> {
        let [width, height] = size.map(|n| n as f64);
        let turn = if self.angle.is_finite() { self.angle * std::f64::consts::PI / 180.0 } else { 0.0 };
        let (sin, cos) = turn.sin_cos();
        let unit = |v: f64| if v.is_nan() { 0.0 } else { v.clamp(0.0, 1.0) };
        let place = |x: f64, y: f64| {
            let (x, y) = (x - width / 2.0, y - height / 2.0);
            [unit(0.5 + (x * cos - y * sin) / width), unit(0.5 - (x * sin + y * cos) / height)]
        };
        self.lines.iter().filter_map(|words| reading(words, place)).collect()
    }
}

pub fn read<'a, E>(
    size: [usize; 2],
    languages: &[&str],
    mut page: impl FnMut(usize) -> Result<Option<Page<'a>>, E>,
) -> Result<Option<Recognition>, E> {
    if languages.is_empty() {
        return Ok(Some(Recognition::default()));
    }
    if size.contains(&0)
        || size[0] > (crate::limits::PIXEL_BYTES / 4) / size[1]
        || languages.len() > MAX_LANGUAGES
        || !languages.iter().all(|tag| fits_host(tag))
    {
        return Ok(None);
    }
    let mut best = None;
    let mut most = 0;
    let mut enough = false;
    let scripts = (0..languages.len()).filter(|&i| other_script(languages[i])).take(MAX_SCRIPTS);
    for index in scripts {
        let Some(candidate) = page(index)? else { continue };
        if !candidate.fits() {
            return Ok(None);
        }
        let (own, letters) = score(&candidate);
        if best.is_none() || own > most {
            most = own;
            enough = own > 0 && own * 10 >= letters;
            best = Some((index, candidate));
        }
    }
    if !enough
        && let Some(index) = languages.iter().position(|name| !other_script(name))
        && let Some(candidate) = page(index)?
    {
        if !candidate.fits() {
            return Ok(None);
        }
        if !candidate.lines.is_empty() || best.is_none() {
            best = Some((index, candidate));
        }
    }
    Ok(best.map(|(index, page)| Recognition { language: Some(index), lines: page.readings(size) }))
}
