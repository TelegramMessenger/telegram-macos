use crate::installed_fonts::string;
use loom_bridge::{LoomBridgeAnswer, bytes, find};
use std::borrow::Cow;
use std::cell::OnceCell;
use telegram_installed_fonts::{InstalledFonts, OpenFont, Style as FontStyle};
use telegram_pdf_writer::{Alignment, Host, Layout, Run, Style, document, needs_shaping};

loom_bridge::border! {
    answer telegram_pdf_write = write;
}

fn write(fonts: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| match fonts {
        0 => needs_shaping(std::str::from_utf8(input).ok()?).then(Vec::new),
        _ => written(&*find::<InstalledFonts>(fonts)?, input),
    })
}

fn written(installed: &InstalledFonts, mut input: &[u8]) -> Option<Vec<u8>> {
    let [width, height, margin] = numbers(&mut input)?;
    let (maximum_pages, maximum_bytes, length) = (size(&mut input)?, size(&mut input)?, size(&mut input)?);
    let layout = Layout { width, height, margin, maximum_pages, maximum_bytes };
    let text = std::str::from_utf8(take(&mut input, length)?).ok()?;
    let units = text.encode_utf16().count();
    let mut runs: Vec<Run> = Vec::new();
    while runs.last().map_or(0, |run| run.end) < units {
        let next = run(&mut input)?;
        if next.style.font > runs.len() || runs.last().is_some_and(|last| last.end >= next.end) {
            return None;
        }
        runs.push(next);
    }
    let count = runs.iter().map(|run| run.style.font + 1).max().unwrap_or(0);
    let wanted = (0..count).map(|_| wanted(&mut input)).collect::<Option<Vec<_>>>()?;
    for run in &mut runs {
        run.style.is_bold = wanted[run.style.font].style.bold;
    }
    if !input.is_empty() {
        return None;
    }
    let opened: Vec<_> = if units > 0 { (0..installed.len()).map(|_| OnceCell::new()).collect() } else { Vec::new() };
    document(text, &runs, &layout, &mut Fonts { installed, wanted, opened: &opened })
}

fn take<'a>(input: &mut &'a [u8], count: usize) -> Option<&'a [u8]> {
    let (head, rest) = input.split_at_checked(count)?;
    *input = rest;
    Some(head)
}

fn numbers<const N: usize>(input: &mut &[u8]) -> Option<[f64; N]> {
    let (words, _) = take(input, N * 8)?.as_chunks::<8>();
    Some(std::array::from_fn(|index| f64::from_le_bytes(words[index])))
}

fn size(input: &mut &[u8]) -> Option<usize> {
    let word = i64::from_le_bytes(take(input, 8)?.try_into().ok()?);
    usize::try_from(word).ok()
}

fn word(input: &mut &[u8]) -> Option<u32> {
    Some(u32::from_le_bytes(take(input, 4)?.try_into().ok()?))
}

fn run(input: &mut &[u8]) -> Option<Run> {
    let (end, font, flags) = (word(input)? as usize, word(input)? as usize, word(input)?);
    let [size, rise, kern] = numbers(input)?;
    let (color, background) = (numbers(input)?, numbers(input)?);
    let style = Style {
        font,
        size,
        is_italic: flags & 1 != 0,
        color,
        background: (flags & 2 != 0).then_some(background),
        is_underlined: flags & 4 != 0,
        is_struck: flags & 8 != 0,
        rise,
        kern,
        is_bold: false,
        alignment: match flags >> 4 {
            0 => Alignment::Leading,
            1 => Alignment::Center,
            2 => Alignment::Trailing,
            _ => return None,
        },
    };
    Some(Run { end, style })
}

struct Wanted<'a> {
    name: Option<&'a str>,
    is_monospaced: bool,
    style: FontStyle,
}

fn wanted<'a>(input: &mut &'a [u8]) -> Option<Wanted<'a>> {
    let flags = word(input)?;
    let name = string(input)?;
    (flags < 16).then_some(Wanted {
        name: (flags & 8 != 0).then_some(name),
        is_monospaced: flags & 4 != 0,
        style: FontStyle { bold: flags & 1 != 0, italic: flags & 2 != 0 },
    })
}

type Opened = OnceCell<Option<(OpenFont, Vec<u8>)>>;

struct Fonts<'a> {
    installed: &'a InstalledFonts,
    wanted: Vec<Wanted<'a>>,
    opened: &'a [Opened],
}

impl<'a> Fonts<'a> {
    fn opened(&self, file: usize) -> Option<&'a (OpenFont, Vec<u8>)> {
        let open = || {
            let font = self.installed.open(file)?;
            let tables = font.tables();
            Some((font, tables))
        };
        self.opened.get(file)?.get_or_init(open).as_ref()
    }
}

impl<'a> Host<'a> for Fonts<'a> {
    fn font_file(&mut self, font: usize) -> Option<usize> {
        let &Wanted { name, is_monospaced, style } = self.wanted.get(font)?;
        self.installed.file(name, is_monospaced, style)
    }

    fn plain_font_file(&mut self, font: usize) -> Option<usize> {
        self.installed.file(None, self.wanted.get(font)?.is_monospaced, FontStyle::default())
    }

    fn font_file_containing(&mut self, character: char, font: usize) -> Option<usize> {
        let wanted = self.wanted.get(font)?;
        self.installed.covering(character, wanted.is_monospaced, wanted.style)
    }

    fn open(&mut self, file: usize) -> Option<&'a [u8]> {
        self.opened(file).map(|(_, tables)| &tables[..])
    }

    fn outline(&mut self, file: usize, start: usize, count: usize) -> Option<Cow<'a, [u8]>> {
        self.opened(file)?.0.outline(start, count).map(Cow::Owned)
    }

    fn compressed(&mut self, bytes: &[u8]) -> Option<Vec<u8>> {
        telegram_png_writer::compress(bytes, false, false)
    }
}

#[cfg(test)]
#[path = "../../pdf-writer/tests/cases/font.rs"]
mod font;

#[cfg(test)]
mod tests {
    use super::{font::TestFont, *};
    use std::path::PathBuf;
    use telegram_installed_fonts::Preferences;

    struct Folder(PathBuf);

    impl Folder {
        fn new(name: &str, fonts: &[Vec<u8>]) -> Self {
            let root = std::env::temp_dir().join(format!("pdf-writer-{name}-{}", std::process::id()));
            std::fs::create_dir_all(&root).unwrap();
            for (index, font) in fonts.iter().enumerate() {
                std::fs::write(root.join(format!("{index}.ttf")), font).unwrap();
            }
            Self(root)
        }

        fn fonts(&self) -> InstalledFonts {
            InstalledFonts::new(Preferences {
                directories: vec![self.0.to_str().unwrap().to_owned()],
                printed: vec!["Test".to_owned()],
                monospaced: vec!["Mono".to_owned()],
                ..Preferences::default()
            })
        }
    }

    impl Drop for Folder {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }

    fn input(text: &str, fonts: &[u32], wanted: &[(u32, &str)]) -> Vec<u8> {
        let mut input: Vec<u8> = [612.0f64, 792.0, 36.0].into_iter().flat_map(f64::to_le_bytes).collect();
        input.extend([9, 1 << 24, text.len() as i64].into_iter().flat_map(i64::to_le_bytes));
        input.extend_from_slice(text.as_bytes());
        for (index, &font) in fonts.iter().enumerate() {
            let end = if index + 1 == fonts.len() { text.encode_utf16().count() } else { index + 1 };
            input.extend([end as u32, font, 0].into_iter().flat_map(u32::to_le_bytes));
            input.extend([12.0f64, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0].into_iter().flat_map(f64::to_le_bytes));
        }
        for (flags, name) in wanted {
            input.extend([*flags, name.len() as u32].into_iter().flat_map(u32::to_le_bytes));
            input.extend_from_slice(name.as_bytes());
        }
        input
    }

    struct Whole<'a>(Vec<&'a [u8]>);

    impl<'a> Host<'a> for Whole<'a> {
        fn font_file(&mut self, font: usize) -> Option<usize> {
            Some(font)
        }

        fn plain_font_file(&mut self, _: usize) -> Option<usize> {
            None
        }

        fn font_file_containing(&mut self, character: char, _: usize) -> Option<usize> {
            Some(if character == '漢' { 3 } else { 0 })
        }

        fn open(&mut self, file: usize) -> Option<&'a [u8]> {
            self.0.get(file).copied()
        }

        fn compressed(&mut self, bytes: &[u8]) -> Option<Vec<u8>> {
            telegram_png_writer::compress(bytes, false, false)
        }
    }

    #[test]
    fn the_file_has_the_fonts_that_the_text_asks_for() {
        let fonts = [("Test", "", "abcd"), ("Test", "Bold", "ab"), ("Mono", "", "ab"), ("Other", "Italic", "漢語")]
            .map(|(name, style, characters)| {
                TestFont { name, style, is_composite: true, ..TestFont::new(characters) }.bytes()
            });
        let folder = Folder::new("fonts", &fonts);
        let installed = folder.fonts();
        let cases =
            [("abc", [0, 1, 0]), ("bad", [0, 1, 2]), ("漢b漢", [0, 1, 2]), ("a漢b", [0, 1, 0]), ("dddd", [0, 0, 0])];
        for (text, used) in cases {
            let wanted = [(0, ""), (9, "Nobody"), (4, "")];
            let input = input(text, &used, &wanted[..=used.into_iter().max().unwrap() as usize]);
            let style = |font| Style { font, size: 12.0, is_bold: font == 1, ..Style::default() };
            let ends = [1, 2, text.encode_utf16().count()];
            let runs = [0, 1, 2].map(|index| Run { end: ends[index], style: style(used[index] as usize) });
            let layout = Layout { width: 612.0, height: 792.0, margin: 36.0, maximum_pages: 9, maximum_bytes: 1 << 24 };
            let file = written(&installed, &input).expect("a file");
            assert!(file.starts_with(b"%PDF-1.7\n") && file.ends_with(b"%%EOF\n"));
            assert_eq!(Some(file), document(text, &runs, &layout, &mut Whole(fonts.iter().map(|font| &font[..]).collect())));
            for end in 0..input.len() {
                assert!(written(&installed, &input[..end]).is_none(), "{end}");
            }
            assert!(written(&installed, &[&input[..], &[0]].concat()).is_none());
        }
    }

    #[test]
    fn a_damaged_font_gives_no_file() {
        let font = TestFont { is_composite: true, ..TestFont::new("ab") }.bytes();
        let input = input("b", &[0], &[(0, "")]);
        let file = |font: &[u8]| written(&Folder::new("damaged", &[font.to_vec()]).fonts(), &input);
        assert!(file(&font).is_some());
        for damaged in [&font[..font.len() / 2], &font[..12], &[0; 64], &[]] {
            assert!(file(damaged).is_none());
        }
        assert!(file(&TestFont { embedding: 2, ..TestFont::new("ab") }.bytes()).is_none());
        for place in 0..font.len() {
            let mut font = font.clone();
            font[place] = 0xFF;
            file(&font);
        }
    }

    #[test]
    fn a_missing_letter_comes_from_another_font() {
        let fonts = [("Test", "a"), ("Other", "я")]
            .map(|(name, characters)| TestFont { name, ..TestFont::new(characters) }.bytes());
        let file = written(&Folder::new("letter", &fonts).fonts(), &input("aя", &[0], &[(0, "")])).unwrap();
        let (mut rest, mut text) = (&file[..], String::new());
        let after = |bytes: &[u8], mark: &[u8]| bytes.windows(mark.len()).position(|part| part == mark);
        while let Some(start) = after(rest, b"stream\n") {
            rest = &rest[start + 7..];
            let end = after(rest, b"\nendstream").unwrap();
            let stream = crate::inflate::decompress_vec(2 | 1 << 28, &rest[..end]).unwrap();
            text += &String::from_utf8_lossy(&stream);
            rest = &rest[end + 10..];
        }
        for part in ["/F1 12 Tf", "/F2 12 Tf", "<0001> <044F>"] {
            assert!(text.contains(part), "{part}");
        }
    }

    #[test]
    fn damaged_tables_never_crash() {
        let whole = TestFont { style: "Book", is_composite: true, ..TestFont::new("abя") }.bytes();
        let input = input("abяab", &[0], &[(0, "")]);
        let survives = |font: &[u8]| drop(written(&Folder::new("tables", &[font.to_vec()]).fonts(), &input));
        let changed = |at: usize, bytes: &[u8]| {
            let mut font = whole.clone();
            font[at..at + bytes.len()].copy_from_slice(bytes);
            survives(&font);
        };
        for record in (12..12 + 16 * usize::from(whole[5])).step_by(16) {
            let start = u32::from_be_bytes(whole[record + 8..record + 12].try_into().unwrap()) as usize;
            survives(&whole[..start]);
            survives(&whole[..=start]);
            changed(record + 8, &[0xFF, 0xFF, 0xFF, 0]);
            changed(record + 12, &[0xFF; 4]);
            changed(record + 12, &[0; 4]);
            if whole[record..].starts_with(b"maxp") {
                changed(start + 4, &[0xFF; 2]);
            }
        }
        let mut state = 7u64;
        let mut random = |limit: usize| {
            state = state.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
            (state >> 33) as usize % limit
        };
        for _ in 0..250 {
            let mut font = whole.clone();
            if random(8) == 0 {
                font.truncate(font.len() - random(font.len()));
            }
            for _ in 0..=random(6) {
                let place = random(font.len());
                font[place] = if random(2) == 0 { random(256) as u8 } else { 0xFF };
            }
            survives(&font);
        }
    }

    #[test]
    fn a_font_that_may_not_be_used_gives_way_to_the_plain_one() {
        let fonts = ["Own", "Test"].map(|name| TestFont { name, embedding: 2, ..TestFont::new("a") }.bytes());
        let plain = TestFont::new("a").bytes();
        let input = input("a", &[0], &[(8, "Own")]);
        assert!(written(&Folder::new("refused", &fonts).fonts(), &input).is_none());
        assert!(written(&Folder::new("given", &[fonts[0].clone(), plain]).fonts(), &input).is_some());
    }

    #[test]
    fn numbers_from_the_caller_are_never_trusted() {
        let folder = Folder::new("numbers", &[TestFont::new("ab").bytes()]);
        let fonts = folder.fonts();
        let start = input("a", &[0], &[(0, "")]);
        assert!(written(&fonts, &start).is_some());
        assert!(written(&fonts, &input("a", &[1], &[(0, ""), (0, "")])).is_none());
        assert!(written(&fonts, &input("ab", &[u32::MAX], &[(0, "")])).is_none());
        assert!(written(&fonts, &input("a", &[0], &[(16, "")])).is_none());
        for (place, count) in [(24, 8), (32, 8), (40, 8), (start.len() - 88, 4), (start.len() - 4, 4)] {
            let mut input = start.clone();
            input[place..place + count].fill(0xFF);
            assert!(written(&fonts, &input).is_none(), "{place}");
        }
    }

    #[test]
    fn an_empty_text_and_the_question_of_shaping_need_no_font() {
        let fonts = InstalledFonts::new(Preferences::default());
        assert!(written(&fonts, &input("", &[], &[])).is_some());
        assert!(written(&fonts, &input("ש", &[0], &[(0, "")])).is_none());
        for (text, state) in [("ש", 0), ("a", 1), ("", 1)] {
            assert_eq!(write(0, text.as_bytes()).state, state, "{text}");
        }
        assert_eq!(write(0, &[0xFF]).state, 1);
        assert_eq!(write(u64::MAX, &input("", &[], &[])).state, 1);
    }
}
