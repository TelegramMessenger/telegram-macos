#![forbid(unsafe_code)]

mod color;
mod double;
mod json;

pub use color::{Color, color, patched};
use json::Json;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Theme {
    Day,
    DayClassic,
    Dark,
    NightAccent,
    System,
    Monochrome,
    MonochromeDark,
}

impl Theme {
    pub fn named(name: &str) -> Option<Theme> {
        Some(match name {
            "Day" | "day" => Theme::Day,
            "Day Classic" | "dayClassic" => Theme::DayClassic,
            "Dark" | "dark" => Theme::Dark,
            "Tinted Blue" | "Night Blue" | "nightAccent" => Theme::NightAccent,
            "System" | "system" => Theme::System,
            "Monochrome" | "monochrome" => Theme::Monochrome,
            "Monochrome Dark" | "monochromeDark" => Theme::MonochromeDark,
            _ => return None,
        })
    }
}

#[derive(Clone, Debug, PartialEq)]
pub enum Wallpaper {
    None,
    Builtin,
    Url(String),
    Color(Color),
}

impl Wallpaper {
    pub fn read(text: &str) -> Option<Wallpaper> {
        Some(match text {
            "none" => Wallpaper::None,
            "builtin" => Wallpaper::Builtin,
            _ if color::is_link(text) => Wallpaper::Url(text.to_owned()),
            _ => Wallpaper::Color(color::literal(text)?),
        })
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Accent {
    pub accent: Color,
    pub messages: Option<Vec<Color>>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct PaletteFile {
    pub name: String,
    pub parent: Theme,
    pub is_dark: bool,
    pub tinted: bool,
    pub wallpaper: Option<Wallpaper>,
    pub copyright: String,
    pub accent_list: Vec<Accent>,
    pub entries: Vec<(String, Color)>,
    pub outgoing: Vec<Color>,
}

/// The error is the text of Swift's `PaletteFile.Error.invalid`.
pub fn read(data: &[u8]) -> Result<PaletteFile, String> {
    let Json::Object(members) = json::parse(data)? else { return Err("json".to_owned()) };
    let mut name = None;
    let mut file = PaletteFile {
        name: String::new(),
        parent: Theme::DayClassic,
        is_dark: false,
        tinted: false,
        wallpaper: None,
        copyright: "Telegram".to_owned(),
        accent_list: Vec::new(),
        entries: Vec::new(),
        outgoing: Vec::new(),
    };
    for (key, value) in members {
        match (key.as_str(), value) {
            ("name", Json::String(text)) => name = Some(text),
            ("parent", Json::String(text)) => file.parent = Theme::named(&text).unwrap_or(Theme::DayClassic),
            ("isDark", Json::Bool(flag)) => file.is_dark = flag,
            ("tinted", Json::Bool(flag)) => file.tinted = flag,
            ("wallpaper", Json::String(text)) => file.wallpaper = Some(required(Wallpaper::read(&text), &key)?),
            ("copyright", Json::String(text)) => file.copyright = text,
            ("accentList", Json::Array(list)) => {
                file.accent_list = list.into_iter().map(accent).collect::<Result<_, _>>()?;
            }
            ("colors", Json::Object(entries)) => {
                file.entries.reserve(entries.len());
                for (key, value) in entries {
                    match value {
                        Json::String(text) => {
                            let color = required(color(&text), &key)?;
                            file.entries.push((key, color));
                        }
                        Json::Array(list) if key == "bubbleBackground_outgoing" => file.outgoing = colors(&list, &key)?,
                        _ => return Err(key),
                    }
                }
            }
            _ => return Err(key),
        }
    }
    file.name = required(name, "name")?;
    Ok(file)
}

impl PaletteFile {
    /// What Swift's `builtinPalette` asks of a file that ships with the app.
    pub fn check_builtin(&self, keys: &[&str]) -> Result<(), String> {
        if self.entries.len() != keys.len() || !self.entries.iter().zip(keys).all(|(entry, key)| entry.0 == *key) {
            return Err(format!("colors must list {} in this order", keys.join(", ")));
        }
        if self.outgoing.is_empty() {
            return Err("bubbleBackground_outgoing".to_owned());
        }
        required(self.wallpaper.as_ref(), "wallpaper").map(|_| ())
    }
}

fn required<T>(value: Option<T>, key: &str) -> Result<T, String> {
    value.ok_or_else(|| key.to_owned())
}

fn colors(list: &[Json], key: &str) -> Result<Vec<Color>, String> {
    list.iter().map(|value| required(value.string().and_then(color), key)).collect()
}

fn accent(value: Json) -> Result<Accent, String> {
    const KEY: &str = "accentList";
    let opaque = |color: Color| Color { alpha: 1.0, ..color };
    match value {
        Json::String(text) => Ok(Accent { accent: opaque(required(color(&text), KEY)?), messages: None }),
        Json::Object(members) => {
            let (mut accent, mut messages) = (None, None);
            for (key, value) in members {
                match (key.as_str(), value) {
                    ("accent", Json::String(text)) => accent = Some(required(color(&text), KEY)?),
                    ("messages", Json::Array(list)) => messages = Some(colors(&list, KEY)?),
                    _ => return Err(KEY.to_owned()),
                }
            }
            let accent = opaque(required(accent, KEY)?);
            Ok(Accent { accent, messages: messages.map(|list| list.into_iter().map(opaque).collect()) })
        }
        _ => Err(KEY.to_owned()),
    }
}
