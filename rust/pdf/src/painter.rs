mod annotations;
mod images;
mod paint;
mod paths;
mod forms;
mod text;

pub(crate) use images::Stencils;

use crate::{
    Bytes, Dict, File, Lexer, Object, Page, PageBox, Reference, Stream,
    canvas::{Canvas, Clip, Contour, Sheet},
    color::{Color, ColorSpace},
    font::{Font, FontSource, Fonts},
    matrix::Matrix,
};
use path_raster::{Blend, Contours, Point};
use std::{
    cell::RefCell,
    collections::{HashMap, HashSet},
    mem,
    rc::Rc,
};

const DEEPEST: usize = 24;
const MOST_CONTOURS: usize = 1 << 20;
const MOST_OPERANDS: usize = 1 << 17;
type Face<'a> = Rc<RefCell<Font<'a>>>;
type Transfer = [[u8; 256]; 3];

#[derive(Clone)]
struct Ink<'a> {
    space: Rc<ColorSpace<'a>>,
    color: Color,
    pattern: Option<Object<'a>>,
}

impl<'a> Ink<'a> {
    fn new(space: ColorSpace<'a>, color: Color) -> Self {
        Self { space: Rc::new(space), color, pattern: None }
    }
}

#[derive(Clone)]
struct State<'a> {
    matrix: Matrix,
    clip: Clip,
    fill: Ink<'a>,
    stroke: Ink<'a>,
    fill_alpha: f32,
    stroke_alpha: f32,
    blend: Blend,
    mask: Option<Sheet>,
    transfer: Option<Rc<Transfer>>,
    width: f64,
    cap: i32,
    join: i32,
    miter: f64,
    dash: Rc<[f64]>,
    phase: f64,
    font: Option<Face<'a>>,
    size: f64,
    spacing: f64,
    word_spacing: f64,
    stretch: f64,
    leading: f64,
    rise: f64,
    mode: u8,
}

impl State<'_> {
    fn new(matrix: Matrix, clip: Clip) -> Self {
        let black = Ink::new(ColorSpace::Gray, [0., 0., 0., 1.]);
        Self {
            matrix,
            clip,
            fill: black.clone(),
            stroke: black,
            fill_alpha: 1.,
            stroke_alpha: 1.,
            blend: Blend::Normal,
            mask: None,
            transfer: None,
            width: 1.,
            cap: 0,
            join: 0,
            miter: 10.,
            dash: Rc::default(),
            phase: 0.,
            font: None,
            size: 0.,
            spacing: 0.,
            word_spacing: 0.,
            stretch: 1.,
            leading: 0.,
            rise: 0.,
            mode: 0,
        }
    }
}

pub(crate) struct Painter<'f, 'a> {
    pub(crate) file: &'f mut File<'a>,
    pub(crate) canvas: Canvas,
    source: &'a dyn FontSource,
    systems: Fonts<'a>,
    fonts: Rc<HashMap<Reference, Face<'a>>>,
    pictures: images::Pictures,
    text_only: bool,
    state: State<'a>,
    saved: Vec<State<'a>>,
    path: Vec<Contour>,
    place: Point,
    waiting_clip: Option<bool>,
    text: Matrix,
    line: Matrix,
    text_clip: Contours,
    text_points: usize,
    base: Matrix,
    tint: Option<paint::Tint<'a>>,
    curves: Option<([Reference; 3], Rc<Transfer>)>,
    depth: usize,
    inked: bool,
    pub(crate) on_paper: bool,
    pub(crate) needs_layer: bool,
    hidden: usize,
    marks: Rc<Vec<bool>>,
    open_forms: HashSet<Reference>,
    hidden_groups: Option<HashSet<Reference>>,
    pub(crate) string: String,
    last: Option<text::Piece>,
    actual: Option<text::Replacement>,
    units: usize,
}

fn named<'a>(file: &mut File<'a>, resources: &Dict<'a>, kind: &str, value: Option<&Object<'a>>) -> Option<Object<'a>> {
    let key = value?.name()?;
    file.dictionary(resources.get(kind))?.get(key).cloned()
}

fn number(values: &[Object<'_>], index: usize) -> f64 {
    values.get(index).and_then(Object::number).filter(|x| x.is_finite()).unwrap_or(0.).clamp(-1e12, 1e12)
}
fn transform(values: &[Object<'_>]) -> Matrix {
    Matrix(std::array::from_fn(|i| number(values, i)))
}
fn point(values: &[Object<'_>], i: usize) -> Point {
    [number(values, i), number(values, i + 1)]
}
fn polygon(points: impl IntoIterator<Item = Point>) -> Contours {
    let mut result = Contours::new();
    result.push(points);
    result
}

impl<'f, 'a> Painter<'f, 'a> {
    pub(crate) fn new(
        file: &'f mut File<'a>,
        canvas: Canvas,
        matrix: Matrix,
        text_only: bool,
        source: &'a dyn FontSource,
    ) -> Self {
        let state = State::new(matrix, canvas.whole());
        Self {
            file,
            canvas,
            source,
            systems: {
                let mut systems = Fonts::new(source);
                systems.text_only = text_only;
                systems
            },
            fonts: Rc::default(),
            pictures: images::Pictures::default(),
            text_only,
            state,
            saved: Vec::new(),
            path: Vec::new(),
            place: [0.; 2],
            waiting_clip: None,
            text: Matrix::default(),
            line: Matrix::default(),
            text_clip: Contours::new(),
            text_points: 0,
            base: matrix,
            tint: None,
            curves: None,
            depth: 0,
            inked: false,
            on_paper: false,
            needs_layer: false,
            hidden: 0,
            marks: Rc::default(),
            open_forms: HashSet::new(),
            hidden_groups: None,
            string: String::new(),
            last: None,
            actual: None,
            units: 0,
        }
    }

    pub(crate) fn draw(&mut self, page: &Page<'a>) {
        let content = page.dictionary.get("Contents");
        let contents = self.file.array(content).unwrap_or_else(|| Rc::from([content.cloned().unwrap_or_default()]));
        let mut bytes = Vec::new();
        for part in contents.iter() {
            if bytes.len() >= 1 << 27 {
                break;
            }
            if let Some(s) = self.file.stream(Some(part))
                && let Some(data) = self.file.data(&s)
            {
                bytes.extend_from_slice(&data);
                bytes.push(10);
            }
        }
        let start = self.state.clone();
        self.run(Bytes::owned(bytes), &page.resources);
        self.state = start.clone();
        self.saved.clear();
        if let Some(notes) = self.file.array(page.dictionary.get("Annots")) {
            self.annotations(&notes, &start, page.turns, &page.resources);
        }
    }

    fn hidden_groups(&mut self) -> HashSet<Reference> {
        let Some(properties) = self.file.root().and_then(|root| self.file.dictionary(root.get("OCProperties"))) else {
            return HashSet::new();
        };
        let Some(settings) = self.file.dictionary(properties.get("D")) else { return HashSet::new() };
        let mut groups = references(self.file.array(settings.get("OFF")));
        if self.file.name(settings.get("BaseState")).as_deref() == Some(b"OFF") {
            let found = self.file.root().and_then(|root| self.file.dictionary(root.get("OCProperties")));
            groups = references(self.file.array(found.as_ref().and_then(|p| p.get("OCGs"))));
            for r in references(self.file.array(settings.get("ON"))) {
                groups.remove(&r);
            }
        }
        groups
    }

    fn is_hidden(&mut self, object: Option<&Object<'a>>) -> bool {
        let Some(object) = object else { return false };
        if self.hidden_groups.is_none() {
            self.hidden_groups = Some(self.hidden_groups());
        }
        let Some(hidden) = &self.hidden_groups else { return false };
        if object.reference().is_some_and(|r| hidden.contains(&r)) {
            return true;
        }
        let Some(values) = self.file.dictionary(Some(object)) else { return false };
        if self.file.name(values.get("Type")).as_deref() != Some(b"OCMD") {
            return false;
        }
        if let Some(rule) = values.get("VE")
            && let Some(shown) = is_shown(rule, hidden, self.file, 0)
        {
            return !shown;
        }
        let value = values.get("OCGs");
        let groups = self.file.array(value).unwrap_or_else(|| Rc::from([value.cloned().unwrap_or_default()]));
        let mut members = groups.iter().filter_map(Object::reference).peekable();
        if members.peek().is_none() {
            return false;
        }
        match self.file.name(values.get("P")).as_deref() {
            Some(b"AllOn") => members.any(|r| hidden.contains(&r)),
            Some(b"AnyOff") => !members.any(|r| hidden.contains(&r)),
            Some(b"AllOff") => !members.all(|r| hidden.contains(&r)),
            _ => members.all(|r| hidden.contains(&r)),
        }
    }

    fn run(&mut self, bytes: Bytes<'a>, resources: &Dict<'a>) {
        if self.depth >= DEEPEST || !self.file.budget.charge(bytes.len(), 4) {
            return;
        }
        self.depth += 1;
        let floor = self.saved.len();
        let outer = (
            mem::take(&mut self.path),
            self.place,
            self.waiting_clip.take(),
            self.text,
            self.line,
            self.hidden,
            self.marks.clone(),
        );
        let mut lexer = Lexer::from_bytes(bytes.clone(), false);
        let mut values = Vec::new();
        let mut start = 0;
        while let Some(object) = lexer.next() {
            let Some(word) = object.word() else {
                if lexer.made.saturating_sub(start) > MOST_OPERANDS {
                    values.clear();
                } else {
                    values.push(object);
                }
                if values.len() > 512 {
                    values.drain(..256);
                }
                continue;
            };
            if self.needs_layer || !self.file.budget.spend(512) {
                break;
            }
            match word {
                "BI" => self.inline(&mut lexer, &bytes, resources),
                "Q" => {
                    if self.saved.len() > floor
                        && let Some(state) = self.saved.pop()
                    {
                        self.state = state;
                    }
                }
                _ => self.perform(word, &values, resources),
            }
            values.clear();
            start = lexer.made;
        }
        self.depth -= 1;
        if self.saved.len() > floor {
            self.state = self.saved.swap_remove(floor);
            self.saved.truncate(floor);
        }
        (self.path, self.place, self.waiting_clip, self.text, self.line, self.hidden, self.marks) = outer;
    }

    fn perform(&mut self, word: &str, v: &[Object<'a>], resources: &Dict<'a>) {
        let n = |i| number(v, i);
        let p = |i| point(v, i);
        match word {
            "q" => {
                if self.saved.len() < 512 {
                    self.saved.push(self.state.clone());
                }
            }
            "cm" if v.len() >= 6 => self.state.matrix = transform(v) * self.state.matrix,
            "w" => self.state.width = n(0).abs(),
            "J" => self.state.cap = n(0).clamp(0., 2.) as i32,
            "j" => self.state.join = n(0).clamp(0., 2.) as i32,
            "M" => self.state.miter = n(0).max(1.),
            "d" => {
                if let Some(Object::Array(list)) = v.first() {
                    let dash: Rc<[f64]> = list.iter().take(64).map(|o| o.number().unwrap_or(0.).abs()).collect();
                    self.state.dash = if dash.iter().sum::<f64>() > 0. { dash } else { Rc::default() };
                    self.state.phase = n(1);
                }
            }
            "gs" => {
                let item = named(self.file, resources, "ExtGState", v.last());
                if let Some(look) = self.file.dictionary(item.as_ref()) {
                    self.apply(&look, resources);
                }
            }
            "m" => {
                self.place = p(0);
                if self.path.len() < MOST_CONTOURS {
                    self.path.push(Contour::new(self.place));
                }
            }
            "l" => {
                self.place = p(0);
                if self.path.is_empty() {
                    self.path.push(Contour::new(self.place));
                } else {
                    self.reopen();
                    if let Some(last) = self.path.last_mut() {
                        last.line(self.place);
                    }
                }
            }
            "c" => self.curve(p(0), p(2), p(4)),
            "v" => self.curve(self.place, p(0), p(2)),
            "y" => self.curve(p(0), p(2), p(2)),
            "h" => {
                if let Some(last) = self.path.last_mut() {
                    last.closed = true;
                    self.place = last.points[0];
                }
            }
            "re" => {
                let [x, y] = p(0);
                let [w, h] = p(2);
                if self.path.len() < MOST_CONTOURS {
                    let mut rect = Contour::new([x, y]);
                    rect.line([x + w, y + 0.]);
                    rect.line([x + w, y + h]);
                    rect.line([x + 0., y + h]);
                    rect.closed = true;
                    self.path.push(rect);
                }
                self.place = [x, y];
            }
            "S" | "s" | "f" | "F" | "f*" | "B" | "B*" | "b" | "b*" | "n" => {
                if (word == "s" || word.starts_with('b'))
                    && let Some(last) = self.path.last_mut()
                {
                    last.closed = true;
                }
                let first = word.as_bytes()[0];
                self.finish(b"fFBb".contains(&first), b"SsBb".contains(&first), word.ends_with('*'), resources);
            }
            "W" | "W*" => self.waiting_clip = Some(word == "W*"),
            "CS" | "cs" | "SC" | "SCN" | "sc" | "scn" | "G" | "RG" | "K" | "g" | "rg" | "k" if !self.inked => {
                self.color(word, v, resources)
            }
            "sh" if self.hidden == 0 && !self.text_only => {
                let object = named(self.file, resources, "Shading", v.last());
                self.shade(object.as_ref(), resources);
            }
            "Do" if self.hidden == 0 => {
                let Some(o) = named(self.file, resources, "XObject", v.last()) else { return };
                let Some(s) = self.file.stream(Some(&o)) else { return };
                if self.is_hidden(s.dictionary.get("OC")) {
                    return;
                }
                match self.file.name(s.dictionary.get("Subtype")).as_deref() {
                    Some(b"Form") => self.form(&s, o.reference(), resources),
                    Some(b"Image") if !self.text_only => self.image(&s, o.reference(), resources),
                    _ => {}
                }
            }
            "BMC" | "BDC" => {
                let off = if word == "BDC" && v.first().and_then(Object::name) == Some("OC") {
                    let item = named(self.file, resources, "Properties", v.last());
                    self.is_hidden(item.as_ref())
                } else {
                    false
                };
                Rc::make_mut(&mut self.marks).push(off);
                self.hidden += usize::from(off);
                if self.text_only && word == "BDC" && self.actual.is_none() {
                    let details = match v.last() {
                        Some(Object::Name(_)) => named(self.file, resources, "Properties", v.last()),
                        other => other.cloned(),
                    };
                    let text = self.file.dictionary(details.as_ref()).and_then(|d| {
                        let value = self.file.resolve(d.get("ActualText"));
                        value.string().map(text::Replacement::decode)
                    });
                    if self.file.budget.spend(text.as_ref().map_or(0, |t| t.text.len())) {
                        self.actual = text.map(|t| t.at(self.marks.len()));
                    }
                }
            }
            "EMC" => {
                if !self.marks.is_empty() && Rc::make_mut(&mut self.marks).pop() == Some(true) {
                    self.hidden -= 1;
                }
                if self.actual.as_ref().is_some_and(|actual| actual.depth > self.marks.len()) {
                    self.actual = None;
                }
            }
            "d1" => {
                self.inked = true;
                self.state.stroke = self.state.fill.clone();
            }
            _ => self.text_operator(word, v, resources),
        }
    }

    fn apply(&mut self, look: &Dict<'a>, resources: &Dict<'a>) {
        self.file.budget.charge(look.pairs().len(), 64);
        for (key, object) in look.pairs() {
            let value = self.file.resolve(Some(object));
            match key.text() {
                "LW" => self.state.width = value.number().unwrap_or(self.state.width).abs(),
                "LC" => self.state.cap = value.number().unwrap_or(0.).clamp(0., 2.) as i32,
                "LJ" => self.state.join = value.number().unwrap_or(0.).clamp(0., 2.) as i32,
                "ML" => self.state.miter = value.number().unwrap_or(10.).max(1.),
                "D" => {
                    if let Some(pair) = self.file.array(Some(&value))
                        && pair.len() == 2
                        && let Some(dash) = self.file.numbers(pair.first())
                    {
                        self.state.dash = if dash.iter().any(|&x| x > 0.) {
                            dash.into_iter().take(64).map(f64::abs).collect()
                        } else {
                            Rc::default()
                        };
                        self.state.phase = self.file.number(pair.get(1)).unwrap_or(0.);
                    }
                }
                "Font" => {
                    if let Some(pair) = self.file.array(Some(&value))
                        && pair.len() == 2
                    {
                        self.state.font = self.font(&pair[0]);
                        self.state.size = self.file.number(pair.get(1)).unwrap_or(0.);
                    }
                }
                "CA" => self.state.stroke_alpha = value.number().unwrap_or(1.).clamp(0., 1.) as f32,
                "ca" => self.state.fill_alpha = value.number().unwrap_or(1.).clamp(0., 1.) as f32,
                "BM" => {
                    let blend = if let Some(name) = value.name() {
                        Blend::named(name)
                    } else {
                        self.file.array(Some(&value)).and_then(|list| {
                            let names: Vec<_> = list.iter().filter_map(|o| self.file.name(Some(o))).collect();
                            names.iter().find_map(|s| Blend::named(s.text()))
                        })
                    };
                    self.state.blend = blend.unwrap_or_default();
                    self.needs_layer |= self.on_paper
                        && !self.canvas.has_layers()
                        && !matches!(self.state.blend, Blend::Normal | Blend::Multiply | Blend::Darken);
                }
                "SMask" if !self.text_only => {
                    self.state.mask = self.file.dictionary(Some(&value)).and_then(|d| self.soft_mask(&d, resources))
                }
                _ => {}
            }
        }
        if !self.text_only
            && let Some(object) = look.get("TR2").or_else(|| look.get("TR"))
        {
            self.state.transfer = self.transfer(object);
        }
    }
}

fn is_shown<'a>(rule: &Object<'a>, hidden: &HashSet<Reference>, file: &mut File<'a>, depth: usize) -> Option<bool> {
    if depth >= DEEPEST || !file.budget.spend(64) {
        return None;
    }
    let Some(parts) = file.array(Some(rule)) else {
        file.dictionary(Some(rule))?;
        return rule.reference().map(|r| !hidden.contains(&r));
    };
    let (word, parts) = parts.split_first()?;
    let word = file.name(Some(word))?;
    let mut parts = parts.iter().filter_map(|part| is_shown(part, hidden, file, depth + 1));
    match &*word {
        b"And" => Some(parts.all(|shown| shown)),
        b"Or" => Some(parts.any(|shown| shown)),
        b"Not" => parts.next().map(|shown| !shown),
        _ => None,
    }
}

fn references(list: Option<Rc<[Object<'_>]>>) -> HashSet<Reference> {
    list.iter().flat_map(|v| v.iter()).filter_map(Object::reference).collect()
}
