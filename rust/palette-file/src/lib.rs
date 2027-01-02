#![forbid(unsafe_code)]

mod color;
mod double;
mod json;
mod rules;
mod shade;
mod text;

pub use color::{Color, color, patched};
use json::Reader;
pub use rules::{KEYS, Key, Palette, media};
pub use shade::Shade;
pub use text::{Sheet, read_text};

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
    let mut reader = Reader::new(data);
    reader.skip_space();
    if reader.peek() != Some(b'{') {
        reader.skip_value(0)?;
        reader.finish()?;
        return Err("json".to_owned());
    }
    reader.advance();
    let mut name = None;
    let mut first_error = None;
    let mut file = PaletteFile::new();
    let mut first = true;
    while reader.next(b'}', first)? {
        first = false;
        reader.skip_space();
        let key = reader.string()?;
        reader.skip_space();
        reader.expect(b':')?;
        if first_error.is_some() {
            reader.skip_value(1)?;
            continue;
        }
        reader.skip_space();
        match key.as_ref() {
            "name" if reader.peek() == Some(b'"') => name = Some(reader.string()?.into_owned()),
            "parent" if reader.peek() == Some(b'"') => {
                let text = reader.string()?;
                file.parent = Theme::named(&text).unwrap_or(Theme::DayClassic);
            }
            "isDark" if reader.consume(b"true") => file.is_dark = true,
            "isDark" if reader.consume(b"false") => file.is_dark = false,
            "tinted" if reader.consume(b"true") => file.tinted = true,
            "tinted" if reader.consume(b"false") => file.tinted = false,
            "wallpaper" if reader.peek() == Some(b'"') => {
                let text = reader.string()?;
                match Wallpaper::read(&text) {
                    Some(wallpaper) => file.wallpaper = Some(wallpaper),
                    None => first_error = Some("wallpaper".to_owned()),
                }
            }
            "copyright" if reader.peek() == Some(b'"') => file.copyright = reader.string()?.into_owned(),
            "accentList" if reader.peek() == Some(b'[') => {
                file.accent_list.clear();
                if !read_accents(&mut reader, &mut file.accent_list)? {
                    first_error = Some("accentList".to_owned());
                }
            }
            "colors" if reader.peek() == Some(b'{') => {
                if let Some(bad) = read_colors(&mut reader, &mut file.entries, &mut file.outgoing)? {
                    first_error = Some(bad);
                }
            }
            _ => {
                first_error = Some(key.into_owned());
                reader.skip_value(1)?;
            }
        }
    }
    reader.finish()?;
    if let Some(error) = first_error {
        return Err(error);
    }
    file.name = required(name, "name")?;
    Ok(file)
}

impl PaletteFile {
    fn new() -> PaletteFile {
        PaletteFile {
            name: String::new(),
            parent: Theme::DayClassic,
            is_dark: false,
            tinted: false,
            wallpaper: None,
            copyright: "Telegram".to_owned(),
            accent_list: Vec::new(),
            entries: Vec::new(),
            outgoing: Vec::new(),
        }
    }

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

fn read_colors(
    reader: &mut Reader<'_>,
    entries: &mut Vec<(String, Color)>,
    outgoing: &mut Vec<Color>,
) -> Result<Option<String>, String> {
    reader.advance();
    let mut bad = None;
    let mut first = true;
    while reader.next(b'}', first)? {
        first = false;
        reader.skip_space();
        let key = reader.string()?;
        reader.skip_space();
        reader.expect(b':')?;
        if bad.is_some() {
            reader.skip_value(2)?;
            continue;
        }
        reader.skip_space();
        if reader.peek() == Some(b'"') {
            let text = reader.string()?;
            match color(&text) {
                Some(color) => entries.push((key.into_owned(), color)),
                None => bad = Some(key.into_owned()),
            }
        } else if reader.peek() == Some(b'[') && key == "bubbleBackground_outgoing" {
            outgoing.clear();
            if !read_color_list(reader, 2, outgoing)? {
                bad = Some(key.into_owned());
            }
        } else {
            bad = Some(key.into_owned());
            reader.skip_value(2)?;
        }
    }
    Ok(bad)
}

fn read_color_list(reader: &mut Reader<'_>, depth: usize, out: &mut Vec<Color>) -> Result<bool, String> {
    reader.advance();
    let mut ok = true;
    let mut first = true;
    while reader.next(b']', first)? {
        first = false;
        if !ok {
            reader.skip_value(depth + 1)?;
            continue;
        }
        reader.skip_space();
        if reader.peek() == Some(b'"') {
            let text = reader.string()?;
            match color(&text) {
                Some(color) => out.push(color),
                None => ok = false,
            }
        } else {
            ok = false;
            reader.skip_value(depth + 1)?;
        }
    }
    Ok(ok)
}

fn read_accents(reader: &mut Reader<'_>, out: &mut Vec<Accent>) -> Result<bool, String> {
    let opaque = |color: Color| Color { alpha: 1.0, ..color };
    reader.advance();
    let mut ok = true;
    let mut first = true;
    while reader.next(b']', first)? {
        first = false;
        if !ok {
            reader.skip_value(2)?;
            continue;
        }
        reader.skip_space();
        match reader.peek() {
            Some(b'"') => {
                let text = reader.string()?;
                match color(&text) {
                    Some(color) => out.push(Accent { accent: opaque(color), messages: None }),
                    None => ok = false,
                }
            }
            Some(b'{') => {
                reader.advance();
                let (mut accent, mut messages) = (None, None);
                let mut inner_first = true;
                while reader.next(b'}', inner_first)? {
                    inner_first = false;
                    reader.skip_space();
                    let key = reader.string()?;
                    reader.skip_space();
                    reader.expect(b':')?;
                    if !ok {
                        reader.skip_value(3)?;
                        continue;
                    }
                    reader.skip_space();
                    match key.as_ref() {
                        "accent" if reader.peek() == Some(b'"') => {
                            let text = reader.string()?;
                            match color(&text) {
                                Some(color) => accent = Some(color),
                                None => ok = false,
                            }
                        }
                        "messages" if reader.peek() == Some(b'[') => {
                            let mut list = Vec::new();
                            if read_color_list(reader, 3, &mut list)? {
                                messages = Some(list);
                            } else {
                                ok = false;
                            }
                        }
                        _ => {
                            ok = false;
                            reader.skip_value(3)?;
                        }
                    }
                }
                if ok {
                    match accent {
                        Some(color) => out.push(Accent {
                            accent: opaque(color),
                            messages: messages.map(|list| list.into_iter().map(opaque).collect()),
                        }),
                        None => ok = false,
                    }
                }
            }
            _ => {
                ok = false;
                reader.skip_value(2)?;
            }
        }
    }
    Ok(ok)
}
