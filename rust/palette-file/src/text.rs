use crate::color::{Color, is_space, literal, max, min, stands_alone};
use crate::double::float;
use crate::shade::Shade;
use crate::{PaletteFile, Theme, Wallpaper};
use std::collections::BTreeMap;
use telegram_characters::{cluster_end, joins_the_last, joins_the_next};

const SIZE_LIMIT: usize = 1024 * 1024;
const LINE_LIMIT: usize = 1024;

pub fn read_text(text: &str) -> Result<PaletteFile, String> {
    if text.len() > SIZE_LIMIT {
        return Err("size".to_owned());
    }
    let mut name = None;
    let mut file = PaletteFile::new();
    let mut colors = BTreeMap::new();
    for line in text.split('\n').filter(|line| line.len() <= LINE_LIMIT) {
        let Some((key, value)) = halves(line, '=') else { continue };
        let (key, value) = (value_of(key), value_of(value));
        match key.as_str() {
            "name" => name = Some(value),
            "copyright" => file.copyright = value,
            "isDark" => file.is_dark = value.parse() == Ok(1),
            "tinted" => file.tinted = value.parse() == Ok(1),
            "wallpaper" => file.wallpaper = Wallpaper::read(&value),
            "parent" => file.parent = Theme::named(&value).unwrap_or(Theme::DayClassic),
            "bubbleBackground_outgoing" => file.outgoing = pieces(&value, ',').filter_map(literal).collect(),
            _ => {
                if let Some(color) = color(&value) {
                    colors.insert(key, color);
                }
            }
        }
    }
    file.name = name.ok_or("name")?;
    file.entries = colors.into_iter().collect();
    Ok(file)
}

fn color(value: &str) -> Option<Color> {
    let (digits, alpha) = match halves(value, ':') {
        None => (value, 1.0),
        Some((digits, alpha)) => (digits, float(trimmed(alpha))?),
    };
    let digits = trimmed(digits);
    let six = digits.len().saturating_sub(6);
    let (before, last) = (digits.get(..six)?, &digits[six..]);
    if before.chars().next_back().is_some_and(joins_the_next) {
        return None;
    }
    let rgb = u32::try_from(i64::from_str_radix(last, 16).ok()?).ok()?;
    Some(Color::new(rgb, max(0.0, min(1.0, f64::from(alpha)))))
}

fn places(text: &str, mark: char) -> impl Iterator<Item = usize> {
    text.match_indices(mark).map(|(at, _)| at).filter(|&at| stands_alone(text, at))
}

fn halves(text: &str, mark: char) -> Option<(&str, &str)> {
    places(text, mark).next().map(|at| (&text[..at], &text[at + 1..]))
}

fn pieces(text: &str, mark: char) -> impl Iterator<Item = &str> {
    let mut start = 0;
    places(text, mark).chain([text.len()]).map(move |end| {
        let piece = &text[start..end];
        start = end + 1;
        piece
    })
}

fn is_blank(character: char) -> bool {
    is_space(character) || matches!(character, '\n'..='\r' | '\u{85}' | '\u{2028}' | '\u{2029}')
}

fn trimmed(text: &str) -> &str {
    let mut rest = text.trim_start_matches(is_blank);
    while let Some(at) = rest.rfind(is_blank)
        && cluster_end(rest, at) == rest.len()
    {
        rest = &rest[..at];
    }
    rest
}

fn value_of(text: &str) -> String {
    let mut characters = trimmed(text).chars().peekable();
    let mut value = String::with_capacity(text.len());
    while let Some(character) = characters.next() {
        let is_break = character == '\u{2028}' && !characters.peek().copied().is_some_and(joins_the_last);
        value.push(if is_break { '\n' } else { character });
    }
    value
}

pub struct Sheet<'a> {
    pub is_dark: bool,
    pub tinted: bool,
    pub name: &'a str,
    pub parent: &'a str,
    pub copyright: &'a str,
    pub wallpaper: &'a str,
    pub colors: Vec<(&'a str, Shade)>,
    pub outgoing: Vec<Shade>,
}

impl Sheet<'_> {
    pub fn text(&self) -> String {
        let (is_dark, tinted) = (u8::from(self.is_dark), u8::from(self.tinted));
        let mut text = format!(
            "isDark = {is_dark}\ntinted = {tinted}\nname = {}\n\
             //Fallback for parameters which didn't define. Available values: day, dayClassic, dark, nightAccent\n\
             parent = {}\ncopyright = {}\n",
            self.name, self.parent, self.copyright
        );
        for (name, shade) in &self.colors {
            if *name == "chatBackground" {
                text += "//Parameter is usually using for minimalistic chat mode, but also works as fallback for bubbles if \
                         wallpaper not installed\n";
            }
            text += &format!("{name} = {}\n", shade.hex());
        }
        if !self.outgoing.is_empty() {
            let outgoing: Vec<String> = self.outgoing.iter().map(Shade::hex).collect();
            text += &format!("bubbleBackground_outgoing = {}\n", outgoing.join(","));
        }
        text += "//Parameter only affects bubble chat mode. Available values: none, builtin, hexColor or url to cloud backgound \
                 like a t.me/bg/%slug%\n";
        text + &format!("wallpaper = {}\n", self.wallpaper)
    }
}
