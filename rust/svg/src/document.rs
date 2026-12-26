use crate::bounds::Bounds;
use crate::line::{Lines, Path};
use crate::matrix::Matrix;
use crate::memory::{Error, Memory};
use crate::number::{Reach, next_number, next_path_item, next_value, number, pixels, starts_number};
use crate::pen::Pen;
use crate::scan::{byte, contains, find_byte, is_separator, is_space, prefix, skip, skip_back, skip_spaces};
use std::collections::HashMap;
use std::ops::Range;

const BYTES_OF_THE_READER: usize = 40_056;
const BYTES_OF_A_SHAPE: usize = 184;
const BYTES_OF_A_GRADIENT: usize = 224;
const BYTES_OF_A_STOP: usize = 8;
const BYTES_OF_A_PAINT: usize = 40;
const DEPTH: usize = 127;
const MOST_ATTRIBUTES: usize = 127;
const MOST_REFERENCES: usize = 64;
const LONGEST_ID: usize = 63;
const LONGEST_DECLARATION: usize = 511;
const KAPPA: f32 = 0.552_284_8;

type Attribute<'a> = (&'a [u8], &'a [u8]);

#[derive(Clone, Debug, PartialEq)]
pub struct Shape {
    pub paths: Range<usize>,
    pub opacity: f32,
    pub stroke_width: f32,
    pub miter_limit: f32,
    pub cap: u8,
    pub join: u8,
    pub has_fill: bool,
    pub has_stroke: bool,
    pub is_even_odd: bool,
}

pub struct Document {
    pub width: f32,
    pub height: f32,
    pub shapes: Vec<Shape>,
    pub paths: Vec<Path>,
    pub points: Vec<f32>,
}

impl Document {
    pub fn read(text: &[u8], limit: Option<usize>) -> Result<Self, Error> {
        let mut memory = Memory::for_document(limit);
        memory.take(BYTES_OF_THE_READER)?;
        let mut reader = Reader::new(memory);
        let text = &text[..find_byte(text, 0, 0).unwrap_or(text.len())];
        let mut index = 0;
        while let Some(open) = find_byte(text, index, b'<')
            && let Some(end) = find_byte(text, open, b'>')
        {
            reader.element(&text[open + 1..end])?;
            index = end + 1;
        }
        Ok(reader.finish())
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Paint<'a> {
    None,
    Color,
    Gradient(&'a [u8]),
}

impl<'a> Paint<'a> {
    fn parse(value: &'a [u8]) -> Self {
        if value == b"none" {
            return Self::None;
        }
        let Some(link) = value.strip_prefix(b"url(") else {
            return Self::Color;
        };
        let link = link.strip_prefix(b"#").unwrap_or(link);
        let end = find_byte(link, 0, b')').unwrap_or(link.len());
        Self::Gradient(prefix(&link[..end], LONGEST_ID))
    }
}

#[derive(Clone, Copy)]
struct Style<'a> {
    matrix: Matrix,
    fill: Paint<'a>,
    stroke: Paint<'a>,
    opacity: f32,
    stroke_width: f32,
    miter_limit: f32,
    font_size: f32,
    cap: u8,
    join: u8,
    is_even_odd: bool,
    is_visible: bool,
}

impl Style<'_> {
    const FIRST: Self = Self {
        matrix: Matrix::IDENTITY,
        fill: Paint::Color,
        stroke: Paint::None,
        opacity: 1.0,
        stroke_width: 1.0,
        miter_limit: 4.0,
        font_size: 0.0,
        cap: 0,
        join: 0,
        is_even_odd: false,
        is_visible: true,
    };
}

struct Gradient<'a> {
    reference: Option<&'a [u8]>,
    stops: usize,
}

#[derive(Clone, Copy, Default)]
struct View {
    x: f32,
    y: f32,
    width: f32,
    height: f32,
}

impl View {
    fn across(&self) -> Reach {
        Reach { origin: self.x, length: self.width }
    }

    fn down(&self) -> Reach {
        Reach { origin: self.y, length: self.height }
    }

    fn diagonal(&self) -> Reach {
        Reach::of((self.width * self.width + self.height * self.height).sqrt() / 2f32.sqrt())
    }
}

#[derive(Default)]
struct Align {
    x: usize,
    y: usize,
    is_uniform: bool,
    fills: bool,
}

struct Reader<'a> {
    width: f32,
    height: f32,
    view: View,
    align: Align,
    style: Style<'a>,
    outer: Vec<Style<'a>>,
    attributes: Vec<Attribute<'a>>,
    gradients: Vec<Gradient<'a>>,
    gradient_of_id: HashMap<&'a [u8], usize>,
    is_in_definitions: bool,
    shapes: Vec<Shape>,
    lines: Lines,
}

impl<'a> Reader<'a> {
    fn new(memory: Memory) -> Self {
        Self {
            width: 0.0,
            height: 0.0,
            view: View::default(),
            align: Align::default(),
            style: Style::FIRST,
            outer: Vec::new(),
            attributes: Vec::new(),
            gradients: Vec::new(),
            gradient_of_id: HashMap::new(),
            is_in_definitions: false,
            shapes: Vec::new(),
            lines: Lines::new(memory),
        }
    }

    fn element(&mut self, text: &'a [u8]) -> Result<(), Error> {
        let mut index = skip_spaces(text, 0);
        let is_end = byte(text, index) == b'/';
        index += usize::from(is_end);
        let start = index;
        index = skip(text, index, |byte| !is_space(byte));
        let name = &text[start..index];
        if is_end {
            self.close(name);
            return Ok(());
        }
        let Some(kind) = Kind::of(name) else {
            return Ok(());
        };
        let is_ignored = self.is_in_definitions && !matches!(kind, Kind::Gradient | Kind::Stop);
        if is_ignored && !matches!(kind, Kind::Group | Kind::Definitions) {
            return Ok(());
        }
        let mut attributes = std::mem::take(&mut self.attributes);
        attributes.clear();
        let closes = read_attributes(text, index + 1, &mut attributes);
        if !is_ignored {
            self.open(kind, &attributes)?;
        }
        self.attributes = attributes;
        if closes {
            self.close(name);
        }
        Ok(())
    }

    fn open(&mut self, kind: Kind, attributes: &[Attribute<'a>]) -> Result<(), Error> {
        match kind {
            Kind::Gradient => return self.gradient(attributes),
            Kind::Stop => return self.stop(attributes),
            Kind::Definitions => self.is_in_definitions = true,
            Kind::Canvas => self.canvas(attributes),
            Kind::Group => {
                self.push();
                self.apply_all(attributes);
            }
            Kind::Shape(shape) => {
                self.push();
                self.apply_all(attributes);
                match shape {
                    Outline::Path => self.path(attributes),
                    Outline::Rect => self.rect(attributes),
                    Outline::Circle => self.circle(attributes),
                    Outline::Ellipse => self.ellipse(attributes),
                    Outline::Line => self.line(attributes),
                    Outline::Polyline => self.polygon(attributes, false),
                    Outline::Polygon => self.polygon(attributes, true),
                }?;
                self.pop();
            }
        }
        Ok(())
    }

    fn close(&mut self, name: &[u8]) {
        match name {
            b"g" => self.pop(),
            b"defs" => self.is_in_definitions = false,
            _ => {}
        }
    }

    fn push(&mut self) {
        if self.outer.len() < DEPTH {
            self.outer.push(self.style);
        }
    }

    fn pop(&mut self) {
        if let Some(style) = self.outer.pop() {
            self.style = style;
        }
    }

    fn pixels(&self, value: &[u8], reach: Reach) -> f32 {
        pixels(value, self.style.font_size, reach)
    }

    fn apply_all(&mut self, attributes: &[Attribute<'a>]) {
        for &(name, value) in attributes {
            self.apply(name, value);
        }
    }

    fn apply(&mut self, name: &[u8], value: &'a [u8]) {
        match name {
            b"style" => self.declarations(value),
            b"display" => self.style.is_visible &= value != b"none",
            b"fill" => self.style.fill = Paint::parse(value),
            b"stroke" => self.style.stroke = Paint::parse(value),
            b"opacity" => self.style.opacity = clamped(number(value) as f32, 1.0),
            b"stroke-width" => self.style.stroke_width = self.pixels(value, self.view.diagonal()),
            b"stroke-linecap" => self.style.cap = choice(value, [b"round", b"square"]),
            b"stroke-linejoin" => self.style.join = choice(value, [b"round", b"bevel"]),
            b"stroke-miterlimit" => {
                self.style.miter_limit = clamped(number(value) as f32, f32::INFINITY);
            }
            b"fill-rule" => self.style.is_even_odd = value == b"evenodd",
            b"font-size" => self.style.font_size = self.pixels(value, self.view.diagonal()),
            b"transform" => {
                self.style.matrix = Matrix::parse(value).followed_by(&self.style.matrix);
            }
            _ => {}
        }
    }

    fn declarations(&mut self, text: &'a [u8]) {
        let is_gap = |byte| is_space(byte) || byte == b':';
        let mut index = 0;
        while index < text.len() {
            let start = skip_spaces(text, index);
            let stop = find_byte(text, start, b';').unwrap_or(text.len());
            index = stop + 1;
            let end = skip_back(text, start, stop, is_space);
            let part = &text[..end];
            let colon = find_byte(part, start, b':').unwrap_or(end);
            if colon == end && byte(text, end) == b';' {
                continue;
            }
            let name = &part[start..skip_back(part, start, colon, is_gap)];
            let value = &part[skip(part, colon, is_gap)..];
            self.apply(prefix(name, LONGEST_DECLARATION), prefix(value, LONGEST_DECLARATION));
        }
    }

    fn gradient(&mut self, attributes: &[Attribute<'a>]) -> Result<(), Error> {
        self.lines.memory.take(BYTES_OF_A_GRADIENT)?;
        let mut id: &[u8] = &[];
        let mut reference: Option<&[u8]> = Some(&[]);
        for &(name, value) in attributes {
            match name {
                b"id" => id = prefix(value, LONGEST_ID),
                b"xlink:href" => {
                    reference = value.get(1..).map(|link| prefix(link, LONGEST_ID - 1));
                }
                _ => self.apply(name, value),
            }
        }
        self.gradient_of_id.insert(id, self.gradients.len());
        self.gradients.push(Gradient { reference, stops: 0 });
        Ok(())
    }

    fn stop(&mut self, attributes: &[Attribute<'a>]) -> Result<(), Error> {
        self.apply_all(attributes);
        if let Some(last) = self.gradients.last_mut() {
            last.stops += 1;
            self.lines.memory.take(BYTES_OF_A_STOP * last.stops)?;
        }
        Ok(())
    }

    fn is_painted(&mut self, paint: Paint<'a>) -> Result<bool, Error> {
        let Paint::Gradient(mut id) = paint else {
            return Ok(paint == Paint::Color);
        };
        for _ in 0..MOST_REFERENCES {
            let gradient = self.gradient_of_id.get(id);
            let Some(gradient) = gradient.and_then(|&index| self.gradients.get(index)) else {
                break;
            };
            if gradient.stops > 0 {
                let bytes = BYTES_OF_A_PAINT + BYTES_OF_A_STOP * gradient.stops;
                self.lines.memory.take(bytes)?;
                return Ok(true);
            }
            let Some(reference) = gradient.reference else {
                break;
            };
            id = reference;
        }
        Ok(false)
    }

    fn end_shape(&mut self) -> Result<(), Error> {
        let first = self.shapes.last().map_or(0, |shape| shape.paths.end);
        let paths = first..self.lines.paths.len();
        if paths.is_empty() {
            return Ok(());
        }
        self.lines.paths[first..].reverse();
        self.lines.memory.take(BYTES_OF_A_SHAPE)?;
        let style = self.style;
        let has_fill = self.is_painted(style.fill)?;
        let has_stroke = self.is_painted(style.stroke)?;
        self.shapes.push(Shape {
            paths,
            opacity: style.opacity,
            stroke_width: style.stroke_width * style.matrix.average_scale(),
            miter_limit: style.miter_limit,
            cap: style.cap,
            join: style.join,
            has_fill: has_fill && style.is_visible,
            has_stroke: has_stroke && style.is_visible,
            is_even_odd: style.is_even_odd,
        });
        Ok(())
    }

    fn end_path(&mut self, is_closed: bool) -> Result<(), Error> {
        self.lines.end_path(&self.style.matrix, is_closed)
    }

    fn path(&mut self, attributes: &[Attribute<'a>]) -> Result<(), Error> {
        let mut data = None;
        for &(name, value) in attributes {
            if name == b"d" {
                data = Some(value);
            } else {
                self.apply(name, value);
            }
        }
        if let Some(data) = data {
            self.trace(data)?;
        }
        self.end_shape()
    }

    fn trace(&mut self, data: &[u8]) -> Result<(), Error> {
        let mut pen = Pen::default();
        let mut index = 0;
        loop {
            index += usize::from(is_separator(byte(data, index)));
            if starts_number(byte(data, index)) {
                let (value, end) = next_value(data, index);
                index = end;
                pen.take(value as f32, &mut self.lines)?;
                continue;
            }
            index = skip(data, index, is_separator);
            let Some(&command) = data.get(index) else {
                break;
            };
            if starts_number(command) {
                continue;
            }
            index += 1;
            if command | 32 == b'e' {
                pen.take(0.0, &mut self.lines)?;
                continue;
            }
            pen.start(command);
            match command | 32 {
                b'm' => {
                    self.end_path(false)?;
                }
                b'z' => {
                    if let Some(first) = self.lines.first() {
                        pen.jump(first);
                    }
                    self.end_path(true)?;
                    let (x, y) = pen.place();
                    self.lines.move_to(x, y)?;
                }
                _ => {}
            }
        }
        self.end_path(false)
    }

    fn rect(&mut self, attributes: &[Attribute<'a>]) -> Result<(), Error> {
        let (mut x, mut y, mut w, mut h) = (0.0, 0.0, 0.0, 0.0);
        let (mut rx, mut ry) = (-1.0, -1.0);
        let (across, down) = (self.view.across(), self.view.down());
        for &(name, value) in attributes {
            self.apply(name, value);
            match name {
                b"x" => x = self.pixels(value, across),
                b"y" => y = self.pixels(value, down),
                b"width" => w = self.pixels(value, Reach::of(across.length)),
                b"height" => h = self.pixels(value, Reach::of(down.length)),
                b"rx" => rx = self.pixels(value, Reach::of(across.length)).abs(),
                b"ry" => ry = self.pixels(value, Reach::of(down.length)).abs(),
                _ => {}
            }
        }
        if rx < 0.0 && ry > 0.0 {
            rx = ry;
        }
        if ry < 0.0 && rx > 0.0 {
            ry = rx;
        }
        if rx < 0.0 {
            rx = 0.0;
        }
        if ry < 0.0 {
            ry = 0.0;
        }
        if rx > w / 2.0 {
            rx = w / 2.0;
        }
        if ry > h / 2.0 {
            ry = h / 2.0;
        }
        if w == 0.0 || h == 0.0 {
            return Ok(());
        }
        let lines = &mut self.lines;
        if rx < 0.00001 || ry < 0.0001 {
            lines.move_to(x, y)?;
            lines.line_to(x + w, y)?;
            lines.line_to(x + w, y + h)?;
            lines.line_to(x, y + h)?;
        } else {
            let k = 1.0 - KAPPA;
            let (kx, ky) = (rx * k, ry * k);
            lines.move_to(x + rx, y)?;
            lines.line_to(x + w - rx, y)?;
            lines.curve_to([x + w - kx, y, x + w, y + ky, x + w, y + ry])?;
            lines.line_to(x + w, y + h - ry)?;
            lines.curve_to([x + w, y + h - ky, x + w - kx, y + h, x + w - rx, y + h])?;
            lines.line_to(x + rx, y + h)?;
            lines.curve_to([x + kx, y + h, x, y + h - ky, x, y + h - ry])?;
            lines.line_to(x, y + ry)?;
            lines.curve_to([x, y + ky, x + kx, y, x + rx, y])?;
        }
        self.end_path(true)?;
        self.end_shape()
    }

    fn circle(&mut self, attributes: &[Attribute<'a>]) -> Result<(), Error> {
        let (mut x, mut y, mut r) = (0.0, 0.0, -1.0);
        for &(name, value) in attributes {
            self.apply(name, value);
            match name {
                b"cx" => x = self.pixels(value, self.view.across()),
                b"cy" => y = self.pixels(value, self.view.down()),
                b"r" => r = self.pixels(value, self.view.diagonal()).abs(),
                _ => {}
            }
        }
        self.oval(x, y, r, r)
    }

    fn ellipse(&mut self, attributes: &[Attribute<'a>]) -> Result<(), Error> {
        let (mut x, mut y, mut rx, mut ry) = (0.0, 0.0, -1.0, -1.0);
        for &(name, value) in attributes {
            self.apply(name, value);
            match name {
                b"cx" => x = self.pixels(value, self.view.across()),
                b"cy" => y = self.pixels(value, self.view.down()),
                b"rx" => rx = self.pixels(value, Reach::of(self.view.width)).abs(),
                b"ry" => ry = self.pixels(value, Reach::of(self.view.height)).abs(),
                _ => {}
            }
        }
        self.oval(x, y, rx, ry)
    }

    fn oval(&mut self, x: f32, y: f32, rx: f32, ry: f32) -> Result<(), Error> {
        if !(rx > 0.0 && ry > 0.0) {
            return Ok(());
        }
        let (kx, ky) = (rx * KAPPA, ry * KAPPA);
        let lines = &mut self.lines;
        lines.move_to(x + rx, y)?;
        lines.curve_to([x + rx, y + ky, x + kx, y + ry, x, y + ry])?;
        lines.curve_to([x - kx, y + ry, x - rx, y + ky, x - rx, y])?;
        lines.curve_to([x - rx, y - ky, x - kx, y - ry, x, y - ry])?;
        lines.curve_to([x + kx, y - ry, x + rx, y - ky, x + rx, y])?;
        self.end_path(true)?;
        self.end_shape()
    }

    fn line(&mut self, attributes: &[Attribute<'a>]) -> Result<(), Error> {
        let (mut x1, mut y1, mut x2, mut y2) = (0.0, 0.0, 0.0, 0.0);
        for &(name, value) in attributes {
            self.apply(name, value);
            match name {
                b"x1" => x1 = self.pixels(value, self.view.across()),
                b"y1" => y1 = self.pixels(value, self.view.down()),
                b"x2" => x2 = self.pixels(value, self.view.across()),
                b"y2" => y2 = self.pixels(value, self.view.down()),
                _ => {}
            }
        }
        self.lines.move_to(x1, y1)?;
        self.lines.line_to(x2, y2)?;
        self.end_path(false)?;
        self.end_shape()
    }

    fn polygon(&mut self, attributes: &[Attribute<'a>], is_closed: bool) -> Result<(), Error> {
        for &(name, value) in attributes {
            self.apply(name, value);
            if name != b"points" {
                continue;
            }
            let mut index = 0;
            let mut x = None;
            while index < value.len() {
                let number = number(next_path_item(value, &mut index)) as f32;
                let Some(first) = x.take() else {
                    x = Some(number);
                    continue;
                };
                if self.lines.first().is_none() {
                    self.lines.move_to(first, number)?;
                } else {
                    self.lines.line_to(first, number)?;
                }
            }
        }
        self.end_path(is_closed)?;
        self.end_shape()
    }

    fn canvas(&mut self, attributes: &[Attribute<'a>]) {
        for &(name, value) in attributes {
            self.apply(name, value);
            match name {
                b"width" => self.width = self.pixels(value, Reach::NONE),
                b"height" => self.height = self.pixels(value, Reach::NONE),
                b"viewBox" => {
                    if !self.read_view(value) {
                        return;
                    }
                }
                b"preserveAspectRatio" => self.align.read(value),
                _ => {}
            }
        }
    }

    fn read_view(&mut self, value: &[u8]) -> bool {
        let mut index = 0;
        self.view.x = number(next_number(value, &mut index)) as f32;
        for side in [&mut self.view.y, &mut self.view.width, &mut self.view.height] {
            index = skip(value, index, |byte| is_space(byte) || byte == b'%' || byte == b',');
            if index == value.len() {
                return false;
            }
            *side = number(next_number(value, &mut index)) as f32;
        }
        true
    }

    fn finish(self) -> Document {
        let Self { mut width, mut height, mut view, align, mut shapes, lines: Lines { paths, mut points, .. }, .. } =
            self;
        let has_size = [width > 0.0, height > 0.0];
        let is_wide = view.width == 0.0 && !has_size[0];
        let is_high = view.height == 0.0 && !has_size[1];
        if is_wide || is_high {
            let bounds = bounds(&shapes, &paths, &points);
            if is_wide {
                (view.x, view.width) = (bounds.left, bounds.right - bounds.left);
            }
            if is_high {
                (view.y, view.height) = (bounds.top, bounds.bottom - bounds.top);
            }
        }
        if view.width == 0.0 && !is_wide {
            view.width = width;
        }
        if view.height == 0.0 && !is_high {
            view.height = height;
        }
        if width == 0.0 {
            width = view.width;
        }
        if height == 0.0 {
            height = view.height;
        }
        let (offset, scale) = align.fit(&view, width, height);
        for point in points.as_chunks_mut::<2>().0 {
            point[0] = (point[0] + offset.0) * scale.0;
            point[1] = (point[1] + offset.1) * scale.1;
        }
        let average = (scale.0 + scale.1) / 2.0;
        for shape in &mut shapes {
            shape.stroke_width *= average;
        }
        Document { width, height, shapes, paths, points }
    }
}

fn bounds(shapes: &[Shape], paths: &[Path], points: &[f32]) -> Bounds {
    let of_path = |path: &Path| Bounds::of_curves(&points[path.points.clone()]);
    shapes
        .iter()
        .filter_map(|shape| paths[shape.paths.clone()].iter().filter_map(of_path).reduce(Bounds::union))
        .reduce(Bounds::union)
        .unwrap_or_default()
}

impl Align {
    fn read(&mut self, value: &[u8]) {
        self.is_uniform = !contains(value, b"none");
        if !self.is_uniform {
            return;
        }
        let side = |names: [&[u8]; 3]| names.iter().position(|name| contains(value, name));
        self.x = side([b"xMin", b"xMid", b"xMax"]).unwrap_or(self.x);
        self.y = side([b"yMin", b"yMid", b"yMax"]).unwrap_or(self.y);
        self.fills = contains(value, b"slice");
    }

    fn fit(&self, view: &View, width: f32, height: f32) -> ((f32, f32), (f32, f32)) {
        let (mut x, mut y) = (-view.x, -view.y);
        let scale = |room: f32, length: f32| if length > 0.0 { room / length } else { 0.0 };
        let (mut sx, mut sy) = (scale(width, view.width), scale(height, view.height));
        if self.is_uniform {
            let keeps_across = if self.fills { sx > sy } else { sx < sy };
            sx = if keeps_across { sx } else { sy };
            sy = sx;
            x += gap(view.width * sx, width, self.x) / sx;
            y += gap(view.height * sy, height, self.y) / sy;
        }
        ((x, y), (sx, sy))
    }
}

fn gap(content: f32, room: f32, side: usize) -> f32 {
    match side {
        0 => 0.0,
        2 => room - content,
        _ => (room - content) * 0.5,
    }
}

fn clamped(value: f32, top: f32) -> f32 {
    if value < 0.0 {
        0.0
    } else if value > top {
        top
    } else {
        value
    }
}

fn choice(value: &[u8], others: [&[u8]; 2]) -> u8 {
    if value == others[0] {
        1
    } else if value == others[1] {
        2
    } else {
        0
    }
}

fn read_attributes<'a>(text: &'a [u8], mut index: usize, attributes: &mut Vec<Attribute<'a>>) -> bool {
    while attributes.len() < MOST_ATTRIBUTES {
        index = skip_spaces(text, index);
        match text.get(index) {
            None => return false,
            Some(b'/') => return true,
            Some(_) => {}
        }
        let start = index;
        index = skip(text, index, |byte| !is_space(byte) && byte != b'=');
        let name = &text[start..index];
        index = skip(text, index + 1, |byte| byte != b'"' && byte != b'\'');
        let Some(&quote) = text.get(index) else {
            return false;
        };
        let start = index + 1;
        index = find_byte(text, start, quote).unwrap_or(text.len());
        attributes.push((name, &text[start..index]));
        index += 1;
    }
    false
}

#[derive(Clone, Copy)]
enum Outline {
    Path,
    Rect,
    Circle,
    Ellipse,
    Line,
    Polyline,
    Polygon,
}

#[derive(Clone, Copy)]
enum Kind {
    Canvas,
    Definitions,
    Gradient,
    Group,
    Stop,
    Shape(Outline),
}

impl Kind {
    fn of(name: &[u8]) -> Option<Self> {
        Some(match name {
            b"svg" => Self::Canvas,
            b"defs" => Self::Definitions,
            b"linearGradient" | b"radialGradient" => Self::Gradient,
            b"g" => Self::Group,
            b"stop" => Self::Stop,
            b"path" => Self::Shape(Outline::Path),
            b"rect" => Self::Shape(Outline::Rect),
            b"circle" => Self::Shape(Outline::Circle),
            b"ellipse" => Self::Shape(Outline::Ellipse),
            b"line" => Self::Shape(Outline::Line),
            b"polyline" => Self::Shape(Outline::Polyline),
            b"polygon" => Self::Shape(Outline::Polygon),
            _ => return None,
        })
    }
}
