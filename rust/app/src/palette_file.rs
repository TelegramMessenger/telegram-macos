use loom_bridge::{LoomBridgeAnswer, border, bytes};
use std::str;
use telegram_palette_file::{
    Color, KEYS, Palette, PaletteFile, Shade, Sheet, Theme, Wallpaper, color, media, patched, read, read_text,
};

border! {
    answer telegram_palette_file_read = read_palette;
    answer telegram_palette_file_patched = read_patched;
}

border! {
    fill telegram_palette_file_color = read_color;
}

fn push_u32(out: &mut Vec<u8>, value: u32) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn push_str(out: &mut Vec<u8>, text: &str) -> Option<()> {
    push_u32(out, u32::try_from(text.len()).ok()?);
    out.extend_from_slice(text.as_bytes());
    Some(())
}

fn push_color(out: &mut Vec<u8>, value: Color) {
    out.extend_from_slice(&value.red.to_le_bytes());
    out.extend_from_slice(&value.green.to_le_bytes());
    out.extend_from_slice(&value.blue.to_le_bytes());
    out.extend_from_slice(&value.alpha.to_le_bytes());
}

fn theme_code(theme: Theme) -> u8 {
    match theme {
        Theme::Day => 0,
        Theme::DayClassic => 1,
        Theme::Dark => 2,
        Theme::NightAccent => 3,
        Theme::System => 4,
        Theme::Monochrome => 5,
        Theme::MonochromeDark => 6,
    }
}

pub fn read_palette(kind: u64, input: &[u8]) -> LoomBridgeAnswer {
    let file = match kind {
        0 => read(input),
        1 => str::from_utf8(input).map_err(|_| "text".to_owned()).and_then(read_text),
        _ => Err("kind".to_owned()),
    };
    bytes(|| file_bytes(file))
}

fn file_bytes(file: Result<PaletteFile, String>) -> Option<Vec<u8>> {
    match file {
        Ok(file) => {
            let mut out = Vec::with_capacity(128 + file.entries.len() * 56);
            out.push(0);
            push_str(&mut out, &file.name)?;
            out.push(theme_code(file.parent));
            out.push(u8::from(file.is_dark) | (u8::from(file.tinted) << 1));
            match file.wallpaper {
                None => out.push(0),
                Some(Wallpaper::None) => out.push(1),
                Some(Wallpaper::Builtin) => out.push(2),
                Some(Wallpaper::Url(url)) => {
                    out.push(3);
                    push_str(&mut out, &url)?;
                }
                Some(Wallpaper::Color(value)) => {
                    out.push(4);
                    push_color(&mut out, value);
                }
            }
            push_str(&mut out, &file.copyright)?;
            push_u32(&mut out, u32::try_from(file.accent_list.len()).ok()?);
            for item in &file.accent_list {
                push_color(&mut out, item.accent);
                match &item.messages {
                    None => out.push(0),
                    Some(list) => {
                        out.push(1);
                        push_u32(&mut out, u32::try_from(list.len()).ok()?);
                        for value in list {
                            push_color(&mut out, *value);
                        }
                    }
                }
            }
            push_u32(&mut out, u32::try_from(file.entries.len()).ok()?);
            for (key, value) in &file.entries {
                push_str(&mut out, key)?;
                push_color(&mut out, *value);
            }
            push_u32(&mut out, u32::try_from(file.outgoing.len()).ok()?);
            for value in &file.outgoing {
                push_color(&mut out, *value);
            }
            Some(out)
        }
        Err(message) => {
            let mut out = Vec::with_capacity(5 + message.len());
            out.push(1);
            push_str(&mut out, &message)?;
            Some(out)
        }
    }
}

pub fn read_color(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 32 {
        return false;
    }
    let Ok(text) = str::from_utf8(input) else {
        return false;
    };
    let Some(value) = color(text) else {
        return false;
    };
    output[0..8].copy_from_slice(&value.red.to_le_bytes());
    output[8..16].copy_from_slice(&value.green.to_le_bytes());
    output[16..24].copy_from_slice(&value.blue.to_le_bytes());
    output[24..32].copy_from_slice(&value.alpha.to_le_bytes());
    true
}

pub fn read_patched(rule: u64, input: &[u8]) -> LoomBridgeAnswer {
    let input = &mut Fields(input);
    bytes(|| match rule {
        0 => hex_patch(input),
        1..=3 => ruled(rule, input),
        4 => written(input),
        _ => None,
    })
}

struct Fields<'a>(&'a [u8]);

impl<'a> Fields<'a> {
    fn take(&mut self, count: usize) -> Option<&'a [u8]> {
        let (taken, rest) = self.0.split_at_checked(count)?;
        self.0 = rest;
        Some(taken)
    }

    fn byte(&mut self) -> Option<u8> {
        self.take(1).map(|byte| byte[0])
    }

    fn count(&mut self) -> Option<usize> {
        usize::try_from(u32::from_le_bytes(self.take(4)?.try_into().ok()?)).ok()
    }

    fn text(&mut self) -> Option<&'a str> {
        let count = self.count()?;
        str::from_utf8(self.take(count)?).ok()
    }

    fn shade(&mut self) -> Option<Shade> {
        let is_generic = match self.byte()? {
            0 => false,
            1 => true,
            _ => return None,
        };
        let (numbers, _) = self.take(32)?.as_chunks::<8>();
        let [red, green, blue, alpha] = <[_; 4]>::try_from(numbers).ok()?.map(f64::from_le_bytes);
        Some(Shade { color: Color { red, green, blue, alpha }, is_generic })
    }

    fn list<T>(&mut self, mut item: impl FnMut(&mut Self) -> Option<T>) -> Option<Vec<T>> {
        (0..self.count()?).map(|_| item(self)).collect()
    }

    fn end(&self) -> Option<()> {
        self.0.is_empty().then_some(())
    }
}

fn ruled(rule: u64, input: &mut Fields<'_>) -> Option<Vec<u8>> {
    let flags = input.byte()?;
    let given = input.list(Fields::shade)?;
    if let (3, &[fill, text, accent]) = (rule, &given[..]) {
        input.end()?;
        return recolored(media(fill, text, accent), &[fill]);
    }
    let mut before = [Shade::BLACK; KEYS];
    for shade in &mut before {
        *shade = input.shade()?;
    }
    input.end()?;
    let mut palette = Palette { colors: before, outgoing: Vec::new() };
    match (rule, &given[..]) {
        (1, _) => {
            palette.outgoing = given;
            palette.make_readable();
        }
        (2, [accent, messages @ ..]) => palette.take_accent(*accent, messages, flags & 1 != 0, flags & 2 != 0),
        _ => return None,
    }
    recolored(palette.changes(&before), &palette.outgoing)
}

const KEPT: u8 = u8::MAX;

fn recolored(changes: impl Iterator<Item = (usize, Shade)>, outgoing: &[Shade]) -> Option<Vec<u8>> {
    let (mut shades, mut taken) = (Vec::new(), [KEPT; KEYS]);
    for (key, shade) in changes {
        let at = shades.iter().position(|known| *known == shade).unwrap_or_else(|| {
            shades.push(shade);
            shades.len() - 1
        });
        taken[key] = u8::try_from(at).ok()?;
    }
    let mut out = Vec::with_capacity(12 + KEYS + (shades.len() + outgoing.len()) * 33);
    push_shades(&mut out, &shades)?;
    push_u32(&mut out, u32::try_from(KEYS).ok()?);
    out.extend(taken);
    push_shades(&mut out, outgoing)?;
    Some(out)
}

fn push_shades(out: &mut Vec<u8>, shades: &[Shade]) -> Option<()> {
    push_u32(out, u32::try_from(shades.len()).ok()?);
    for shade in shades {
        out.push(u8::from(shade.is_generic));
        push_color(out, shade.color);
    }
    Some(())
}

fn written(input: &mut Fields<'_>) -> Option<Vec<u8>> {
    let flags = input.byte()?;
    let sheet = Sheet {
        is_dark: flags & 1 != 0,
        tinted: flags & 2 != 0,
        name: input.text()?,
        parent: input.text()?,
        copyright: input.text()?,
        wallpaper: input.text()?,
        colors: input.list(|input| Some((input.text()?, input.shade()?)))?,
        outgoing: input.list(Fields::shade)?,
    };
    input.end()?;
    Some(sheet.text().into_bytes())
}

fn hex_patch(input: &mut Fields<'_>) -> Option<Vec<u8>> {
    let pairs = input.list(|input| Some((input.text()?, input.text()?)))?;
    input.end()?;
    let parsed = patched(&pairs);
    let mut out = Vec::with_capacity(4 + parsed.len() * 48);
    push_u32(&mut out, u32::try_from(parsed.len()).ok()?);
    for (key, value) in parsed {
        push_str(&mut out, key)?;
        push_color(&mut out, value);
    }
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::find;

    fn answer_id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        if answer.state != 0 {
            return None;
        }
        text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()
    }

    #[test]
    fn palette_file_border_reads_colors_and_errors() {
        let mut color_out = [0u8; 32];
        assert!(read_color(0, b"#3366cc:0.5", &mut color_out));
        assert_eq!(f64::from_le_bytes(color_out[24..32].try_into().unwrap()), 0.5);
        assert!(!read_color(0, b"red", &mut color_out));

        let id = answer_id(read_palette(0, br##"{"name":"Test","colors":{"text":"#112233"}}"##)).unwrap();
        let data = find::<Vec<u8>>(id).unwrap();
        assert_eq!(data[0], 0);

        let err_id = answer_id(read_palette(0, b"{}")).unwrap();
        let err = find::<Vec<u8>>(err_id).unwrap();
        assert_eq!(err[0], 1);
    }

    fn palette(given: usize, colors: usize) -> Vec<u8> {
        let shade = Shade { color: Color { red: 0.1, green: 0.2, blue: 0.3, alpha: 0.5 }, is_generic: false };
        let mut input = vec![0];
        push_shades(&mut input, &vec![shade; given]).unwrap();
        let mut list = Vec::new();
        push_shades(&mut list, &vec![shade; colors]).unwrap();
        input.extend(&list[4..]);
        input
    }

    fn sheet() -> Vec<u8> {
        let mut input = vec![1];
        for text in ["a", "day", "Me", "none"] {
            push_str(&mut input, text).unwrap();
        }
        push_u32(&mut input, 1);
        push_str(&mut input, "link").unwrap();
        input.extend(&palette(0, 1)[5..]);
        push_shades(&mut input, &[Shade::WHITE]).unwrap();
        input
    }

    fn answer(rule: u64, input: &[u8]) -> Option<Vec<u8>> {
        answer_id(read_patched(rule, input)).map(|id| find::<Vec<u8>>(id).unwrap().to_vec())
    }

    #[test]
    fn a_rule_answers_with_the_new_colors_and_who_takes_them() {
        for (rule, input, outgoing) in [(1, palette(2, KEYS), 2), (2, palette(1, KEYS), 1), (3, palette(3, 0), 1)] {
            let answer = answer(rule, &input).unwrap();
            let mut fields = Fields(&answer);
            let new = fields.list(Fields::shade).unwrap();
            let count = fields.count().unwrap();
            let taken = fields.take(count).unwrap();
            assert_eq!(count, KEYS);
            assert!(taken.contains(&KEPT) && taken.contains(&0));
            assert!(taken.iter().all(|&at| at == KEPT || usize::from(at) < new.len()));
            assert_eq!(fields.list(Fields::shade).unwrap().len(), outgoing);
            assert_eq!(fields.end(), Some(()));
        }
        let [plain, classic, tinted] = [0, 1, 2].map(|flags| {
            let mut input = palette(1, KEYS);
            input[0] = flags;
            answer(2, &input).unwrap()
        });
        let keys =
            |answer: &[u8]| answer[answer.len() - 37 - KEYS..].iter().take(KEYS).filter(|&&at| at != KEPT).count();
        assert!(classic != plain && keys(&classic) == keys(&plain) && keys(&tinted) > keys(&plain));
        let text = String::from_utf8(answer(4, &sheet()).unwrap()).unwrap();
        assert!(text.starts_with("isDark = 1\ntinted = 0\nname = a\n") && text.contains("\nlink = #1a334d:0.50\n"));
    }

    #[test]
    fn refuses_an_unknown_rule_and_a_broken_input() {
        assert_eq!(answer(5, &palette(1, KEYS)), None);
        for (rule, input) in [(1, palette(1, KEYS)), (2, palette(1, KEYS)), (3, palette(3, 0)), (4, sheet())] {
            assert!((0..input.len()).all(|end| answer(rule, &input[..end]).is_none()), "{rule}");
            assert_eq!(answer(rule, &[&input[..], &[0]].concat()), None);
        }
        for (rule, given) in [(2, 0), (3, 2), (3, 4)] {
            assert_eq!(answer(rule, &palette(given, KEYS)), None);
        }
        let mut space = palette(1, KEYS);
        space[5] = 2;
        assert_eq!(answer(1, &space), None);
    }

    #[test]
    fn reads_a_palette_text_and_refuses_an_unknown_kind() {
        for (kind, input, state) in [
            (1, &b"name = a\nlink = #112233"[..], 0),
            (1, b"link = #112233", 1),
            (1, b"name = \xff", 1),
            (1, b"", 1),
            (2, br#"{"name":"a"}"#, 1),
        ] {
            let id = answer_id(read_palette(kind, input)).unwrap();
            assert_eq!(find::<Vec<u8>>(id).unwrap()[0], state, "{input:?}");
        }
    }

    #[test]
    fn refuses_patched_count_exceeding_remaining_input_without_reserving() {
        let input = u32::MAX.to_le_bytes();
        assert_ne!(read_patched(0, &input).state, 0);
    }
}
