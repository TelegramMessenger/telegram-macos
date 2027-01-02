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
            _ => {}
        }
    }

    fn note_text(&mut self, note: &Dict<'a>, bounds: PageBox, filled: bool, resources: &Dict<'a>) {
        let look =
            self.file.resolve(note.get("DA")).string().map(String::from_utf8_lossy).unwrap_or_default().into_owned();
        let look: Vec<&str> = look.split_ascii_whitespace().take(64).collect();
        let (mut size, mut color) = (12., [0., 0., 0., 1.]);
        for (at, &word) in look.iter().enumerate() {
            let (count, space) = match word {
                "Tf" => {
                    size = look[..at].last().and_then(|v| v.parse().ok()).filter(|&v| v > 0.).unwrap_or(size);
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
        let corners = [[bounds.left, bounds.bottom], [bounds.right, bounds.bottom]];
        let top = [[bounds.right, bounds.top], [bounds.left, bounds.top]];
        self.path.clear();
        self.path.extend(line(corners.into_iter().chain(top)));
        self.waiting_clip = Some(false);
        self.finish(filled, false, false, &Dict::default());

        let name = |text: &'static [u8]| Object::Name(Bytes::new(text));
        let helvetica = Object::Dictionary(Dict::new(vec![
            (Bytes::new(b"Subtype"), name(b"Type1")),
            (Bytes::new(b"BaseFont"), name(b"Helvetica")),
            (Bytes::new(b"Encoding"), name(b"WinAnsiEncoding")),
        ]));
        let Some(face) = self.font(&helvetica) else { return };
        let contents = self.file.resolve(note.get("Contents"));
        let Some(contents) = contents.string().map(Replacement::decode) else { return };
        self.state.fill.color = color;
        self.state.font = Some(face.clone());
        self.state.size = size;
        let pad = (size * 0.2).min(2.);
        let room = bounds.width() - 2. * pad;
        let mut baseline = bounds.top - pad - size * 0.8;
        for text in contents.text.split(['\r', '\n']).take(1024) {
            let codes: Vec<u8> = text
                .chars()
                .take(4096)
                .filter_map(|c| {
                    let c = if matches!(c, '\t' | '\u{a0}') { ' ' } else { c };
                    WINDOWS.iter().position(|&w| w == Some(c)).map(|code| code as u8)
                })
                .collect();
            let mut rest = &codes[..];
            loop {
                let (mut end, mut width, mut space) = (0, 0., None);
                while let Some(&code) = rest.get(end) {
                    let letter = face.borrow_mut().letter(&[code], &mut 0, &mut self.file.budget);
                    width += letter.map_or(0., |l| l.advance) * size;
                    if width > room && end > 0 {
                        break;
                    }
                    if code == b' ' {
                        space = Some(end);
                    }
                    end += 1;
                }
                if rest.get(end).is_some_and(|&code| code != b' ') {
                    end = space.filter(|&at| at > 0).unwrap_or(end);
                }
                if baseline + size < bounds.bottom || self.file.budget.left() == 0 {
                    return;
                }
                self.text = Matrix([1., 0., 0., 1., bounds.left + pad, baseline]);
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
