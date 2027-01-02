use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use telegram_installed_fonts::{InstalledFonts, Preferences};

fn word(input: &mut &[u8]) -> Option<usize> {
    let (value, rest) = input.split_first_chunk::<4>()?;
    *input = rest;
    Some(u32::from_le_bytes(*value) as usize)
}

pub fn string<'a>(input: &mut &'a [u8]) -> Option<&'a str> {
    let length = word(input)?;
    let (part, rest) = input.split_at_checked(length)?;
    *input = rest;
    std::str::from_utf8(part).ok()
}

fn strings<'a>(input: &mut &'a [u8]) -> Option<Vec<&'a str>> {
    let count = word(input)?;
    if count > input.len() / 4 {
        return None;
    }
    (0..count).map(|_| string(input)).collect()
}

fn open(_: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_: &InstalledFonts| 0,
        || {
            let mut list = || {
                Some(
                    strings(&mut input)?
                        .into_iter()
                        .map(str::to_owned)
                        .collect(),
                )
            };
            let preferences = Preferences {
                directories: list()?,
                emoji: list()?,
                text: list()?,
                fallbacks: list()?,
                printed: list()?,
                monospaced: list()?,
            };
            input.is_empty().then(|| InstalledFonts::new(preferences))
        },
    )
}

fn text(fonts: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let fonts = find::<InstalledFonts>(fonts)?;
        let name = strings(&mut input)?;
        let text = fonts.text(name.first().copied(), std::str::from_utf8(input).ok()?)?;
        let mut answer = text.width.to_le_bytes().to_vec();
        for (name, glyphs) in text.runs {
            answer.extend((name.len() as u32).to_le_bytes());
            answer.extend(name.bytes());
            answer.extend((glyphs.len() as u32).to_le_bytes());
            answer.extend(glyphs.into_iter().flat_map(u16::to_le_bytes));
        }
        Some(answer)
    })
}

fn glyph_names(fonts: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let fonts = find::<InstalledFonts>(fonts)?;
        let names = fonts.glyph_names(strings(&mut input)?.first().copied())?;
        let mut answer = Vec::with_capacity(names.len() * 8);
        for index in 0..names.len() {
            let name = names.get(index)?;
            answer.extend((name.len() as u32).to_le_bytes());
            answer.extend(name.bytes());
        }
        Some(answer)
    })
}

loom_bridge::border! {
    answer telegram_installed_fonts_open = open;
    answer telegram_installed_fonts_text = text;
    answer telegram_installed_fonts_glyph_names = glyph_names;
}
