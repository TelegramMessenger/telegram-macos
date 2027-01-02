use crate::file::File;
use crate::letters::{Fonts, Kind};
use crate::numbers::{hex, list, number, whole};
use crate::{Alignment, Host, Layout, Run, Style};
use telegram_characters::cluster_end;

const TAB_STOP: f64 = 28.0;
const TOLERANCE: f64 = 0.001;

#[derive(Clone, Copy)]
struct Atom {
    width: f64,
    position: f64,
    run: usize,
    face: u32,
    code: u32,
    count: u32,
    kind: Kind,
}

struct Current {
    run: usize,
    end: usize,
    face: Option<usize>,
    style: Style,
}

pub struct Composer<'c, 't, 'a, H> {
    layout: &'c Layout,
    host: &'c mut H,
    fonts: Fonts<'t, 'a>,
    runs: &'c [Run],
    width: f64,
    atoms: Vec<Atom>,
    placed: usize,
    break_at: usize,
    position: f64,
    commands: Vec<u8>,
    height: f64,
    pages: usize,
    total: usize,
    file: File,
}

impl<'c, 't, 'a, H: Host<'a>> Composer<'c, 't, 'a, H> {
    pub fn new(layout: &'c Layout, host: &'c mut H) -> Self {
        Self {
            layout,
            host,
            fonts: Fonts::new(),
            runs: &[],
            width: layout.width - 2.0 * layout.margin,
            atoms: Vec::new(),
            placed: 0,
            break_at: 0,
            position: 0.0,
            commands: Vec::new(),
            height: 0.0,
            pages: 0,
            total: 0,
            file: File::default(),
        }
    }

    pub fn add(&mut self, text: &'t str, runs: &'c [Run]) -> Option<()> {
        self.runs = runs;
        let bytes = text.as_bytes();
        let (mut at, mut index) = (0, 0);
        let mut current = Current { run: 0, end: 0, face: None, style: Style::default() };
        while at < bytes.len() {
            let is_alone = bytes[at] < 0x80 && bytes[at] != b'\r' && bytes.get(at + 1).is_none_or(|&next| next < 0x80);
            let end = if is_alone { at + 1 } else { cluster_end(text, at) };
            let cluster = &text[at..end];
            let first = cluster.chars().next()?;
            if index >= current.end {
                let run = current.run + runs[current.run..].iter().position(|run| run.end > index)?;
                current = Current { run, end: runs[run].end, face: None, style: runs[run].style.bounded() };
            }
            index += if is_alone { 1 } else { cluster.encode_utf16().count() };
            at = end;
            if matches!(first, '\n'..='\r' | '\u{85}' | '\u{2028}' | '\u{2029}') {
                self.end_paragraph(&mut current)?;
            } else {
                self.add_letter(cluster, first, &mut current)?;
            }
        }
        if !self.atoms.is_empty() {
            self.end_paragraph(&mut current)?;
        }
        self.finish_page()
    }

    fn primary(&mut self, current: &mut Current) -> Option<usize> {
        if current.face.is_none() {
            current.face = self.fonts.primary(current.style.font, self.host);
        }
        current.face
    }

    #[inline]
    fn add_letter(&mut self, cluster: &'t str, first: char, current: &mut Current) -> Option<()> {
        let primary = self.primary(current)?;
        let Style { font, size, kern, .. } = current.style;
        let letter = self.fonts.letter(cluster, first, primary, font, self.host)?;
        let width = match letter.count {
            1 => letter.advance * size + kern,
            _ => self.parts(letter.code, letter.count).iter().fold(0.0, |sum, part| sum + (part.1 * size + kern)),
        };
        let (face, code, count, kind) = (letter.face, letter.code, letter.count, letter.kind);
        self.atoms.push(Atom { width, position: 0.0, run: current.run, face, code, count, kind });
        self.place()
    }

    fn parts(&self, first: u32, count: u32) -> &[(u16, f64)] {
        if count == 0 { &[] } else { &self.fonts.parts[first as usize..][..count as usize] }
    }

    #[inline]
    fn place(&mut self) -> Option<()> {
        while let Some(atom) = self.atoms.get(self.placed) {
            let advance = match atom.kind {
                Kind::Tab => TAB_STOP - self.position % TAB_STOP,
                _ => atom.width,
            };
            let begins_line = self.placed == 0;
            if !begins_line && self.atoms[self.placed - 1].kind.can_break_before(atom.kind) {
                self.break_at = self.placed;
            }
            if !begins_line && !atom.kind.is_space() && self.position + advance > self.width + TOLERANCE {
                let end = if self.break_at > 0 { self.break_at } else { self.placed };
                self.line(end)?;
                self.atoms.drain(..end);
                (self.placed, self.break_at, self.position) = (0, 0, 0.0);
                continue;
            }
            self.atoms[self.placed].position = self.position;
            self.position += advance;
            self.placed += 1;
        }
        Some(())
    }

    fn end_paragraph(&mut self, current: &mut Current) -> Option<()> {
        if self.atoms.is_empty() {
            let face = self.primary(current)? as u32;
            let (run, kind) = (current.run, Kind::Plain);
            self.atoms.push(Atom { width: 0.0, position: 0.0, run, face, code: 0, count: 0, kind });
        }
        self.line(self.atoms.len())?;
        self.atoms.clear();
        (self.placed, self.break_at, self.position) = (0, 0, 0.0);
        Some(())
    }

    fn line(&mut self, end: usize) -> Option<()> {
        let (mut ascent, mut descent, mut leading) = (0.0f64, 0.0f64, 0.0f64);
        for part in self.atoms[..end].chunk_by(|left, right| left.run == right.run && left.face == right.face) {
            let typeface = &self.fonts.typefaces[part[0].face as usize];
            let style = self.runs[part[0].run].style.bounded();
            ascent = ascent.max(typeface.ascent * style.size + style.rise.max(0.0));
            descent = descent.max(typeface.descent * style.size - style.rise.min(0.0));
            leading = leading.max(typeface.leading * style.size);
        }
        let room = self.layout.height - 2.0 * self.layout.margin;
        if self.height + ascent + descent > room + TOLERANCE {
            if self.height <= 0.0 || ascent + descent > room + TOLERANCE {
                return None;
            }
            self.finish_page()?;
        }
        self.draw(end, self.layout.height - self.layout.margin - self.height - ascent);
        self.height += ascent + descent + leading;
        (self.commands.len() / 8 <= self.layout.maximum_bytes).then_some(())
    }

    fn draw(&mut self, end: usize, baseline: f64) {
        let position = |index: usize| self.atoms[..self.placed].get(index).map_or(self.position, |atom| atom.position);
        let atoms = &self.atoms[..end];
        let ink = atoms.iter().rposition(|atom| !atom.kind.is_space() && atom.kind != Kind::Tab);
        let ink = ink.map_or(0.0, |index| position(index + 1));
        let flush = match self.runs[atoms[0].run].style.alignment {
            Alignment::Leading => 0.0,
            Alignment::Center => 0.5,
            Alignment::Trailing => 1.0,
        };
        let origin = self.layout.margin + flush * (self.width - ink).max(0.0);
        let mut start = 0;
        while start < end {
            let atom = atoms[start];
            let belongs = |next: &Atom| next.count > 0 && next.run == atom.run && next.face == atom.face;
            let next = start + 1 + atoms[start + 1..].iter().take_while(|next| belongs(next)).count();
            if atom.count > 0 {
                let edges = [origin + position(start), origin + position(next)];
                let segment = Segment { atoms: &atoms[start..next], edges, baseline };
                segment.show(&self.runs[atom.run].style.bounded(), &self.fonts, &mut self.commands);
            }
            start = if atom.count > 0 { next } else { start + 1 };
        }
    }

    fn finish_page(&mut self) -> Option<()> {
        if self.pages >= self.layout.maximum_pages {
            return None;
        }
        let page = self.host.compressed(&self.commands)?;
        self.total += page.len();
        let number = self.file.next();
        self.file.object(&format!("<< /Type /Page /Parent 2 0 R /Contents {} 0 R >>", number + 1));
        self.file.stream("", &page);
        self.pages += 1;
        self.commands.clear();
        self.height = 0.0;
        (self.total <= self.layout.maximum_bytes).then_some(())
    }

    pub fn finish(mut self) -> Option<Vec<u8>> {
        let mut references = Vec::new();
        for (index, typeface) in self.fonts.typefaces.iter().enumerate().filter(|(_, face)| face.codes.len() > 1) {
            references.push(format!("/F{} {} 0 R", index + 1, self.file.next()));
            self.file.typeface(typeface, self.host)?;
        }
        let (width, height) = (self.layout.width, self.layout.height);
        let file = self.file.finish(self.pages, [width, height], &references.join(" "));
        (file.len() <= self.layout.maximum_bytes).then_some(file)
    }
}

struct Segment<'s> {
    atoms: &'s [Atom],
    edges: [f64; 2],
    baseline: f64,
}

impl Segment<'_> {
    fn show(&self, style: &Style, fonts: &Fonts, output: &mut Vec<u8>) {
        let face = self.atoms[0].face as usize;
        let typeface = &fonts.typefaces[face];
        let (size, line, [start, end]) = (style.size, self.baseline + style.rise, self.edges);
        let fill = |color: [f64; 3], bottom: f64, height: f64, output: &mut Vec<u8>| {
            list(color, output);
            output.extend_from_slice(b" rg ");
            list([start, bottom, end - start, height], output);
            output.extend_from_slice(b" re f\n");
        };
        if let Some(background) = style.background {
            let height = (typeface.ascent + typeface.descent) * size;
            fill(background, line - typeface.descent * size, height, output);
        }
        let is_thickened = style.is_bold && !typeface.is_bold;
        if is_thickened {
            output.extend_from_slice(b"q 2 Tr 1 j ");
            number(size / 30.0, output);
            output.extend_from_slice(b" w ");
            list(style.color, output);
            output.extend_from_slice(b" RG\n");
        }
        output.extend_from_slice(b"BT /F");
        whole(face + 1, output);
        output.push(b' ');
        number(size, output);
        output.extend_from_slice(b" Tf ");
        list(style.color, output);
        output.extend_from_slice(b" rg ");
        number(style.kern, output);
        let is_slanted = style.is_italic && !typeface.is_slanted;
        output.extend_from_slice(if is_slanted { b" Tc 1 0 0.2 1 " } else { b" Tc 1 0 0 1 " });
        list([start, line], output);
        output.extend_from_slice(b" Tm <");
        for atom in self.atoms {
            if atom.count == 1 {
                output.extend_from_slice(&hex(atom.code as u16));
            } else {
                let parts = &fonts.parts[atom.code as usize..][..atom.count as usize];
                output.extend(parts.iter().flat_map(|part| hex(part.0)));
            }
        }
        output.extend_from_slice(if is_thickened { b"> Tj ET\nQ\n" } else { b"> Tj ET\n" });
        let thickness = (typeface.underline_thickness * size).max(0.5);
        if style.is_underlined {
            fill(style.color, line + typeface.underline_position * size - thickness / 2.0, thickness, output);
        }
        if style.is_struck {
            fill(style.color, line + typeface.x_height * size / 2.0, thickness, output);
        }
    }
}
