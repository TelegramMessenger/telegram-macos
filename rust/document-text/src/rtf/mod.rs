use crate::{CodePage, Refused, address::is_safe, scan};
use std::collections::HashMap;
use telegram_characters::is_same;
mod flat;
pub use flat::read_rtfd;

pub struct RichText {
    pub text: String,
    pub runs: Vec<Run>,
    pub links: Vec<String>,
    pub font_names: Vec<String>,
}

pub struct Run {
    pub location: u32,
    pub length: u32,
    pub font: Option<usize>,
    pub size: Option<f64>,
    pub bold: bool,
    pub italic: bool,
    pub monospaced: bool,
    pub underline: Option<u16>,
    pub strikethrough: Option<u16>,
    pub foreground: Option<[f64; 4]>,
    pub background: Option<[f64; 4]>,
    pub link: Option<usize>,
    pub alignment: Option<u8>,
}

#[derive(Default, Clone, Copy, PartialEq)]
enum Destination {
    #[default]
    Text,
    Skip,
    Fonts,
    Colors,
    Exact,
    Instruction,
    ListMarker,
    Shape,
}

#[derive(Clone, Copy, PartialEq)]
struct Style {
    font: i32,
    size: i32,
    bold: bool,
    italic: bool,
    underline: u16,
    strike: u16,
    foreground: i32,
    background: i32,
    link: Option<usize>,
}

impl Default for Style {
    fn default() -> Self {
        Self {
            font: UNSET_FONT,
            size: 24,
            bold: false,
            italic: false,
            underline: 0,
            strike: 0,
            foreground: 0,
            background: 0,
            link: None,
        }
    }
}

#[derive(Default, Clone, Copy)]
struct State {
    style: Style,
    alignment: Option<u8>,
    dest: Destination,
    fallback: u8,
    field: Option<usize>,
    owns: bool,
    picture: bool,
    hidden: bool,
    deleted: bool,
    alternative: bool,
}

impl State {
    fn unseen(&self) -> bool {
        self.hidden || self.deleted
    }
}

#[derive(Default)]
struct Font {
    name: Option<usize>,
    page: Option<CodePage>,
    fixed: bool,
    variable: bool,
    bold: bool,
    italic: bool,
    symbol: bool,
    wingdings: bool,
}

struct Piece {
    start: usize,
    style: Style,
    alignment: Option<u8>,
}

struct Reader<'a, F> {
    extra_work: usize,
    rest: &'a [u8],
    sanitized: bool,
    ask: F,
    state: State,
    stack: Vec<State>,
    text: String,
    units: usize,
    high: Option<u16>,
    pieces: Vec<Piece>,
    paragraph: usize,
    cell_end: Option<usize>,
    starts_run: bool,
    fonts: HashMap<i32, Font>,
    font: Option<(i32, Font)>,
    font_name: Vec<u16>,
    names: Vec<String>,
    default_font: i32,
    colors: Vec<Option<[f64; 4]>>,
    exact: Vec<Option<[f64; 4]>>,
    color: Option<[f64; 4]>,
    components: Option<usize>,
    fallback_alpha: Option<usize>,
    exact_color: [f64; 4],
    links: Vec<String>,
    link_bytes: usize,
    instruction: Vec<u16>,
    instruction_unseen: bool,
    stand_in: Option<(usize, usize, String)>,
    page: CodePage,
    pending: Vec<u8>,
    decoded: Vec<u8>,
    pair: bool,
    skip: u8,
    optional: bool,
}

const MOST_RUNS: usize = 16384;
const MOST_LETTERS: usize = 256;
const MOST_GROUPS: usize = 256;
const UNSET_FONT: i32 = -1;
const OPAQUE: [f64; 4] = [0., 0., 0., 1.];

pub fn read(data: &[u8], sanitized: bool, ask: impl FnMut(&[u8]) -> bool) -> Option<RichText> {
    read_with_work(data, sanitized, ask, &mut 0)
}

pub fn read_with_work(data: &[u8], sanitized: bool, ask: impl FnMut(&[u8]) -> bool, work: &mut usize) -> Option<RichText> {
    if !data.starts_with(br"{\rtf") || data.len() > if sanitized { 2_097_152 } else { 64 << 20 } {
        return None;
    }
    let mut reader = Reader {
        extra_work: 0,
        rest: &data[1..],
        sanitized,
        ask,
        state: State { fallback: 1, ..State::default() },
        stack: Vec::new(),
        text: String::with_capacity(data.len().min(4096)),
        units: 0,
        high: None,
        pieces: Vec::new(),
        paragraph: 0,
        cell_end: None,
        starts_run: true,
        fonts: HashMap::new(),
        font: None,
        font_name: Vec::new(),
        names: Vec::new(),
        default_font: 0,
        colors: Vec::new(),
        exact: Vec::new(),
        color: None,
        components: None,
        fallback_alpha: None,
        exact_color: OPAQUE,
        links: Vec::new(),
        link_bytes: 0,
        instruction: Vec::new(),
        instruction_unseen: false,
        stand_in: None,
        page: CodePage::new(1252),
        pending: Vec::new(),
        decoded: Vec::new(),
        pair: false,
        skip: 0,
        optional: false,
    };
    let result = reader.parse();
    *work = data.len() - reader.rest.len() + reader.extra_work;
    result.ok()?;
    Some(reader.output())
}

impl<F: FnMut(&[u8]) -> bool> Reader<'_, F> {
    fn parse(&mut self) -> Result<(), Refused> {
        while let Some((&b, rest)) = self.rest.split_first() {
            self.rest = rest;
            match b {
                b'{' | b'}' => {
                    if b == b'}' && self.stack.is_empty() {
                        break;
                    }
                    self.flush()?;
                    self.skip = 0;
                    self.optional = false;
                    if b == b'{' {
                        if self.stack.len() + 1 == MOST_GROUPS {
                            return Err(Refused);
                        }
                        self.stack.push(self.state);
                        self.state.owns = false;
                        if self.state.alternative {
                            self.state.alternative = false;
                            if !self.rest.trim_ascii_start().starts_with(br"\*\ud") {
                                self.state.dest = Destination::Skip;
                            }
                        }
                    } else {
                        self.stand_in()?;
                        let inner = self.state;
                        if inner.owns
                            && inner.dest == Destination::Text
                            && self.stack.last().is_some_and(|parent| parent.dest == Destination::Shape)
                        {
                            self.separate_text_box()?;
                        }
                        self.state = self.stack.pop().ok_or(Refused)?;
                        self.starts_run = true;
                        if inner.dest == Destination::Fonts {
                            self.finish_font()
                        }
                        if inner.owns && inner.dest == Destination::Instruction {
                            self.state.field = self.link();
                            if let Some(text) = ruby_base(&self.instruction).filter(|_| !self.instruction_unseen) {
                                self.stand_in = Some((self.stack.len(), self.units, text));
                            }
                            self.instruction.clear();
                        }
                        if inner.owns && inner.picture {
                            self.skip = 1
                        }
                    }
                }
                b'\\' => self.control()?,
                _ if matches!(self.state.dest, Destination::Skip | Destination::Shape) => {
                    let control = |b| matches!(b, b'{' | b'}' | b'\\');
                    let head = rest.len().min(16);
                    let n = scan::find(&rest[..head], 0, control)
                        .or_else(|| scan::find_in_chunks(rest, head, control))
                        .unwrap_or(rest.len());
                    self.rest = &rest[n..];
                }
                0 | 10 | 13 => {}
                32..=126 if self.state.dest == Destination::Text && !self.state.unseen() && self.skip == 0 && !self.pair => {
                    self.append(b.into())?;
                    let stop = |c| !(32..=126).contains(&c) | matches!(c, b'{' | b'}' | b'\\');
                    let head = rest.len().min(16);
                    let n = scan::find(&rest[..head], 0, stop)
                        .or_else(|| scan::find_in_chunks(rest, head, stop))
                        .unwrap_or(rest.len());
                    if self.units + n > self.text_limit() {
                        return Err(Refused);
                    }
                    self.text.push_str(std::str::from_utf8(&rest[..n]).map_err(|_| Refused)?);
                    self.units += n;
                    self.rest = &rest[n..];
                }
                _ => self.character(b)?,
            }
        }
        self.flush()?;
        self.end_paragraph()
    }

    fn stand_in(&mut self) -> Result<(), Refused> {
        let depth = self.stack.len();
        let Some((_, units, text)) = self.stand_in.take_if(|(field, ..)| *field == depth) else { return Ok(()) };
        if units == self.units {
            for unit in text.encode_utf16() {
                self.unit(unit)?
            }
        }
        Ok(())
    }

    fn link(&mut self) -> Option<usize> {
        let mut words = self.instruction.as_slice();
        let (kind, _) = field_part(&mut words)?;
        let (mut address, mut switch) = field_part(&mut words)?;
        while switch && ["\\o", "\\t"].iter().any(|name| address.eq_ignore_ascii_case(name)) {
            field_part(&mut words)?;
            (address, switch) = field_part(&mut words)?;
        }
        if switch || address.is_empty() || kind.to_uppercase() != "HYPERLINK" {
            return None;
        }
        let place = place_in_page(words).filter(|_| !address.contains('#'));
        let whole = place.map(|place| format!("{address}#{place}"));
        let address = whole.into_iter().chain([address]).find(|address| {
            address.len() <= 8192 && (!self.sanitized || is_safe(address.as_bytes(), &mut self.ask))
        })?;
        self.extra_work += address.len();
        if self.links.last().is_none_or(|last| !is_same(last, &address)) {
            self.links.push(address)
        }
        Some(self.links.len() - 1)
    }

    fn selected_font(&self, number: i32) -> Option<&Font> {
        let number = if number == UNSET_FONT { self.default_font } else { number };
        self.fonts.get(&number)
    }

    fn page(&self) -> CodePage {
        let font = if self.state.dest == Destination::Fonts {
            self.font.as_ref().map(|(_, f)| f)
        } else {
            self.selected_font(self.state.style.font)
        };
        font.and_then(|f| f.page).unwrap_or(self.page)
    }

    fn is_trail(&self, b: u8) -> bool {
        let Some(&lead) = self.pending.last() else { return false };
        let mut letter = Vec::new();
        self.page().decode(&[lead, b], &mut letter);
        !String::from_utf8_lossy(&letter).contains(char::REPLACEMENT_CHARACTER)
    }

    fn character(&mut self, b: u8) -> Result<(), Refused> {
        if matches!(self.state.dest, Destination::Skip | Destination::Shape) {
            return Ok(());
        }
        if self.skip > 0 {
            self.skip -= 1;
            return Ok(());
        }
        if self.pair {
            self.pair = false;
            self.pending.push(b);
            return Ok(());
        }
        if b >= 128 {
            let page = self.page();
            if let Some(units) = page.single_byte_units() {
                self.append(units[usize::from(b)])?;
                if self.state.dest == Destination::Text {
                    self.more_letters(units)?;
                }
            } else {
                self.pair = page.opens_pair(b);
                self.pending.push(b);
            }
            Ok(())
        } else {
            self.append(b.into())
        }
    }

    fn more_letters(&mut self, units: &[u16; 256]) -> Result<(), Refused> {
        for _ in 1..MOST_LETTERS {
            let (letter, rest) = match self.rest {
                [b'\\', b'\'', a, b, rest @ ..] => (hex_byte(*a, *b), rest),
                [letter, rest @ ..] => (Some(*letter), rest),
                [] => break,
            };
            let Some(letter @ (b' ' | 128..)) = letter else { break };
            self.unit(units[usize::from(letter)])?;
            self.rest = rest;
        }
        Ok(())
    }

    fn flush(&mut self) -> Result<(), Refused> {
        self.pair = false;
        if self.pending.is_empty() {
            return Ok(());
        }
        let mut decoded = std::mem::take(&mut self.decoded);
        decoded.clear();
        self.extra_work += self.pending.len();
        self.page().decode(&self.pending, &mut decoded);
        self.pending.clear();
        for unit in std::str::from_utf8(&decoded).map_err(|_| Refused)?.encode_utf16() {
            self.unit(unit)?
        }
        self.decoded = decoded;
        Ok(())
    }

    fn append(&mut self, u: u16) -> Result<(), Refused> {
        if !self.pending.is_empty() {
            self.flush()?
        }
        self.unit(u)
    }

    fn text_limit(&self) -> usize {
        if self.sanitized { 400_000 } else { 1 << 20 }
    }

    fn unit(&mut self, u: u16) -> Result<(), Refused> {
        match self.state.dest {
            Destination::Skip | Destination::Shape => {}
            Destination::Instruction => {
                self.instruction_unseen = self.state.unseen();
                if self.instruction.len() < 16384 {
                    self.instruction.push(u)
                }
            }
            Destination::Fonts => {
                if u == 59 {
                    self.finish_font()
                } else if self.font.is_some() && self.font_name.len() < 128 {
                    self.font_name.push(u)
                }
            }
            Destination::Colors => {
                if u == 59 {
                    if self.colors.len() < 4096 {
                        self.colors.push(self.color)
                    }
                    self.color = None;
                }
            }
            Destination::Exact => {
                if u == 59 {
                    if self.exact.len() < 4096 {
                        let color = match (self.components, self.fallback_alpha) {
                            (Some(n), Some(index)) if n > index => {
                                self.colors.get(self.exact.len()).copied().flatten().map(|mut rgb| {
                                    rgb[3] = self.exact_color[index];
                                    rgb
                                })
                            }
                            (Some(3..), None) => Some(self.exact_color),
                            _ => None,
                        };
                        self.exact.push(color)
                    }
                    self.components = None;
                }
            }
            Destination::Text | Destination::ListMarker => {
                if u == 0 || self.sanitized && u == 0xfffc || self.state.unseen() {
                    return Ok(());
                }
                let u = if self.state.dest == Destination::ListMarker
                    && let Some(font) = self.selected_font(self.state.style.font).filter(|font| font.symbol)
                {
                    match u {
                        0x00a8 | 0xf0a8 if font.wingdings => 0x2610,
                        0x00fc | 0xf0fc if font.wingdings => 0x2713,
                        0x00fd | 0xf0fd if font.wingdings => 0x2612,
                        0x00fe | 0xf0fe if font.wingdings => 0x2611,
                        0x00b7 | 0xf0b7 => 0x2022,
                        _ => u,
                    }
                } else {
                    u
                };
                if self.units >= self.text_limit() {
                    return Err(Refused);
                }
                if self.starts_run {
                    self.open_run()?
                }
                self.units += 1;
                if let Some(high) = self.high.take() {
                    if (0xdc00..=0xdfff).contains(&u) {
                        let scalar = 0x10000 + (u32::from(high - 0xd800) << 10) + u32::from(u - 0xdc00);
                        self.text.push(char::from_u32(scalar).ok_or(Refused)?);
                        return Ok(());
                    }
                    self.text.push(char::REPLACEMENT_CHARACTER);
                }
                if (0xd800..=0xdbff).contains(&u) {
                    self.high = Some(u);
                } else {
                    self.text.push(char::from_u32(u.into()).unwrap_or(char::REPLACEMENT_CHARACTER));
                }
            }
        }
        Ok(())
    }

    fn close_surrogate(&mut self) {
        if self.high.take().is_some() {
            self.text.push(char::REPLACEMENT_CHARACTER);
        }
    }

    fn open_run(&mut self) -> Result<(), Refused> {
        self.starts_run = false;
        let mut style = self.state.style;
        if self.state.dest == Destination::ListMarker && self.selected_font(style.font).is_some_and(|font| font.symbol)
        {
            style.font = self.default_font;
        }
        if self.pieces.len() == self.paragraph || self.pieces.last().is_none_or(|p| p.style != style) {
            if self.pieces.len() > MOST_RUNS {
                return Err(Refused);
            }
            self.close_surrogate();
            if let Some(i) = style.link {
                let n = self.links[i].len();
                if self.link_bytes + n > 2_097_152 { style.link = None } else { self.link_bytes += n }
            }
            self.pieces.push(Piece { start: self.units, style, alignment: None });
        }
        Ok(())
    }

    fn end_paragraph(&mut self) -> Result<(), Refused> {
        self.close_surrogate();
        self.extra_work += self.pieces.len() - self.paragraph;
        for piece in &mut self.pieces[self.paragraph..] {
            piece.alignment = self.state.alignment
        }
        if self.paragraph > 0 && self.paragraph < self.pieces.len() {
            let a = &self.pieces[self.paragraph - 1];
            let b = &self.pieces[self.paragraph];
            if a.style == b.style && a.alignment == b.alignment {
                self.pieces.remove(self.paragraph);
            }
        }
        if self.pieces.len() > MOST_RUNS {
            return Err(Refused);
        }
        self.paragraph = self.pieces.len();
        self.starts_run = true;
        Ok(())
    }

    fn newline(&mut self) -> Result<(), Refused> {
        self.append(10)?;
        if self.state.dest == Destination::Text && !self.state.unseen() {
            self.end_paragraph()?
        }
        Ok(())
    }

    fn separate_text_box(&mut self) -> Result<(), Refused> {
        if !self.text.is_empty() && !self.text.ends_with(['\n', '\u{2028}', '\u{000c}']) {
            self.newline()?;
        }
        Ok(())
    }

    fn control(&mut self) -> Result<(), Refused> {
        let Some((&b, rest)) = self.rest.split_first() else { return Ok(()) };
        if !b.is_ascii_alphabetic() {
            self.rest = rest;
            if b == b'\'' {
                if let [a, b, tail @ ..] = rest
                    && let Some(letter) = hex_byte(*a, *b)
                {
                    self.rest = tail;
                    self.character(letter)?;
                }
            } else if self.skip > 0 {
                self.skip -= 1
            } else {
                match b {
                    b'*' => self.optional = true,
                    b'~' => self.append(160)?,
                    b'_' => self.append(0x2011)?,
                    b'-' => self.append(0xad)?,
                    10 | 13 => self.newline()?,
                    b'\\' | b'{' | b'}' if self.pair && self.is_trail(b) => self.character(b)?,
                    b'\\' | b'{' | b'}' => self.append(b.into())?,
                    _ => {}
                }
            }
            return Ok(());
        }
        self.flush()?;
        let n = self.rest.iter().take_while(|b| b.is_ascii_alphabetic()).count();
        let (word, mut tail) = self.rest.split_at(n);
        let negative = tail.first() == Some(&b'-');
        let mut digits = &tail[usize::from(negative)..];
        let mut value = None;
        while let [d @ b'0'..=b'9', next @ ..] = digits {
            let v: i32 = value.unwrap_or(0);
            value = Some(v.saturating_mul(10).saturating_add(i32::from(d - b'0')));
            digits = next;
        }
        if value.is_some() {
            tail = digits
        }
        if negative {
            value = value.map(|v| -v)
        }
        self.rest = tail.strip_prefix(b" ").unwrap_or(tail);
        let marked = std::mem::take(&mut self.optional);
        if word == b"bin" {
            self.rest = &self.rest[(value.unwrap_or(0).max(0) as usize).min(self.rest.len())..];
            self.skip = 0;
        } else if self.state.dest != Destination::Skip {
            let stands_for_a_letter = matches!(
                word,
                b"emdash" | b"endash" | b"bullet" | b"lquote" | b"rquote" | b"ldblquote" | b"rdblquote"
            );
            if self.skip > 0 && stands_for_a_letter {
                self.skip -= 1;
            } else {
                self.skip = 0;
                self.perform(word, value, marked)?;
            }
        }
        Ok(())
    }

    fn enter(&mut self, dest: Destination) {
        self.state.dest = dest;
        self.state.owns = true
    }
    fn perform(&mut self, word: &[u8], value: Option<i32>, marked: bool) -> Result<(), Refused> {
        if self.state.dest == Destination::Shape {
            match word {
                b"shptxt" => {
                    self.enter(Destination::Text);
                    self.separate_text_box()?;
                }
                b"shpinst" => {}
                _ if marked || word == b"sp" => self.enter(Destination::Skip),
                _ => {}
            }
            return Ok(());
        }
        let v = value.unwrap_or(0);
        let on = value != Some(0);
        match word {
            b"u" => {
                if value.is_some() {
                    self.append(v as u16)?;
                    self.skip = self.state.fallback;
                    if self.skip > 0
                        && let Some(rest) = self.rest.strip_prefix(b"?")
                    {
                        self.rest = rest;
                        self.skip -= 1;
                    }
                }
                return Ok(());
            }
            b"upr" => {
                self.state.alternative = true;
                return Ok(());
            }
            b"ud" => return Ok(()),
            b"uc" => {
                self.state.fallback = value.unwrap_or(1).clamp(0, 255) as u8;
                return Ok(());
            }
            b"cell" if !ends_row(self.rest) => {
                self.append(0x09)?;
                if self.state.dest == Destination::Text && !self.state.unseen() {
                    self.cell_end = Some(self.units);
                }
                return Ok(());
            }
            b"row" if self.state.dest == Destination::Text && !self.state.unseen() => {
                if self.cell_end.take() == Some(self.units) {
                    self.text.pop();
                    self.text.push('\n');
                    self.end_paragraph()?;
                }
            }
            b"par" | b"cell" | b"nestcell" | b"column" => self.newline()?,
            b"sect" => {
                if self.state.dest == Destination::Text
                    && !self.text.is_empty()
                    && !self.text.ends_with(['\n', '\u{2028}', '\u{000c}'])
                {
                    self.append(10)?;
                }
                self.end_paragraph()?;
            }
            b"listtext" | b"pntext" if self.state.dest == Destination::Text => self.enter(Destination::ListMarker),
            b"shpinst" if self.state.dest == Destination::Text && !self.state.unseen() => {
                self.enter(Destination::Shape)
            }
            b"stylesheet" | b"info" | b"pict" | b"header" | b"headerl" | b"headerr" | b"headerf" | b"footer"
            | b"footerl" | b"footerr" | b"footerf" | b"footnote" | b"listtext" | b"pntext" | b"object" | b"comment"
            | b"nonshppict" | b"sp" | b"falt" | b"panose" | b"xe" | b"tc" | b"ftnsep" | b"ftnsepc" | b"ftncn"
            | b"aftnsep" | b"aftnsepc" | b"aftncn" | b"nonesttables" => self.enter(Destination::Skip),
            b"NeXTGraphic" => {
                self.enter(Destination::Skip);
                self.state.picture = true
            }
            b"shprslt" => self.enter(Destination::Skip),
            b"cs" => return Ok(()),
            b"ansicpg" => self.page = CodePage::new(value.unwrap_or(1252).into()),
            b"ansi" => self.page = CodePage::new(1252),
            b"mac" => self.page = CodePage::new(10000),
            b"pc" => self.page = CodePage::new(437),
            b"pca" => self.page = CodePage::new(850),
            b"fonttbl" => self.enter(Destination::Fonts),
            b"colortbl" => self.enter(Destination::Colors),
            b"expandedcolortbl" => self.enter(Destination::Exact),
            b"cssrgb" | b"csgenericrgb" | b"cspthree" | b"csgray" => {
                self.fallback_alpha = match word {
                    b"cspthree" => Some(3),
                    b"csgray" => Some(1),
                    _ => None,
                };
                self.components = Some(0);
                self.exact_color = OPAQUE
            }
            b"c" => {
                if let Some(n) = &mut self.components
                    && *n < 4
                {
                    self.exact_color[*n] = f64::from(v.clamp(0, 100000)) / 100000.;
                    *n += 1
                }
            }
            b"red" | b"green" | b"blue" => {
                let i = match word {
                    b"red" => 0,
                    b"green" => 1,
                    _ => 2,
                };
                self.color.get_or_insert(OPAQUE)[i] = f64::from(v.clamp(0, 255)) / 255.;
            }
            b"field" => {
                if self.state.dest == Destination::Instruction {
                    self.enter(Destination::Skip)
                } else {
                    self.state.field = self.state.style.link
                }
            }
            b"fldinst" => {
                self.instruction.clear();
                self.enter(Destination::Instruction)
            }
            b"fldrslt" => self.state.style.link = self.state.field,
            b"deff" => self.default_font = v,
            b"f" if self.state.dest == Destination::Fonts => {
                self.finish_font();
                self.font = Some((v, Font::default()))
            }
            b"f" => self.state.style.font = v,
            b"fmodern" | b"fprq" => {
                if let Some((_, f)) = &mut self.font {
                    f.fixed |= word == b"fmodern" || value == Some(1);
                    f.variable |= word == b"fprq" && value == Some(2)
                }
            }
            b"fcharset" | b"cpg" => {
                if let Some((_, f)) = &mut self.font {
                    let page = value.map(i64::from);
                    if word == b"fcharset" {
                        f.symbol = page == Some(2);
                    }
                    f.page =
                        if word == b"cpg" { page } else { page.and_then(CodePage::for_charset) }.map(CodePage::new);
                }
            }
            b"v" => self.state.hidden = on,
            b"deleted" => self.state.deleted = on,
            b"plain" => {
                self.state.hidden = false;
                self.state.deleted = false;
                self.state.style = Style { link: self.state.style.link, font: self.default_font, ..Style::default() }
            }
            b"fs" => self.state.style.size = value.unwrap_or(24),
            b"b" => self.state.style.bold = on,
            b"i" => self.state.style.italic = on,
            b"cf" => self.state.style.foreground = v,
            b"cb" | b"highlight" | b"chcbpat" => self.state.style.background = v,
            b"pard" => self.state.alignment = Some(0),
            b"fi" | b"li" | b"ri" | b"sa" | b"sb" | b"sl" | b"tx" | b"ls" | b"ilvl" | b"intbl" => {
                self.state.alignment.get_or_insert(0);
            }
            b"line" => return self.append(0x2028),
            b"tab" => return self.append(0x09),
            b"page" => return self.append(0x0c),
            b"emdash" => return self.append(0x2014),
            b"endash" => return self.append(0x2013),
            b"bullet" => return self.append(0x2022),
            b"lquote" => return self.append(0x2018),
            b"rquote" => return self.append(0x2019),
            b"ldblquote" => return self.append(0x201c),
            b"rdblquote" => return self.append(0x201d),
            b"emspace" => return self.append(0x2003),
            b"enspace" => return self.append(0x2002),
            b"zwj" => return self.append(0x200d),
            b"zwnj" => return self.append(0x200c),
            b"qmspace" => return self.append(0x2005),
            b"ltrmark" => return self.append(0x200e),
            b"rtlmark" => return self.append(0x200f),
            b"zwbo" => return self.append(0x200b),
            b"zwnbo" => return self.append(0x2060),
            b"ul" => self.state.style.underline = if on { 1 } else { 0 },
            b"ulw" => self.state.style.underline = if on { 0x8001 } else { 0 },
            b"uld" => self.state.style.underline = if on { 0x101 } else { 0 },
            b"uldash" => self.state.style.underline = if on { 0x201 } else { 0 },
            b"uldashd" => self.state.style.underline = if on { 0x301 } else { 0 },
            b"uldashdd" => self.state.style.underline = if on { 0x401 } else { 0 },
            b"uldb" => self.state.style.underline = if on { 9 } else { 0 },
            b"ulth" => self.state.style.underline = if on { 2 } else { 0 },
            b"ulhwave" => self.state.style.underline = if on { 2 } else { 0 },
            b"ulthd" => self.state.style.underline = if on { 0x102 } else { 0 },
            b"ulldash" => self.state.style.underline = if on { 0x201 } else { 0 },
            b"ulthdash" | b"ulthldash" => self.state.style.underline = if on { 0x202 } else { 0 },
            b"ulthdashd" => self.state.style.underline = if on { 0x302 } else { 0 },
            b"ulthdashdd" => self.state.style.underline = if on { 0x402 } else { 0 },
            b"ululdbwave" => self.state.style.underline = if on { 9 } else { 0 },
            b"ulwave" => self.state.style.underline = if on { 1 } else { 0 },
            b"ulnone" => self.state.style.underline = 0,
            b"strike" => self.state.style.strike = if on { 1 } else { 0 },
            b"striked" => self.state.style.strike = if on { 9 } else { 0 },
            b"ql" => self.state.alignment = Some(0),
            b"qc" => self.state.alignment = Some(1),
            b"qr" => self.state.alignment = Some(2),
            b"qj" => self.state.alignment = Some(3),
            b"qnatural" => self.state.alignment = Some(4),
            _ => {
                if marked {
                    self.enter(Destination::Skip)
                }
                return Ok(());
            }
        }
        self.starts_run = true;
        Ok(())
    }

    fn finish_font(&mut self) {
        let Some((number, mut font)) = self.font.take() else { return };
        let raw = String::from_utf16_lossy(&self.font_name);
        self.font_name.clear();
        if self.fonts.len() >= 4096 && !self.fonts.contains_key(&number) {
            return;
        }
        let name = raw.trim_matches(|c: char| c.is_whitespace() || c == '\u{200b}');
        let family = name.to_lowercase();
        font.wingdings = family == "wingdings";
        if font.page.is_none() {
            let sets = [(" ce", 238), (" cyr", 204), (" greek", 161), (" tur", 162), (" baltic", 186)];
            let set = sets.iter().find(|(suffix, _)| family.ends_with(suffix));
            font.page = set.and_then(|&(_, set)| CodePage::for_charset(set)).map(CodePage::new);
        }
        font.fixed &= !font.variable && !font.page.is_some_and(CodePage::is_wide);
        let joined = family.replace(' ', "");
        font.fixed |= [
            "andalemono",
            "cascadia",
            "consolas",
            "courier",
            "dejavusansmono",
            "jetbrainsmono",
            "liberationmono",
            "lucidaconsole",
            "menlo",
            "monaco",
            "ptmono",
            "sfmono",
            "sfnsmono",
            "sourcecodepro",
            "firacode",
            "firamono",
            "inconsolata",
            "ibmplexmono",
            "robotomono",
            "ubuntumono",
            "notosansmono",
            "droidsansmono",
            "spacemono",
            "osaka-mono",
            "lucidasanstypewriter",
            "bitstreamverasansmono",
            "nimbusmono",
            "freemono",
            "cousine",
            "monospace",
        ]
        .iter()
        .any(|prefix| joined.starts_with(prefix));
        if let Some((_, suffix)) = family.rsplit_once('-') {
            font.bold = suffix.contains("bold");
            font.italic = suffix.contains("italic") || suffix.contains("oblique");
        }
        if !name.is_empty() && name.len() <= 256 {
            if let Some(index) = self.fonts.get(&number).and_then(|f| f.name) {
                self.names[index] = name.to_owned();
                font.name = Some(index);
            } else {
                font.name = Some(self.names.len());
                self.names.push(name.to_owned());
            }
        }
        self.fonts.insert(number, font);
    }

    fn color(&self, n: i32, plain: f64) -> Option<[f64; 4]> {
        if n <= 0 || n as usize >= self.colors.len() {
            return None;
        }
        self.exact
            .get(n as usize)
            .copied()
            .flatten()
            .or_else(|| self.colors[n as usize].filter(|c| *c != [plain, plain, plain, 1.]))
    }

    fn output(self) -> RichText {
        let runs = self
            .pieces
            .iter()
            .enumerate()
            .map(|(i, p)| {
                let end = self.pieces.get(i + 1).map_or(self.units, |p| p.start);
                let s = p.style;
                let f = self.selected_font(s.font);
                Run {
                    location: p.start as u32,
                    length: (end - p.start) as u32,
                    font: f.and_then(|f| f.name),
                    size: (2..=1024).contains(&s.size).then(|| f64::from(s.size) / 2.),
                    bold: s.bold || f.is_some_and(|f| f.bold),
                    italic: s.italic || f.is_some_and(|f| f.italic),
                    monospaced: f.is_some_and(|f| f.fixed),
                    underline: (s.underline != 0).then_some(s.underline),
                    strikethrough: (s.strike != 0).then_some(s.strike),
                    foreground: self.color(s.foreground, 0.),
                    background: self.color(s.background, 1.),
                    link: s.link,
                    alignment: p.alignment,
                }
            })
            .collect();
        RichText { text: self.text, runs, links: self.links, font_names: self.names }
    }
}

fn hex_byte(a: u8, b: u8) -> Option<u8> {
    let digit = |b: u8| char::from(b).to_digit(16);
    Some((digit(a)? * 16 + digit(b)?) as u8)
}

fn ruby_base(instruction: &[u16]) -> Option<String> {
    let mut words = instruction;
    let (kind, _) = field_part(&mut words)?;
    if !kind.eq_ignore_ascii_case("EQ") {
        return None;
    }
    let words = String::from_utf16_lossy(words);
    let (_, overlay) = words.split_once("\\o")?;
    let (_, raised) = overlay.split_once("\\s\\up")?;
    let (_, ruby) = raised.split_once('(')?;
    let mut depth = 1;
    let mut escaped = false;
    let end = ruby.find(|c| {
        if !escaped {
            depth += i32::from(c == '(') - i32::from(c == ')');
        }
        escaped = !escaped && c == '\\';
        depth == 0
    })?;
    let base = ruby[end + 1..].trim_start().strip_prefix([',', ';'])?.trim_end().strip_suffix(')')?;
    let mut escaped = false;
    Some(
        base.chars()
            .filter(|&c| {
                escaped = !escaped && c == '\\';
                !escaped
            })
            .collect(),
    )
}

fn place_in_page(mut rest: &[u16]) -> Option<String> {
    loop {
        let (word, switch) = field_part(&mut rest)?;
        if switch && word.eq_ignore_ascii_case("\\l") {
            let (place, switch) = field_part(&mut rest)?;
            return (!switch && !place.is_empty()).then_some(place);
        }
    }
}

fn field_part(rest: &mut &[u16]) -> Option<(String, bool)> {
    let start = rest.iter().position(|&u| u > 32)?;
    let first = rest[start];
    let quoted = first == 34;
    let tail = &rest[start + usize::from(quoted)..];
    let n = tail.iter().position(|&u| if quoted { u == 34 } else { u <= 32 }).unwrap_or(tail.len());
    *rest = &tail[(n + usize::from(quoted)).min(tail.len())..];
    Some((String::from_utf16_lossy(&tail[..n]), first == 92))
}

/// True when the control word `\row` follows at once: the cell that ends here is the last one of its row and closes
/// the line, every other cell is followed by a tab.
fn ends_row(rest: &[u8]) -> bool {
    let rest = rest.trim_ascii_start();
    let rest = rest.strip_prefix(b"}").map_or(rest, <[u8]>::trim_ascii_start);
    rest.strip_prefix(br"\row").is_some_and(|after| !after.first().is_some_and(u8::is_ascii_alphabetic))
}
