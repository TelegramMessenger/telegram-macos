mod font;

pub use font::TestFont;
use telegram_characters::composed;
use telegram_pdf_writer::{Alignment, FontFile, Host, Layout, Run, Style, document};

pub const LAYOUT: Layout =
    Layout { width: 612.0, height: 792.0, margin: 36.0, maximum_pages: 1024, maximum_bytes: 32 << 20 };

#[derive(Clone)]
pub struct Case {
    pub layout: Layout,
    pub others: usize,
    pub is_slanted: bool,
    pub fonts: Vec<usize>,
    pub bytes: Vec<u8>,
    pub runs: Vec<Run>,
}

struct Files<'a> {
    fonts: Vec<&'a [u8]>,
    others: usize,
    is_slanted: bool,
}

impl<'a> Host<'a> for Files<'a> {
    fn font_file(&mut self, font: usize) -> Option<usize> {
        (font / 8).checked_sub(1)
    }

    fn plain_font_file(&mut self, font: usize) -> Option<usize> {
        Some(usize::from(font & 4 != 0))
    }

    fn font_file_containing(&mut self, character: char, _: usize) -> Option<usize> {
        let value = character as usize;
        (self.others > 0 && value % 7 != 6).then(|| value % 3 % self.others)
    }

    fn open(&mut self, file: usize) -> Option<FontFile<'a>> {
        self.fonts.get(file).map(|&bytes| FontFile { bytes, face: 0, is_slanted: self.is_slanted })
    }

    fn composed(&mut self, letter: &str) -> String {
        composed(letter).into_owned()
    }
}

impl Case {
    pub fn new(text: &str, fonts: &[TestFont]) -> Self {
        let fonts: Vec<Vec<u8>> = fonts.iter().map(TestFont::bytes).collect();
        Self {
            layout: LAYOUT,
            others: 0,
            is_slanted: false,
            bytes: [fonts.concat(), text.as_bytes().to_vec()].concat(),
            fonts: fonts.iter().map(Vec::len).collect(),
            runs: vec![Run { end: text.encode_utf16().count(), style: Style { font: 8, ..Style::default() } }],
        }
    }

    pub fn document(&self) -> Option<Vec<u8>> {
        let (mut rest, mut fonts) = (&self.bytes[..], Vec::new());
        for &size in &self.fonts {
            let (font, next) = rest.split_at(size.min(rest.len()));
            fonts.push(font);
            rest = next;
        }
        let text = String::from_utf8_lossy(rest);
        let mut runs = self.runs.clone();
        if let Some(last) = runs.last_mut() {
            last.end = usize::MAX;
        }
        document(&text, &runs, &self.layout, &mut Files { fonts, others: self.others, is_slanted: self.is_slanted })
    }
}

pub const ALIGNMENTS: [Alignment; 3] = [Alignment::Leading, Alignment::Center, Alignment::Trailing];
