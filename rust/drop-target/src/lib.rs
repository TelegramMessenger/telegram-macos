#![forbid(unsafe_code)]

const LIMIT: f64 = 1e6;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

pub struct Row {
    pub frame: Rect,
    pub parts: Vec<Rect>,
}

#[derive(Debug, PartialEq)]
pub struct Landing {
    pub scales: Vec<f64>,
    pub offsets: Vec<f64>,
    pub backdrops: Vec<Rect>,
}

fn smaller(a: f64, b: f64) -> f64 {
    if b < a { b } else { a }
}

fn larger(a: f64, b: f64) -> f64 {
    if b >= a { b } else { a }
}

impl Rect {
    pub const ZERO: Rect = Rect { x: 0.0, y: 0.0, width: 0.0, height: 0.0 };

    fn is_accepted(&self) -> bool {
        let values = [self.x, self.y, self.width, self.height];
        values.iter().all(|value| value.abs() <= LIMIT) && self.width >= 0.0 && self.height >= 0.0
    }

    fn is_empty(&self) -> bool {
        self.width == 0.0 || self.height == 0.0
    }

    fn max_x(&self) -> f64 {
        self.x + self.width
    }

    fn max_y(&self) -> f64 {
        self.y + self.height
    }

    fn mid(&self, horizontal: bool) -> f64 {
        (self.start(horizontal) + self.end(horizontal)) / 2.0
    }

    fn start(&self, horizontal: bool) -> f64 {
        if horizontal { self.x } else { self.y }
    }

    fn end(&self, horizontal: bool) -> f64 {
        if horizontal { self.max_x() } else { self.max_y() }
    }

    fn length(&self, horizontal: bool) -> f64 {
        if horizontal { self.width } else { self.height }
    }

    fn union(&self, other: &Rect) -> Rect {
        let (x, y) = (smaller(self.x, other.x), smaller(self.y, other.y));
        let width = larger(self.max_x(), other.max_x()) - x;
        Rect { x, y, width, height: larger(self.max_y(), other.max_y()) - y }
    }

    fn contains(&self, other: Option<Rect>) -> bool {
        other.is_none_or(|other| self.union(&other) == *self)
    }

    fn inset(&self, dx: f64, dy: f64) -> Option<Rect> {
        let width = self.width - 2.0 * dx;
        let height = self.height - 2.0 * dy;
        (width >= 0.0 && height >= 0.0).then_some(Rect { x: self.x + dx, y: self.y + dy, width, height })
    }

    fn intersection(&self, other: &Rect) -> Option<Rect> {
        let (x, y) = (larger(self.x, other.x), larger(self.y, other.y));
        let width = overlap((self.x, self.width), (other.x, other.width));
        let height = overlap((self.y, self.height), (other.y, other.height));
        (width >= 0.0 && height >= 0.0).then_some(Rect { x, y, width, height })
    }
}

/// The length two sides share, rounded as Foundation rounds it: the side that starts later keeps its own size
/// unless the other one ends before it.
fn overlap(a: (f64, f64), b: (f64, f64)) -> f64 {
    let ((start, size), (other, length)) = if a.0 >= b.0 { (a, b) } else { (b, a) };
    if start + size <= other + length {
        size
    } else if start == other {
        length
    } else {
        other + length - start
    }
}

fn union_all(rects: impl Iterator<Item = Rect>) -> Option<Rect> {
    rects.reduce(|sum, rect| sum.union(&rect))
}

pub fn magnification(distance: f64, length: f64, horizontal: bool) -> f64 {
    if length <= 0.0 {
        return 1.0;
    }
    let proximity = larger(0.0, 1.0 - distance.abs() / (length * 2.4));
    let gain = if horizontal { 0.10 } else { 0.70 };
    1.0 + gain * proximity * proximity * (3.0 - 2.0 * proximity)
}

fn fitted_scale(scale: f64, content: Rect, bounds: Option<Rect>) -> f64 {
    let Some(bounds) = bounds.filter(|bounds| bounds.contains(Some(content))) else {
        return 1.0;
    };
    larger(1.0, smaller(smaller(scale, bounds.width / content.width), bounds.height / content.height))
}

struct Order {
    indices: Vec<usize>,
    pivot: usize,
}

fn order(rows: &[Row], position: f64, horizontal: bool) -> Order {
    let mid = |index: usize| rows[index].frame.mid(horizontal);
    let mut indices: Vec<usize> = (0..rows.len()).collect();
    indices.sort_by(|&a, &b| mid(a).total_cmp(&mid(b)));
    let distance = |index: usize| (mid(index) - position).abs();
    let pivot =
        (0..indices.len()).fold(0, |best, at| if distance(indices[at]) < distance(indices[best]) { at } else { best });
    Order { indices, pivot }
}

fn offsets(
    rows: &[Row],
    order: &Order,
    growth: &[f64],
    position: f64,
    horizontal: bool,
    contents: &[Option<Rect>],
    offsets: &mut Vec<f64>,
) {
    offsets.clear();
    offsets.extend(rows.iter().zip(growth).map(|(row, growth)| {
        let rect = row.frame;
        let fraction = (position - rect.start(horizontal)) / larger(1.0, rect.length(horizontal));
        growth * (0.5 - smaller(1.5, larger(-0.5, fraction)))
    }));
    let pair = |a: usize, b: usize| contents[a].filter(|r| !r.is_empty()).zip(contents[b].filter(|r| !r.is_empty()));
    for step in order.pivot + 1..order.indices.len() {
        let (index, previous) = (order.indices[step], order.indices[step - 1]);
        let Some((this, before)) = pair(index, previous) else { continue };
        let (lower, upper) = (this.start(horizontal), before.end(horizontal));
        let gap = smaller(4.0, larger(0.0, lower - upper));
        offsets[index] =
            larger(offsets[index], offsets[previous] + upper - lower + (growth[previous] + growth[index]) / 2.0 + gap);
    }
    for step in (0..order.pivot).rev() {
        let (index, next) = (order.indices[step], order.indices[step + 1]);
        let Some((this, after)) = pair(index, next) else { continue };
        let (lower, upper) = (after.start(horizontal), this.end(horizontal));
        let gap = smaller(4.0, larger(0.0, lower - upper));
        offsets[index] =
            smaller(offsets[index], offsets[next] + lower - upper - (growth[next] + growth[index]) / 2.0 - gap);
    }
}

fn shown_frame(parts: &[Rect], scale: f64, offset: f64, horizontal: bool) -> Option<Rect> {
    let primary = *parts.first()?;
    let content = union_all(parts.iter().copied())?;
    let growth = (if horizontal { content.width } else { primary.height }) * (scale - 1.0);
    let frames = parts.iter().enumerate().map(|(index, rect)| {
        let (width, height) = (rect.width * scale, rect.height * scale);
        if horizontal {
            let x = content.mid(true) + (rect.x - content.mid(true)) * scale + offset;
            Rect { x, y: content.max_y() + (rect.y - content.max_y()) * scale, width, height }
        } else if index < 2 {
            let x = primary.max_x() + (rect.x - primary.max_x()) * scale;
            let y = primary.y + (rect.y - primary.y) * scale + offset - growth / 2.0;
            Rect { x, y, width, height }
        } else {
            Rect { y: rect.y + (offset + growth / 2.0), ..*rect }
        }
    });
    union_all(frames.filter(|frame| !frame.is_empty()))
}

fn backdrop(shown: &[Option<Rect>], index: usize, bounds: Rect, horizontal: bool) -> Rect {
    let Some(content) = shown[index].filter(|content| !content.is_empty() && !bounds.is_empty()) else {
        return Rect::ZERO;
    };
    let (mut lower, mut upper) = (bounds.start(horizontal), bounds.end(horizontal));
    let (start, end) = (content.start(horizontal), content.end(horizontal));
    for (at, neighbor) in shown.iter().enumerate() {
        let Some(neighbor) = neighbor.filter(|neighbor| at != index && !neighbor.is_empty()) else { continue };
        let (first, last) = (neighbor.start(horizontal), neighbor.end(horizontal));
        if last <= start {
            lower = larger(lower, (last + start) / 2.0);
        }
        if first >= end {
            upper = smaller(upper, (first + end) / 2.0);
        }
    }
    let length = larger(0.0, upper - lower);
    let available = if horizontal {
        Rect { x: lower, y: bounds.y, width: length, height: bounds.height }
    } else {
        Rect { x: bounds.x, y: lower, width: bounds.width, height: length }
    };
    content.inset(-6.0, -4.0).and_then(|content| content.intersection(&available)).unwrap_or(Rect::ZERO)
}

/// Where the folder rows go under a dragged chat. `bounds` is the visible area, `hovered` the row under the pointer.
/// `None` when a number is not finite or larger than 1e6, a size is negative, or `bounds` is under 4 points.
pub fn landing(
    rows: &[Row],
    bounds: Rect,
    point: (f64, f64),
    horizontal: bool,
    hovered: Option<usize>,
) -> Option<Landing> {
    let accepted = rows.iter().all(|row| row.frame.is_accepted() && row.parts.iter().all(Rect::is_accepted));
    if !accepted || !bounds.is_accepted() || !(point.0.abs() <= LIMIT && point.1.abs() <= LIMIT) {
        return None;
    }
    let viewport = bounds.inset(2.0, 2.0)?;
    let position = if horizontal { point.0 } else { point.1 };
    let contents: Vec<Option<Rect>> = rows.iter().map(|row| union_all(row.parts.iter().copied())).collect();
    let mut scales = Vec::with_capacity(rows.len());
    let mut growth = Vec::with_capacity(rows.len());
    for (row, content) in rows.iter().zip(&contents) {
        let rect = row.frame;
        let distance = position - rect.mid(horizontal);
        let mut scale = magnification(distance, rect.length(horizontal), horizontal);
        match (row.parts.first(), content.filter(|content| !content.is_empty())) {
            (Some(primary), Some(content)) => {
                if horizontal {
                    scale = fitted_scale(scale, content, rect.inset(2.0, 2.0));
                    let room = (content.max_y() - viewport.y) / larger(1.0, content.height);
                    scale = larger(1.0, smaller(scale, room));
                    growth.push(content.width * (scale - 1.0));
                } else {
                    let pivot = primary.max_x();
                    for part in row.parts.iter().take(2).filter(|part| !part.is_empty()) {
                        if part.x < pivot {
                            scale = smaller(scale, (pivot - viewport.x) / (pivot - part.x));
                        }
                        if part.max_x() > pivot {
                            scale = smaller(scale, (viewport.max_x() - pivot) / (part.max_x() - pivot));
                        }
                    }
                    scale = larger(1.0, scale);
                    growth.push(primary.height * (scale - 1.0));
                }
            }
            _ => {
                scale = 1.0;
                growth.push(0.0);
            }
        }
        scales.push(scale);
    }
    let order = order(rows, position, horizontal);
    let under = hovered.and_then(|index| {
        let primary = *rows.get(index)?.parts.first()?;
        let content = contents[index].filter(|_| viewport.contains(contents[index]))?;
        Some((index, primary, content))
    });
    let mut result_offsets = Vec::with_capacity(rows.len());
    if let Some((index, primary, content)) = under {
        let mut fits = |strength: f64, trial_growth: &[f64]| {
            offsets(rows, &order, trial_growth, position, horizontal, &contents, &mut result_offsets);
            let extra =
                if horizontal { 0.0 } else { larger(0.0, primary.y - content.y) * (scales[index] - 1.0) * strength };
            content.start(horizontal) + result_offsets[index] - trial_growth[index] / 2.0 - extra
                >= viewport.start(horizontal)
                && content.end(horizontal) + result_offsets[index] + trial_growth[index] / 2.0
                    <= viewport.end(horizontal)
        };
        if !fits(1.0, &growth) {
            let mut trial_growth = Vec::with_capacity(growth.len());
            let (mut lower, mut upper) = (0.0, 1.0);
            for _ in 0..10 {
                let middle = (lower + upper) / 2.0;
                trial_growth.clear();
                trial_growth.extend(growth.iter().map(|g| g * middle));
                if fits(middle, &trial_growth) {
                    lower = middle;
                } else {
                    upper = middle;
                }
            }
            for (growth, scale) in growth.iter_mut().zip(&mut scales) {
                *growth *= lower;
                *scale = 1.0 + (*scale - 1.0) * lower;
            }
        }
    }
    offsets(rows, &order, &growth, position, horizontal, &contents, &mut result_offsets);
    let shown: Vec<Option<Rect>> = rows
        .iter()
        .zip(scales.iter().zip(&result_offsets))
        .map(|(row, (&scale, &offset))| shown_frame(&row.parts, scale, offset, horizontal))
        .collect();
    let backdrops = (0..rows.len()).map(|index| backdrop(&shown, index, viewport, horizontal)).collect();
    Some(Landing { scales, offsets: result_offsets, backdrops })
}
