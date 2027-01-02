use super::{
    Bytes, Color, ColorSpace, Contour, Dict, MOST_OPERANDS, Matrix, Object, PageBox, Painter, Point, State,
    text::Replacement,
};
use crate::names::WINDOWS;
use path_raster::Blend;

fn line(mut points: impl Iterator<Item = Point>) -> Option<Contour> {
    let mut part = Contour::new(points.next()?);
    for p in points {
        part.line(p);
    }
    Some(part)
}

fn circle(left: f64, right: f64, bottom: f64, top: f64) -> Contour {
    let (x, y) = ((left + right) / 2., (bottom + top) / 2.);
    let (rx, ry) = ((right - left) / 2., (top - bottom) / 2.);
    let k = 0.5523;
    let points = [
        [1., 0.],
        [1., k],
        [k, 1.],
        [0., 1.],
        [-k, 1.],
        [-1., k],
        [-1., 0.],
        [-1., -k],
        [-k, -1.],
        [0., -1.],
        [k, -1.],
        [1., -k],
        [1., 0.],
    ];
    Contour { points: points.iter().map(|[u, v]| [x + u * rx, y + v * ry]).collect(), closed: true }
}

struct Block<'t> {
    text: &'t str,
    base: &'t str,
    size: f64,
    color: Color,
    align: i64,
    wrap: bool,
    cells: usize,
}

impl<'a> Painter<'_, 'a> {
    pub(super) fn annotations(&mut self, notes: &[Object<'a>], page: &State<'a>, turns: u8, resources: &Dict<'a>) {
        for object in notes.iter().take(4096) {
            let Some(note) = self.file.dictionary(Some(object)) else { continue };
            let flags = self.file.integer(note.get("F")).unwrap_or(0);
            if flags & 0x22 != 0
                || self.file.name(note.get("Subtype")).as_deref() == Some(b"Popup")
                || self.is_hidden(note.get("OC"))
            {
                continue;
            }
            let Some(bounds) = self.file.bounds(note.get("Rect")) else { continue };
            let mut start = page.clone();
            if flags & 0x10 != 0 && turns != 0 {
                let (cos, sin) = [(1., 0.), (0., 1.), (-1., 0.), (0., -1.)][usize::from(turns % 4)];
                let (x, y) = (bounds.left, bounds.top);
                let upright = Matrix([cos, sin, -sin, cos, x - cos * x + sin * y, y - sin * x - cos * y]);
                start.matrix = upright * start.matrix;
            }
            let Some(looks) = self.file.dictionary(note.get("AP")).filter(|looks| looks.get("N").is_some()) else {
                self.state = start.clone();
                self.mark(&note, bounds, resources);
                continue;
            };
            let normal = looks.get("N");
            let Some(look) = self.file.stream(normal).or_else(|| {
                let choices = self.file.dictionary(normal)?;
                let key = self.file.name(note.get("AS"))?;
                self.file.stream(choices.get(key.text()))
            }) else {
                continue;
            };
            let Some(frame) = self.file.bounds(look.dictionary.get("BBox")) else { continue };
            let corners = frame.corners().map(|p| Matrix(self.file.matrix(look.dictionary.get("Matrix"))).apply(p));
            let xs = corners.map(|p| p[0]);
            let ys = corners.map(|p| p[1]);
            let left = xs.into_iter().fold(f64::INFINITY, f64::min);
            let bottom = ys.into_iter().fold(f64::INFINITY, f64::min);
            let w = xs.into_iter().fold(f64::NEG_INFINITY, f64::max) - left;
            let h = ys.into_iter().fold(f64::NEG_INFINITY, f64::max) - bottom;
            if !(w > 0. && h > 0.) {
                continue;
            }
            let (sx, sy) = (bounds.width() / w, bounds.height() / h);
            self.state = start.clone();
            self.state.matrix =
                Matrix([sx, 0., 0., sy, bounds.left - left * sx, bounds.bottom - bottom * sy]) * self.state.matrix;
            self.form(&look, None, resources);
        }
    }

    fn note_color(&mut self, object: Option<&Object<'a>>) -> Option<Color> {
        let values = self.file.numbers(object)?;
        let space = match values.len() {
            1 => ColorSpace::Gray,
            3 => ColorSpace::Rgb,
            4 => ColorSpace::Cmyk,
            _ => return None,
        };
        Some(space.color(&values, &mut self.file.budget))
    }

    fn mark(&mut self, note: &Dict<'a>, bounds: PageBox, resources: &Dict<'a>) {
        if self.text_only {
            return;
        }
        let Some(kind) = self.file.name(note.get("Subtype")) else { return };
        let kind = kind.text();
        let ink = self.note_color(note.get("C"));
        let corners = self.file.numbers(note.get("QuadPoints")).unwrap_or_default();
        let bs = self.file.dictionary(note.get("BS"));
        self.state.width = self
            .file
            .number(bs.as_ref().and_then(|d| d.get("W")))
            .or_else(|| self.file.numbers(note.get("Border"))?.get(2).copied())
            .unwrap_or(1.);
        if let Some(color) = ink {
            self.state.stroke.color = color;
            self.state.fill.color = color;
        }
        self.state.stroke_alpha = self.file.number(note.get("CA")).unwrap_or(1.).clamp(0., 1.) as f32;
        self.state.fill_alpha = self.state.stroke_alpha;
        match kind {
            "Highlight" | "Underline" | "StrikeOut" | "Squiggly" if ink.is_some() => {
                let highlight = kind == "Highlight";
                for &[a, b, c, d, e, f, g, h] in corners.as_chunks::<8>().0.iter().take(1024) {
                    self.path.clear();
                    if highlight {
                        self.state.blend = Blend::Multiply;
                        self.path.extend(line([[a, b], [c, d], [g, h], [e, f]].into_iter()));
                    } else {
                        let r = if kind == "StrikeOut" { 0.45 } else { 0.08 };
                        self.path.extend(line(
                            [[e + (a - e) * r, f + (b - f) * r], [g + (c - g) * r, h + (d - h) * r]].into_iter(),
                        ));
                    }
                    self.finish(highlight, !highlight, false, &Dict::default());
                }
            }
            "Square" | "Circle" => {
                let half = self.state.width / 2.;
                let (l, r, b, t) = (bounds.left + half, bounds.right - half, bounds.bottom + half, bounds.top - half);
                let inner = self.note_color(note.get("IC"));
                if !(l < r && b < t) {
                    return;
                }
                self.path.clear();
                if kind == "Square" {
                    self.path.extend(line([[l, b], [r, b], [r, t], [l, t]].into_iter()));
                    self.path[0].closed = true;
                } else {
                    self.path.push(circle(l, r, b, t));
                }
                if let Some(color) = inner {
                    self.state.fill.color = color;
                }
                self.finish(inner.is_some(), ink.is_some() && self.state.width > 0., false, &Dict::default());
            }
            "Ink" | "Line" | "PolyLine" | "Polygon" => {
                let mut room = MOST_OPERANDS * 4;
                self.path.clear();
                let mut append = |values: Vec<f64>| {
                    if values.len() >= 4 {
                        self.path.extend(line(values.as_chunks::<2>().0.iter().copied().take(1 << 16)));
                    }
                };
                if kind == "Ink" {
                    if let Some(lists) = self.file.array(note.get("InkList")) {
                        for entry in lists.iter().take(4096) {
                            if room == 0 {
                                break;
                            }
                            if let Some(values) = self.file.numbers(Some(entry)) {
                                room = room.saturating_sub(values.len());
                                append(values);
                            }
                        }
                    }
                } else if let Some(values) = self.file.numbers(note.get(if kind == "Line" { "L" } else { "Vertices" }))
                {
                    append(values);
                }
                if kind == "Polygon"
                    && let Some(part) = self.path.first_mut()
                {
                    part.closed = true;
                }
                self.finish(false, ink.is_some() && self.state.width > 0., false, &Dict::default());
            }
            "FreeText" => self.note_text(note, bounds, ink.is_some(), resources),
            "Widget" => self.field(note, bounds, resources),
            _ => {}
        }
    }

    fn look(&mut self, da: Option<&Object<'a>>) -> (String, f64, Color) {
        let look = self.file.resolve(da);
        let look = look.string().map(|s| String::from_utf8_lossy(&s[..s.len().min(512)]).into_owned());
        let look = look.unwrap_or_default();
        let look: Vec<&str> = look.split_ascii_whitespace().take(64).collect();
        let (mut font, mut size, mut color) = (String::new(), 0., [0., 0., 0., 1.]);
        for (at, &word) in look.iter().enumerate() {
            let (count, space) = match word {
                "Tf" => {
                    size = look[..at].last().and_then(|v| v.parse().ok()).filter(|&v| v > 0.).unwrap_or(size);
                    let name = look[..at].iter().rev().nth(1).and_then(|v| v.strip_prefix('/'));
                    font = name.unwrap_or_default().to_owned();
                    continue;
                }
                "g" => (1, ColorSpace::Gray),
                "rg" => (3, ColorSpace::Rgb),
                "k" => (4, ColorSpace::Cmyk),
                _ => continue,
            };
            let values: Vec<f64> = look[at.saturating_sub(count)..at].iter().filter_map(|v| v.parse().ok()).collect();
            if values.len() == count {
                color = space.color(&values, &mut self.file.budget);
            }
        }
        (font, size, color)
    }

    fn string_of(&mut self, object: Option<&Object<'a>>) -> Option<String> {
        if self.file.budget.left() == 0 {
            return None;
        }
        let value = self.file.resolve(object);
        let bytes = value.string()?;
        let bytes = &bytes[..bytes.len().min(1 << 14)];
        self.file.budget.charge(bytes.len(), 16);
        Some(Replacement::decode(bytes).text)
    }

    fn note_text(&mut self, note: &Dict<'a>, bounds: PageBox, filled: bool, resources: &Dict<'a>) {
        let (_, size, color) = self.look(note.get("DA"));
        self.clip(bounds, filled);
        let Some(text) = self.string_of(note.get("Contents")) else { return };
        let size = if size > 0. { size } else { 12. };
        let block = Block { text: &text, base: "Helvetica", size, color, align: 0, wrap: true, cells: 0 };
        self.write(bounds, block, resources);
    }

    fn clip(&mut self, bounds: PageBox, filled: bool) {
        let corners = [[bounds.left, bounds.bottom], [bounds.right, bounds.bottom]];
        let top = [[bounds.right, bounds.top], [bounds.left, bounds.top]];
        self.path.clear();
        self.path.extend(line(corners.into_iter().chain(top)));
        self.waiting_clip = Some(false);
        self.finish(filled, false, false, &Dict::default());
    }

    fn inherited(&mut self, field: &Dict<'a>, key: &str) -> Option<Object<'a>> {
        let mut field = field.clone();
        for _ in 0..16 {
            if let Some(value) = field.get(key) {
                return Some(value.clone());
            }
            field = self.file.dictionary(field.get("Parent"))?;
        }
        None
    }

    fn field(&mut self, widget: &Dict<'a>, bounds: PageBox, resources: &Dict<'a>) {
        let Some(form) = self.file.root().and_then(|root| self.file.dictionary(root.get("AcroForm"))) else { return };
        self.file.budget.charge(1, 1 << 16);
        if self.file.budget.left() == 0 {
            return;
        }
        let kind = self.inherited(widget, "FT");
        let choice = match self.file.name(kind.as_ref()).as_deref() {
            Some(b"Tx") => false,
            Some(b"Ch") => true,
            _ => return,
        };
        let flags = self.inherited(widget, "Ff");
        let flags = self.file.integer(flags.as_ref()).unwrap_or(0);
        if flags & 1 << 13 != 0 {
            return;
        }
        let value = self.inherited(widget, "V");
        let text = match self.file.array(value.as_ref()) {
            Some(chosen) if choice => {
                let mut lines = Vec::new();
                for entry in chosen.iter().take(256) {
                    lines.extend(self.shown_choice(widget, entry));
                }
                lines.join("\n")
            }
            _ if choice => value.and_then(|v| self.shown_choice(widget, &v)).unwrap_or_default(),
            _ => self.string_of(value.as_ref()).unwrap_or_default(),
        };
        if text.is_empty() {
            return;
        }
        let da = self.inherited(widget, "DA").or_else(|| form.get("DA").cloned());
        let (font, size, color) = self.look(da.as_ref());
        let named = self
            .file
            .dictionary(form.get("DR"))
            .and_then(|all| self.file.dictionary(all.get("Font")))
            .and_then(|fonts| self.file.dictionary(fonts.get(&font)))
            .and_then(|font| self.file.name(font.get("BaseFont")))
            .map(|name| name.text().to_owned())
            .unwrap_or_default();
        let base = ["Helvetica", "Arial", "Times", "Courier"].iter().any(|known| named.contains(known));
        let align = self.inherited(widget, "Q").or_else(|| form.get("Q").cloned());
        let align = self.file.integer(align.as_ref()).unwrap_or(0);
        let wrap = if choice { flags & 1 << 17 == 0 } else { flags & 1 << 12 != 0 };
        let most = self.inherited(widget, "MaxLen");
        let most = self.file.integer(most.as_ref()).unwrap_or(0).clamp(0, 4096) as usize;
        let comb = !choice && flags & (1 << 12 | 1 << 20 | 1 << 24) == 1 << 24;
        let cells = if comb { most } else { 0 };
        self.clip(bounds, false);
        let base = if base { &named } else { "Helvetica" };
        let block = Block { text: &text, base, size, color, align, wrap, cells };
        self.write(bounds, block, resources);
    }

    fn shown_choice(&mut self, widget: &Dict<'a>, value: &Object<'a>) -> Option<String> {
        let value = self.string_of(Some(value))?;
        let options = self.inherited(widget, "Opt");
        for option in self.file.array(options.as_ref()).iter().flat_map(|all| all.iter()).take(1024) {
            self.file.budget.charge(1, 256);
            if self.file.budget.left() == 0 {
                return None;
            }
            if let Some(pair) = self.file.array(Some(option))
                && let [export, shown] = &pair[..]
                && self.string_of(Some(export)).as_ref() == Some(&value)
            {
                return self.string_of(Some(shown));
            }
        }
        Some(value)
    }

    fn write(&mut self, bounds: PageBox, block: Block<'_>, resources: &Dict<'a>) {
        let ends = if block.wrap { "\n" } else { " " };
        let text = block.text.replace("\r\n", "\n").replace('\r', "\n").replace('\n', ends);
        let text: Vec<char> =
            text.chars().take(1 << 14).map(|c| if matches!(c, '\t' | '\u{a0}') { ' ' } else { c }).collect();
        self.file.budget.charge(text.len(), 256);
        let mut table: Vec<Option<char>> = WINDOWS.to_vec();
        let mut used = [false; 256];
        for c in &text {
            if let Some(code) = WINDOWS.iter().position(|w| w.as_ref() == Some(c)) {
                used[code] = true;
            }
        }
        let mut free = (1..256).filter(|&code| !used[code]);
        let mut differences = Vec::new();
        for &c in &text {
            if c != '\n'
                && !table.contains(&Some(c))
                && let Some(code) = free.next()
            {
                table[code] = Some(c);
                let glyph = if c > '\u{ffff}' { format!("u{:X}", c as u32) } else { format!("uni{:04X}", c as u32) };
                differences.push(Object::Number(code as f64));
                differences.push(Object::Name(Bytes::owned(glyph.into_bytes())));
            }
        }
        let key = |text: &'static str| Bytes::new(text.as_bytes());
        let name = |text: &str| Object::Name(Bytes::owned(text.as_bytes().to_vec()));
        let encoding = Object::Dictionary(Dict::new(vec![
            (key("BaseEncoding"), name("WinAnsiEncoding")),
            (key("Differences"), Object::Array(differences.into())),
        ]));
        let font = Object::Dictionary(Dict::new(vec![
            (key("Subtype"), name("Type1")),
            (key("BaseFont"), name(block.base)),
            (key("Encoding"), encoding),
        ]));
        let Some(face) = self.font(&font) else { return };
        let lines: Vec<Vec<u8>> = text
            .split(|&c| c == '\n')
            .take(1024)
            .map(|line| {
                line.iter().filter_map(|&c| table.iter().position(|&w| w == Some(c))).map(|c| c as u8).collect()
            })
            .collect();
        let advance = |painter: &mut Self, code: u8| {
            face.borrow_mut().letter(&[code], &mut 0, &mut painter.file.budget).map_or(0., |l| l.advance)
        };
        let mut size = block.size;
        if size <= 0. {
            size = if block.wrap { 12. } else { ((bounds.height() - 2.) / 1.37).clamp(4., 18.) };
            let width: f64 = lines.first().map_or(0., |line| line.iter().map(|&code| advance(self, code)).sum());
            if !block.wrap && block.cells == 0 && width * size > bounds.width() - 4. {
                size = ((bounds.width() - 4.) / width).max(4.);
            }
        }
        self.state.fill.color = block.color;
        self.state.font = Some(face.clone());
        self.state.size = size;
        let pad = (size * 0.2).min(2.);
        let room = bounds.width() - 2. * pad;
        let shift = |width: f64| match block.align {
            1 => (room - width).max(0.) / 2.,
            2 => (room - width).max(0.),
            _ => 0.,
        };
        let mut baseline = if block.wrap {
            bounds.top - pad - size * 0.8
        } else {
            bounds.bottom + (bounds.height() - size * 0.72) / 2.
        };
        if block.cells > 0 {
            let cell = bounds.width() / block.cells as f64;
            let line = lines.first().map_or(&[][..], |line| &line[..line.len().min(block.cells)]);
            let first = match block.align {
                1 => (block.cells - line.len()) / 2,
                2 => block.cells - line.len(),
                _ => 0,
            };
            for (at, &code) in (first..).zip(line) {
                let x = bounds.left + cell * at as f64 + (cell - advance(self, code) * size) / 2.;
                self.text = Matrix([1., 0., 0., 1., x, baseline]);
                self.show(Some(&[code]), resources);
            }
            return;
        }
        for line in &lines {
            let mut rest = &line[..];
            loop {
                let (mut end, mut width, mut space) = (0, 0., None);
                while let Some(&code) = rest.get(end) {
                    let next = advance(self, code) * size;
                    if block.wrap && width + next > room && end > 0 {
                        break;
                    }
                    if code == b' ' {
                        space = Some((end, width));
                    }
                    width += next;
                    end += 1;
                }
                if rest.get(end).is_some_and(|&code| code != b' ')
                    && let Some((at, before)) = space.filter(|&(at, _)| at > 0)
                {
                    (end, width) = (at, before);
                }
                if baseline + size < bounds.bottom || self.file.budget.left() == 0 {
                    return;
                }
                self.text = Matrix([1., 0., 0., 1., bounds.left + pad + shift(width), baseline]);
                self.show(Some(&rest[..end]), resources);
                baseline -= size * 1.15;
                rest = rest[end..].trim_ascii_start();
                if rest.is_empty() {
                    break;
                }
            }
        }
    }
}
