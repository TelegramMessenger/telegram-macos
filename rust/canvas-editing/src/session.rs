use crate::element::{Bubble, Content, Item, Shape, Text, Vector, style};
use crate::viewport::{Frame, Viewport, line_width, stroke_width};
use crate::{Color, Editing, Element, HistoryDirection, SettingTarget, Tool, ToolSettings};
use std::collections::{BTreeSet, HashSet};
use std::hash::{BuildHasherDefault, Hasher};
use std::sync::Arc;
use telegram_canvas_strokes::manipulation::{self, Placement, Resize};
use telegram_canvas_strokes::{Point, arrow_head, mid_point, normalized_mid};

pub mod flag {
    pub const CLOSED: u64 = 1;
    pub const LIST_CHANGED: u64 = 1 << 1;
    pub const BEEP: u64 = 1 << 2;
    pub const HAPTIC: u64 = 1 << 3;
    pub const SAVE_TOOLS: u64 = 1 << 4;
    pub const NEEDS_BLUR: u64 = 1 << 5;
    pub const HAS_CHANGES: u64 = 1 << 6;
    pub const LINK_LIMIT: u64 = 1 << 7;
    pub const REACTION_LIMIT: u64 = 1 << 8;
    pub const POINT_ONLY: u64 = 1 << 9;
    pub const UNCHANGED: u64 = 1 << 10;
}

pub mod action {
    pub const DRAW: u8 = 0;
    pub const ARROW: u8 = 1;
    pub const CLEAR: u8 = 2;
    pub const MARKER: u8 = 3;
    pub const NEON: u8 = 4;
    pub const BLUR: u8 = 5;
    pub const FILL: u8 = 6;
    pub const ERASE_ALL: u8 = 7;
    pub const BLUR_ALL: u8 = 8;
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Touch {
    pub number: u64,
    pub action: u8,
}

impl Touch {
    fn blurs(&self) -> bool {
        self.action == action::BLUR || self.action == action::BLUR_ALL
    }
}

#[derive(Clone, Debug)]
pub struct Setup {
    pub view: [f64; 2],
    pub image: [f64; 2],
    pub settings: ToolSettings,
    pub max_links: u64,
    pub max_reactions: u64,
    pub touches: Vec<Touch>,
    pub items: Vec<Item>,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Command {
    Down { point: Point, clicks: u64, number: u64 },
    Drag { point: Point },
    Up,
    Hold { number: u64 },
    Menu { point: Point },
    Pinch { magnification: f64, point: Point, ended: bool },
    Twist { degrees: f64, ended: bool },
    Pan { dx: f64, dy: f64 },
    Resize { view: [f64; 2] },
    ZoomOut,
    Tool { tool: Option<Tool> },
    Size { value: f64, last: bool },
    PreviewSize { value: Option<f64> },
    Color { color: Color, last: bool },
    EndContinuous,
    Undo,
    Redo,
    Clear,
    Deselect,
    DeleteSelected,
    Delete { id: i64 },
    FlipSelected,
    Flip { id: i64 },
    Front { id: i64 },
    Duplicate { id: i64, new: i64 },
    DrawType { draw: u8 },
    VectorType { kind: u8 },
    TextStyle { style: u8 },
    TextAlignment { alignment: u8 },
    TextFont { font: u8 },
    AddText { id: i64 },
    AddShape { id: i64, kind: u8, size: [f64; 2], line_width: f64, tail: Point, half: f64 },
    AddSticker { id: i64, payload: u64, image: [f64; 2], point: Option<Point> },
    AddBadge { id: i64, payload: u64, content: Content, measured: [f64; 2] },
    AskAdd { reaction: bool },
    Typed { string: String, measured: [f64; 2] },
    FinishText { commit: bool },
    EditText { id: i64 },
    Payload { id: i64, payload: u64, preview: bool, measured: [f64; 2], select: bool },
    NextStyle { id: i64 },
    Measured { id: i64, size: [f64; 2] },
    Preview { point: Point, id: i64 },
    PrepareCancel,
    Close,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Stroke {
    pub number: u64,
    pub action: u8,
    pub point: Point,
    pub canvas: [f64; 2],
    pub width: f64,
    pub color: Color,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum StrokeEffect {
    Begin(Stroke),
    Point(Point),
    Commit,
    Drop,
    Fill(Stroke),
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Ask {
    Menu(i64),
    ReactionPicker(i64),
    Measure(i64),
}

#[derive(Debug, Default)]
pub struct Outcome {
    pub flags: u64,
    pub stroke: Option<StrokeEffect>,
    pub ask: Option<Ask>,
    pub changed: Option<usize>,
    pub released: Vec<u64>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Handle {
    ScaleRotate,
    Resize(i8, i8),
    Tail,
    VectorStart,
    VectorEnd,
    VectorMid,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Outline {
    pub ellipse: bool,
    pub center: Point,
    pub size: [f64; 2],
    pub rotation: f64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Selection {
    pub handles: Vec<(Handle, Point)>,
    pub outline: Option<Outline>,
    pub center: Point,
}

#[derive(Clone, Debug)]
enum Drag {
    None,
    Stroke,
    Move { id: i64, start: Point, original: Item, was_selected: bool },
    Handle { id: i64, handle: Handle, start: Point, original: Item },
}

#[derive(Clone, Debug)]
struct Drawing {
    stroke: Stroke,
    points: Vec<Point>,
}

#[derive(Clone, Debug)]
pub struct Session {
    pub editing: Editing<Touch, Item>,
    pub viewport: Viewport,
    pub snap_x: bool,
    pub snap_y: bool,
    pub guide: Option<f64>,
    pub size_preview: f64,
    pub(crate) sent_page: Vec<u64>,
    max_links: u64,
    max_reactions: u64,
    initial_touches: Arc<Vec<Touch>>,
    initial_items: Arc<Vec<Item>>,
    live: BTreeSet<u64>,
    drag: Drag,
    drawing: Option<Drawing>,
    did_drag: bool,
    gesture_stepped: bool,
    closed: bool,
}

fn larger(a: f64, b: f64) -> f64 {
    if b >= a { b } else { a }
}

fn smaller(a: f64, b: f64) -> f64 {
    if b < a { b } else { a }
}

fn placement(item: &Item, frame: Frame) -> Placement {
    let width = if item.reference[0] >= 1.0 { item.reference[0] } else { 1.0 };
    Placement {
        origin: frame.origin,
        view_scale: frame.size[0] / width,
        position: item.position,
        rotation: item.rotation,
        scale: item.scale,
    }
}

fn local_point(item: &Item, [x, y]: Point) -> Point {
    let (sine, cosine) = (item.rotation.sin(), item.rotation.cos());
    let sx = item.scale * if item.mirrored { -1.0 } else { 1.0 };
    let sy = item.scale;
    let (a, b, c, d) = (cosine * sx, sine * sx, -sine * sy, cosine * sy);
    let [tx, ty] = item.position;
    let inverse = 1.0 / a.mul_add(d, -b * c);
    let (ia, ib, ic, id) = (d * inverse, -b * inverse, -c * inverse, a * inverse);
    let ix = -ic.mul_add(ty, ia * tx);
    let iy = -ib.mul_add(tx, id * ty);
    [ia.mul_add(x, ic * y) + ix, ib.mul_add(x, id * y) + iy]
}

fn distance(point: Point, line: &[Point]) -> f64 {
    let mut least = f64::INFINITY;
    for (index, pair) in line.windows(2).enumerate() {
        let [a, b] = [pair[0], pair[1]];
        let (dx, dy) = (b[0] - a[0], b[1] - a[1]);
        let length = dx * dx + dy * dy;
        let t = if length == 0.0 {
            0.0
        } else {
            larger(0.0, smaller(1.0, ((point[0] - a[0]) * dx + (point[1] - a[1]) * dy) / length))
        };
        let away = (point[0] - a[0] - dx * t).hypot(point[1] - a[1] - dy * t);
        if index == 0 || away < least {
            least = away;
        }
    }
    least
}

fn vector_contains(vector: &Vector, reference: [f64; 2], point: Point, tolerance: f64) -> bool {
    let weight = line_width(vector.line_width, reference[0], reference[1]);
    let (start, end) = (vector.start, vector.end);
    let mid = mid_point(start, end, vector.mid);
    let (dx, dy) = ((end[0] - start[0]) / 6.0, (end[1] - start[1]) / 6.0);
    let arc = |from: Point, side: f64| {
        let near = [mid[0] + dx * side, mid[1] + dy * side];
        let far = [(from[0] + near[0]) / 2.0, (from[1] + near[1]) / 2.0];
        let points: [Point; 25] = std::array::from_fn(|step| {
            let t = step as f64 / 24.0;
            let u = 1.0 - t;
            let weights = [u * u * u, 3.0 * u * u * t, 3.0 * u * t * t, t * t * t];
            weights.iter().zip([from, far, near, mid]).fold([0.0, 0.0], |sum, (weight, point)| {
                [sum[0] + weight * point[0], sum[1] + weight * point[1]]
            })
        });
        points
    };
    let head = |tip: Point, control: Point| {
        let length = larger(0.00001, (control[0] - tip[0]).hypot(control[1] - tip[1]));
        let (x, y) = ((control[0] - tip[0]) / length, (control[1] - tip[1]) / length);
        let along = (point[0] - tip[0]) * x + (point[1] - tip[1]) * y;
        let across = ((point[1] - tip[1]) * x - (point[0] - tip[0]) * y).abs();
        let base = [tip[0] + 3.0 * weight * x, tip[1] + 3.0 * weight * y];
        let half = 1.5 * weight;
        let corners =
            [tip, [base[0] - half * y, base[1] + half * x], [base[0] + half * y, base[1] - half * x], tip];
        (0.0 <= along && along <= 3.0 * weight) && across <= along / 2.0 || distance(point, &corners) <= tolerance
    };
    distance(point, &arc(start, -1.0)) <= weight / 2.0 + tolerance
        || distance(point, &arc(end, 1.0)) <= weight / 2.0 + tolerance
        || (vector.kind != 2 && head(end, [mid[0] + dx, mid[1] + dy]))
        || (vector.kind == 1 && head(start, [(start[0] + mid[0] - dx) / 2.0, (start[1] + mid[1] - dy) / 2.0]))
}

fn contains(item: &Item, point: Point, tolerance: f64) -> bool {
    if let Content::Vector(vector) = &item.content {
        return vector_contains(vector, item.reference, point, tolerance);
    }
    let local = local_point(item, point);
    let tolerance = tolerance / larger(0.01, item.scale);
    let [width, mut height] = item.selection_size();
    let (x, y) = (-width / 2.0, -height / 2.0);
    if let Content::Bubble(bubble) = &item.content {
        height += larger(0.0, bubble.tail[1]);
    }
    let (left, top) = (x + -tolerance, y + -tolerance);
    let (width, height) = (width - -tolerance * 2.0, height - -tolerance * 2.0);
    if matches!(item.content, Content::Sticker { camera_inset: true, .. }) {
        let (mid_x, mid_y) = (left + width / 2.0, top + height / 2.0);
        return ((local[0] - mid_x) / width).hypot((local[1] - mid_y) / height) <= 0.5;
    }
    width >= 0.0 && height >= 0.0 && local[0] >= left && local[0] < left + width && local[1] >= top && local[1] < top + height
}

pub fn topmost(items: &[Item], [x, y]: Point) -> Option<usize> {
    items.iter().rposition(|item| contains(item, [x * item.reference[0], y * item.reference[1]], 0.0))
}

impl Session {
    pub fn new(setup: Setup) -> Self {
        let live = setup
            .touches
            .iter()
            .map(|touch| touch.number)
            .chain(setup.items.iter().map(|item| item.payload))
            .filter(|&number| number != 0)
            .collect();
        let initial_touches = Arc::new(setup.touches.clone());
        let initial_items = Arc::new(setup.items.clone());
        Self {
            editing: Editing::new(setup.settings, setup.touches, setup.items),
            viewport: Viewport::new(setup.view, setup.image),
            snap_x: false,
            snap_y: false,
            guide: None,
            size_preview: 0.0,
            sent_page: Vec::new(),
            max_links: setup.max_links,
            max_reactions: setup.max_reactions,
            initial_touches,
            initial_items,
            live,
            drag: Drag::None,
            drawing: None,
            did_drag: false,
            gesture_stepped: false,
            closed: false,
        }
    }

    pub fn needs_blur(&self) -> bool {
        self.editing.tool() == Tool::Blur || self.editing.touches.iter().any(Touch::blurs)
    }

    pub fn is_closed(&self) -> bool {
        self.closed
    }

    pub fn held(&self) -> usize {
        self.live.len()
    }

    pub fn has_changes(&self) -> bool {
        let same_touches = self.editing.touches.len() == self.initial_touches.len()
            && self.editing.touches.iter().zip(self.initial_touches.iter()).all(|(a, b)| a.number == b.number);
        !same_touches || self.editing.entities != self.initial_items
    }

    pub fn step(&mut self, command: Command) -> Outcome {
        let mut out = Outcome::default();
        if self.closed {
            out.flags = flag::CLOSED;
            return out;
        }
        if command == Command::Close {
            self.closed = true;
            out.flags = flag::CLOSED;
            out.released = std::mem::take(&mut self.live).into_iter().collect();
            return out;
        }
        let touches = self.editing.touches.clone();
        let items = self.editing.entities.clone();
        let typed = matches!(command, Command::Typed { .. });
        let abandons = matches!(command, Command::Up | Command::Hold { .. });
        self.run(command, &mut out);
        self.compare(&touches, &items, typed, &mut out);
        drop((touches, items));
        if self.editing.take_dropped() | abandons {
            self.sweep(&mut out);
        }
        out
    }

    fn compare(&self, touches: &Arc<Vec<Touch>>, items: &Arc<Vec<Item>>, typed: bool, out: &mut Outcome) {
        let same_touches = Arc::ptr_eq(touches, &self.editing.touches) || *touches == self.editing.touches;
        let mut structural = !same_touches;
        if !Arc::ptr_eq(items, &self.editing.entities) {
            let now = &self.editing.entities;
            structural |= items.len() != now.len();
            if !structural {
                let mut count = 0;
                for (index, (old, new)) in items.iter().zip(now.iter()).enumerate() {
                    if old.id != new.id || (!typed && old.typed_text() != new.typed_text()) {
                        structural = true;
                    } else if old != new || old.measured != new.measured {
                        count += 1;
                        out.changed = Some(index);
                    }
                }
                structural |= count > 1;
            }
        }
        if structural {
            out.changed = None;
            out.flags |= flag::LIST_CHANGED;
        }
    }

    fn sweep(&mut self, out: &mut Outcome) {
        let mut held: HashSet<u64, BuildHasherDefault<NumberHasher>> =
            HashSet::with_capacity_and_hasher(self.live.len(), BuildHasherDefault::default());
        let mut seen_touches: HashSet<_, BuildHasherDefault<NumberHasher>> = HashSet::default();
        let mut seen_items: HashSet<_, BuildHasherDefault<NumberHasher>> = HashSet::default();
        let steps = self.editing.undo_steps().chain(self.editing.redo_steps());
        let current = self.editing.snapshot();
        for step in steps.chain([&current]) {
            if seen_touches.insert(Arc::as_ptr(&step.touches)) {
                held.extend(step.touches.iter().map(|touch| touch.number));
            }
            if seen_items.insert(Arc::as_ptr(&step.entities)) {
                held.extend(step.entities.iter().map(|item| item.payload));
            }
        }
        held.extend(self.editing.original_text().map(|item| item.payload));
        held.extend(self.drawing.iter().map(|drawing| drawing.stroke.number));
        self.live.retain(|number| {
            let kept = held.contains(number);
            if !kept {
                out.released.push(*number);
            }
            kept
        });
    }

    fn keep(&mut self, number: u64) {
        if number != 0 {
            self.live.insert(number);
        }
    }

    fn update_item(&mut self, id: i64, change: impl FnOnce(&mut Item)) {
        self.editing.update(false, |state| state.update_entity(id, change));
    }

    fn finish_text(&mut self, commit: bool) {
        self.editing.finish_text(commit);
    }

    fn visible_center(&self) -> Point {
        self.viewport.reference(self.viewport.center())
    }

    fn new_position(&self, vertical_only: bool) -> Point {
        let side = self.viewport.image[0] * 0.1;
        let center = self.visible_center();
        let across = if vertical_only { 0.0 } else { side };
        let shift = self.free_shift(center, 0, &[[across, side], [-across, -side]]).unwrap_or([across, side]);
        [center[0] + shift[0], center[1] + shift[1]]
    }

    fn free_shift(&self, from: Point, first: usize, ways: &[Point]) -> Option<Point> {
        let Frame { origin, size } = self.viewport.frame();
        let free = |shift: &Point| {
            let place = [from[0] + shift[0], from[1] + shift[1]];
            let shown = |axis: usize| {
                let low = larger(0.0, origin[axis]);
                let high = smaller(self.viewport.size[axis], origin[axis] + size[axis]);
                (low - 1.0..=high + 1.0).contains(&self.viewport.canvas(place)[axis])
            };
            let near = |item: &Item| {
                let at = item.middle();
                (at[0] - place[0]).hypot(at[1] - place[1]) < self.viewport.image[0] * 0.05
            };
            shown(0) && shown(1) && !self.editing.entities.iter().any(near)
        };
        let count = self.editing.entities.len();
        let steps = |way: &Point| (first..=count).map(|step| way.map(|side| side * step as f64)).collect::<Vec<_>>();
        ways.iter().flat_map(steps).find(free)
    }

    fn item(&self, id: i64, position: Point, scale: f64, content: Content) -> Item {
        Item {
            id,
            payload: 0,
            position,
            scale,
            rotation: 0.0,
            mirrored: false,
            reference: self.viewport.image,
            measured: [0.0, 0.0],
            content,
        }
    }

    fn add(&mut self, item: Item) {
        if self.editing.entity(item.id).is_some() {
            return;
        }
        self.finish_text(true);
        self.keep(item.payload);
        self.editing.add(item);
    }

    fn can_add(&self, reaction: bool, out: &mut Outcome) -> bool {
        let is_kind = |item: &&Item| match item.content {
            Content::Reaction { .. } => reaction,
            Content::Link { .. } => !reaction,
            _ => false,
        };
        let count = self.editing.entities.iter().filter(is_kind).count() as u64;
        let (limit, told) =
            if reaction { (self.max_reactions, flag::REACTION_LIMIT) } else { (self.max_links, flag::LINK_LIMIT) };
        if count >= limit {
            out.flags |= told;
        }
        count < limit
    }

    pub fn selection(&self) -> Option<Selection> {
        if self.editing.editing_id().is_some() {
            return None;
        }
        let item = self.editing.selected()?;
        let frame = self.viewport.frame();
        let placement = placement(item, frame);
        let center = placement.canvas(item.position);
        let inset = match item.content {
            Content::Sticker { .. } => 18.0,
            Content::Text(_) => 15.0,
            _ => 5.5,
        };
        let resize = |size| {
            placement
                .resize_handles(size)
                .into_iter()
                .map(|([dx, dy], point)| (Handle::Resize(dx, dy), point))
                .collect::<Vec<_>>()
        };
        let mut outline = None;
        let handles = match &item.content {
            Content::Vector(vector) => {
                let mid = mid_point(vector.start, vector.end, vector.mid);
                vec![
                    (Handle::VectorStart, placement.canvas(vector.start)),
                    (Handle::VectorEnd, placement.canvas(vector.end)),
                    (Handle::VectorMid, placement.canvas(mid)),
                ]
            }
            Content::Shape(shape) => resize(shape.size),
            Content::Bubble(bubble) => {
                let mut handles = resize(bubble.size);
                handles.push((Handle::Tail, placement.tail_handle(bubble.size, bubble.tail, item.mirrored)));
                handles
            }
            _ => {
                let size = item.selection_size();
                outline = Some(Outline {
                    ellipse: matches!(item.content, Content::Sticker { .. } | Content::Reaction { .. }),
                    center,
                    size: placement.outline(size, inset),
                    rotation: item.rotation,
                });
                placement.edge_handles(size, inset).map(|point| (Handle::ScaleRotate, point)).to_vec()
            }
        };
        Some(Selection { handles, outline, center })
    }

    fn hit_item(&self, point: Point) -> Option<&Item> {
        let reference = self.viewport.reference(point);
        let tolerance = 8.0 / larger(0.0001, self.viewport.scale());
        self.editing.entities.iter().rev().find(|item| contains(item, reference, tolerance))
    }

    fn hit_handle(&self, [x, y]: Point) -> Option<Handle> {
        let selection = self.selection()?;
        selection.handles.iter().rev().find(|(_, at)| (at[0] - x).hypot(at[1] - y) <= 12.0).map(|&(handle, _)| handle)
    }

    fn press(&mut self, point: Point, clicks: u64, number: u64, out: &mut Outcome) {
        self.did_drag = false;
        self.gesture_stepped = false;
        self.abandon(out);
        if self.editing.editing_id().is_some() {
            self.finish_text(true);
            self.drag = Drag::None;
            return;
        }
        if let Some(handle) = self.hit_handle(point)
            && let Some(original) = self.editing.selected()
        {
            self.drag = Drag::Handle { id: original.id, handle, start: point, original: original.clone() };
            return;
        }
        if let Some(original) = self.hit_item(point).cloned() {
            let id = original.id;
            if clicks == 2 && matches!(original.content, Content::Text(_)) {
                self.drag = Drag::None;
                self.editing.edit_text(id);
                return;
            }
            let was_selected = self.editing.selected_id == Some(id);
            if !was_selected {
                self.editing.update(false, |state| state.selected_id = Some(id));
            }
            self.drag = Drag::Move { id, start: point, original, was_selected };
            return;
        }
        if self.editing.selected_id.is_some() {
            self.editing.update(false, |state| state.selected_id = None);
            self.drag = Drag::None;
            return;
        }
        self.begin_stroke(point, number, out);
    }

    fn begin_stroke(&mut self, at: Point, number: u64, out: &mut Outcome) {
        let tool = self.editing.tool();
        if tool == Tool::Eraser && self.editing.touches.is_empty() {
            self.drag = Drag::None;
            return;
        }
        let frame = self.viewport.frame();
        let point = [at[0] - frame.origin[0], at[1] - frame.origin[1]];
        let size = self.editing.tool_state().size / self.viewport.zoom;
        let image = self.viewport.image;
        let width = stroke_width(tool == Tool::Marker, size, image[0], image[1]) * self.viewport.scale();
        let color = if tool.has_color() { self.editing.drawing_color() } else { Color::WHITE };
        let action = [action::DRAW, action::ARROW, action::MARKER, action::NEON, action::BLUR, action::CLEAR]
            [tool as usize];
        let stroke = Stroke { number, action, point, canvas: frame.size, width, color };
        self.keep(number);
        self.drawing = Some(Drawing { stroke, points: vec![point] });
        self.drag = Drag::Stroke;
        out.stroke = Some(StrokeEffect::Begin(stroke));
    }

    fn abandon(&mut self, out: &mut Outcome) {
        if self.drawing.take().is_some() {
            out.stroke = Some(StrokeEffect::Drop);
            self.sweep(out);
        }
    }

    fn hold(&mut self, number: u64, out: &mut Outcome) {
        if !matches!(self.drag, Drag::Stroke) {
            return;
        }
        let Some(drawing) = self.drawing.take_if(|drawing| drawing.points.len() == 1) else { return };
        let tool = self.editing.tool();
        let mut color = self.editing.tool_state().color;
        let action = match tool {
            Tool::Eraser => action::ERASE_ALL,
            Tool::Blur => action::BLUR_ALL,
            Tool::Marker => {
                color = color.with_alpha(color.alpha * 0.7);
                action::FILL
            }
            _ => action::FILL,
        };
        let fill = Stroke { number, action, point: drawing.points[0], color, ..drawing.stroke };
        self.drag = Drag::None;
        self.commit(Touch { number, action });
        out.stroke = Some(StrokeEffect::Fill(fill));
    }

    fn commit(&mut self, touch: Touch) {
        self.keep(touch.number);
        self.editing.update(true, |state| Arc::make_mut(&mut state.touches).push(touch));
    }

    fn drag_to(&mut self, point: Point, out: &mut Outcome) {
        match &self.drag {
            Drag::None => {}
            Drag::Stroke => {
                let origin = self.viewport.frame().origin;
                let at = [point[0] - origin[0], point[1] - origin[1]];
                let near = self.editing.tool().filter_distance();
                let Some(drawing) = &mut self.drawing else { return };
                if let Some(last) = drawing.points.last()
                    && (last[0] - at[0]).hypot(last[1] - at[1]) < near
                {
                    return;
                }
                drawing.points.push(at);
                out.flags |= flag::POINT_ONLY;
                out.stroke = Some(StrokeEffect::Point(at));
            }
            Drag::Move { id, start, original, .. } => {
                let delta = [point[0] - start[0], point[1] - start[1]];
                if !self.did_drag && delta[0].hypot(delta[1]) < 2.0 {
                    return;
                }
                let (id, original) = (*id, original.clone());
                self.begin_edit();
                self.move_item(id, original, delta, out);
            }
            Drag::Handle { id, handle, start, original } => {
                let delta = [point[0] - start[0], point[1] - start[1]];
                let (id, handle, start, original) = (*id, *handle, *start, original.clone());
                self.begin_edit();
                self.drag_handle(id, handle, &original, start, point, delta, out);
            }
        }
    }

    fn begin_edit(&mut self) {
        if !self.did_drag {
            self.did_drag = true;
            self.editing.begin_step();
        }
    }

    fn begin_gesture(&mut self) {
        if !self.gesture_stepped {
            self.gesture_stepped = true;
            self.editing.begin_step();
        }
    }

    fn move_item(&mut self, id: i64, original: Item, delta: Point, out: &mut Outcome) {
        let scale = self.viewport.scale();
        let offset = [delta[0] / scale, delta[1] / scale];
        let shifted = |point: Point| [point[0] + offset[0], point[1] + offset[1]];
        if let Content::Vector(vector) = original.content {
            let moved = Vector { start: shifted(vector.start), end: shifted(vector.end), ..vector };
            self.update_item(id, |item| item.content = Content::Vector(moved));
            return;
        }
        let moved =
            manipulation::moved(original.position, offset, self.viewport.image, self.viewport.size[0], scale);
        if (moved.snaps_x && !self.snap_x) || (moved.snaps_y && !self.snap_y) {
            out.flags |= flag::HAPTIC;
        }
        self.snap_x = moved.snaps_x;
        self.snap_y = moved.snaps_y;
        self.update_item(id, |item| item.position = moved.position);
    }

    #[allow(clippy::too_many_arguments)]
    fn drag_handle(
        &mut self,
        id: i64,
        handle: Handle,
        original: &Item,
        start: Point,
        point: Point,
        delta: Point,
        out: &mut Outcome,
    ) {
        let view_scale = self.viewport.scale();
        let delta = [delta[0] / view_scale, delta[1] / view_scale];
        match handle {
            Handle::ScaleRotate => {
                let center = self.viewport.canvas(original.position);
                let turned = manipulation::turned(original.scale, original.rotation, center, start, point);
                if turned.snaps && self.guide != Some(turned.rotation) {
                    out.flags |= flag::HAPTIC;
                }
                self.guide = turned.snaps.then_some(turned.rotation);
                self.update_item(id, |item| {
                    item.scale = turned.scale;
                    item.rotation = turned.rotation;
                });
            }
            Handle::Resize(dx, dy) => {
                let (size, keeps_aspect) = match &original.content {
                    Content::Shape(shape) => (shape.size, shape.kind == 2),
                    Content::Bubble(bubble) => (bubble.size, false),
                    _ => return,
                };
                let resize = Resize {
                    handle: [dx, dy],
                    delta,
                    scale: original.scale,
                    rotation: original.rotation,
                    minimum: manipulation::minimum_side(self.viewport.image),
                    keeps_aspect,
                };
                let (resized, shift) = manipulation::resized(size, resize);
                let position = [original.position[0] + shift[0], original.position[1] + shift[1]];
                self.update_item(id, |item| {
                    item.position = position;
                    match &mut item.content {
                        Content::Shape(shape) => shape.size = resized,
                        Content::Bubble(bubble) => {
                            bubble.size = resized;
                            bubble.tail[1] = smaller(bubble.tail[1], resized[1]);
                        }
                        _ => {}
                    }
                });
            }
            Handle::Tail => {
                let local = local_point(original, self.viewport.reference(point));
                self.update_item(id, |item| {
                    if let Content::Bubble(bubble) = &mut item.content {
                        bubble.tail = manipulation::tail(local, bubble.size);
                    }
                });
            }
            Handle::VectorStart | Handle::VectorEnd | Handle::VectorMid => {
                let Content::Vector(mut vector) = original.content else { return };
                let shifted = |point: Point| [point[0] + delta[0], point[1] + delta[1]];
                match handle {
                    Handle::VectorStart => vector.start = shifted(vector.start),
                    Handle::VectorEnd => vector.end = shifted(vector.end),
                    _ => {
                        let mid = mid_point(vector.start, vector.end, vector.mid);
                        vector.mid = normalized_mid(vector.start, vector.end, shifted(mid));
                    }
                }
                self.update_item(id, |item| item.content = Content::Vector(vector));
            }
        }
    }

    fn release(&mut self, out: &mut Outcome) {
        match std::mem::replace(&mut self.drag, Drag::None) {
            Drag::Stroke => {
                if let Some(drawing) = self.drawing.take() {
                    let stroke = drawing.stroke;
                    let mut has_head = true;
                    if stroke.action == action::ARROW {
                        let image = self.viewport.image;
                        let width = if stroke.canvas[0] >= 1.0 { stroke.canvas[0] } else { 1.0 };
                        let multiplier = image[0] / width;
                        let points: Vec<Point> =
                            drawing.points.iter().map(|point| point.map(|side| side * multiplier)).collect();
                        has_head = arrow_head(&points, stroke.width * multiplier, image[0], image[1]).is_some();
                    }
                    if has_head {
                        self.commit(Touch { number: stroke.number, action: stroke.action });
                        out.stroke = Some(StrokeEffect::Commit);
                    } else {
                        out.stroke = Some(StrokeEffect::Drop);
                    }
                }
            }
            Drag::Move { id, original, was_selected, .. } => {
                if !self.did_drag && original.is_reaction() {
                    out.ask = Some(Ask::ReactionPicker(id));
                } else if !self.did_drag && was_selected {
                    if original.is_badge() {
                        self.next_style(id);
                    } else {
                        out.ask = Some(Ask::Menu(id));
                    }
                }
            }
            _ => {}
        }
        self.reset_drag();
    }

    fn reset_drag(&mut self) {
        self.drag = Drag::None;
        self.snap_x = false;
        self.snap_y = false;
        self.guide = None;
        self.did_drag = false;
    }

    fn pinch(&mut self, magnification: f64, point: Point, ended: bool) {
        if self.editing.editing_id().is_some() {
            return;
        }
        let factor = 1.0 + magnification;
        match self.editing.selected() {
            Some(item) if !item.is_vector() => {
                let id = item.id;
                self.begin_gesture();
                let minimum = manipulation::minimum_side(self.viewport.image);
                self.update_item(id, |item| match &mut item.content {
                    Content::Shape(shape) => shape.size = manipulation::magnified(shape.size, factor, minimum),
                    Content::Bubble(bubble) => {
                        bubble.size = manipulation::magnified(bubble.size, factor, minimum);
                        bubble.tail[1] *= factor;
                    }
                    Content::Text(_) => item.scale = larger(0.1, item.scale * factor),
                    _ => item.scale = larger(0.05, item.scale * factor),
                });
            }
            Some(_) => {}
            None => self.viewport.set_zoom(self.viewport.zoom * factor, Some(point)),
        }
        if ended {
            self.gesture_stepped = false;
        }
    }

    fn twist(&mut self, degrees: f64, ended: bool) {
        if self.editing.editing_id().is_some() {
            return;
        }
        let Some(id) = self.editing.selected().filter(|item| !item.is_vector()).map(|item| item.id) else { return };
        self.begin_gesture();
        let delta = -degrees * std::f64::consts::PI / 180.0;
        self.update_item(id, |item| item.rotation += delta);
        if ended {
            self.gesture_stepped = false;
        }
    }

    fn restore(&mut self, direction: HistoryDirection, out: &mut Outcome) {
        if !self.editing.restore(direction) {
            out.flags |= flag::BEEP;
            return;
        }
        if matches!(self.drag, Drag::Move { .. } | Drag::Handle { .. }) {
            self.reset_drag();
        }
        self.gesture_stepped = false;
        if self.editing.touches.iter().any(Touch::blurs) {
            out.flags |= flag::NEEDS_BLUR;
        }
    }

    fn next_style(&mut self, id: i64) {
        if self.editing.entity(id).is_some_and(Item::is_badge) {
            self.editing.update(true, |state| state.update_entity(id, Item::next_badge_style));
        }
    }

    fn flip(&mut self, id: i64) {
        self.editing.update(true, |state| {
            state.update_entity(id, |item| match &mut item.content {
                Content::Sticker { .. } | Content::Reaction { .. } => item.mirrored = !item.mirrored,
                Content::Bubble(bubble) => bubble.tail[0] = 1.0 - bubble.tail[0],
                _ => {}
            });
        });
    }

    fn duplicate(&mut self, id: i64, new: i64, out: &mut Outcome) {
        self.finish_text(true);
        let Some(mut copy) = self.editing.entity(id).cloned() else { return };
        if matches!(copy.content, Content::Link { .. }) && !self.can_add(false, out) {
            return;
        }
        if copy.is_reaction() && !self.can_add(true, out) {
            return;
        }
        if self.editing.entity(new).is_some() {
            return;
        }
        copy.id = new;
        let side = copy.reference[0] * 0.1;
        let ways = [[side, side], [-side, -side], [side, -side], [-side, side]];
        let offset = self.free_shift(copy.middle(), 1, &ways).unwrap_or([side, side]);
        let shifted = |point: Point| [point[0] + offset[0], point[1] + offset[1]];
        if let Content::Vector(vector) = &mut copy.content {
            vector.start = shifted(vector.start);
            vector.end = shifted(vector.end);
        } else {
            copy.position = shifted(copy.position);
        }
        self.editing.add(copy);
    }

    fn change_selected_text(&mut self, out: &mut Outcome, change: impl FnOnce(&mut Text)) {
        let changed = self.editing.change_selected_text(|item| {
            if let Content::Text(text) = &mut item.content {
                change(text);
            }
        });
        if changed && let Some(item) = self.editing.selected() {
            out.ask = Some(Ask::Measure(item.id));
        }
    }

    fn ask_text_size(&self, out: &mut Outcome) {
        if let Some(item) = self.editing.selected()
            && matches!(item.content, Content::Text(_))
        {
            out.ask = Some(Ask::Measure(item.id));
        }
    }

    fn add_shape(&mut self, id: i64, kind: u8, size: [f64; 2], line_width: f64, tail: Point, half: f64) {
        let color = self.editing.drawing_color();
        let position = self.new_position(false);
        let content = match kind {
            0..=2 => Content::Shape(Shape { kind, draw: 1, color, line_width, size }),
            3 => Content::Bubble(Bubble { draw: 1, color, line_width, size, tail }),
            4 => Content::Vector(Vector {
                kind: 0,
                color,
                line_width,
                start: [position[0] - half, position[1]],
                end: [position[0] + half, position[1]],
                mid: [0.5, 0.0],
            }),
            _ => return,
        };
        let item = self.item(id, position, 1.0, content);
        self.add(item);
    }

    fn run(&mut self, command: Command, out: &mut Outcome) {
        match command {
            Command::Down { point, clicks, number } => self.press(point, clicks, number, out),
            Command::Drag { point } => self.drag_to(point, out),
            Command::Up => self.release(out),
            Command::Hold { number } => self.hold(number, out),
            Command::Menu { point } => {
                if self.editing.editing_id().is_none()
                    && let Some(id) = self.hit_item(point).map(|item| item.id)
                {
                    self.editing.update(false, |state| state.selected_id = Some(id));
                    out.ask = Some(Ask::Menu(id));
                }
            }
            Command::Pinch { magnification, point, ended } => self.pinch(magnification, point, ended),
            Command::Twist { degrees, ended } => self.twist(degrees, ended),
            Command::Pan { dx, dy } => {
                if self.viewport.zoom > 1.0 {
                    self.viewport.scroll(dx, dy);
                }
            }
            Command::Resize { view } => self.viewport.size = view,
            Command::ZoomOut => self.viewport.set_zoom(1.0, None),
            Command::Tool { tool } => {
                self.finish_text(true);
                if tool == Some(Tool::Blur) {
                    out.flags |= flag::NEEDS_BLUR;
                }
                self.editing.start_drawing(tool);
                if tool.is_some() {
                    out.flags |= flag::SAVE_TOOLS;
                }
            }
            Command::Size { value, last } => {
                let target = self.editing.set_size(value, last);
                if target == SettingTarget::Element {
                    self.ask_text_size(out);
                } else if last {
                    out.flags |= flag::SAVE_TOOLS;
                }
            }
            Command::PreviewSize { value } => {
                self.size_preview = match value {
                    Some(value) if self.editing.selected().is_none() => {
                        let image = self.viewport.image;
                        let marker = self.editing.tool() == Tool::Marker;
                        let size = value / self.viewport.zoom;
                        let diameter = stroke_width(marker, size, image[0], image[1]) * self.viewport.scale();
                        larger(4.0, diameter)
                    }
                    _ => 0.0,
                };
            }
            Command::Color { color, last } => {
                if self.editing.set_color(color, last) == SettingTarget::Tool && last {
                    out.flags |= flag::SAVE_TOOLS;
                }
            }
            Command::EndContinuous => self.editing.end_continuous_change(),
            Command::Undo => self.restore(HistoryDirection::Undo, out),
            Command::Redo => self.restore(HistoryDirection::Redo, out),
            Command::Clear => {
                self.editing.clear();
            }
            Command::Deselect => {
                if self.editing.selected_id.is_some() {
                    self.editing.update(false, |state| state.selected_id = None);
                }
            }
            Command::DeleteSelected => {
                self.editing.delete_selected();
            }
            Command::Delete { id } => {
                if self.editing.entity(id).is_some() {
                    self.editing.delete(id);
                }
            }
            Command::FlipSelected => {
                if let Some(id) = self.editing.selected().map(|item| item.id) {
                    self.flip(id);
                }
            }
            Command::Flip { id } => {
                if self.editing.entity(id).is_some() {
                    self.flip(id);
                }
            }
            Command::Front { id } => {
                if self.editing.entity(id).is_some() {
                    self.editing.move_to_front(id);
                }
            }
            Command::Duplicate { id, new } => self.duplicate(id, new, out),
            Command::DrawType { draw } => {
                self.editing.change_selected(|item| match &mut item.content {
                    Content::Shape(shape) => shape.draw = draw,
                    Content::Bubble(bubble) => bubble.draw = draw,
                    _ => {}
                });
            }
            Command::VectorType { kind } => {
                if self.editing.selected().is_some_and(Item::is_vector) {
                    self.editing.change_selected(|item| {
                        if let Content::Vector(vector) = &mut item.content {
                            vector.kind = kind;
                        }
                    });
                }
            }
            Command::TextStyle { style } => self.change_selected_text(out, |text| text.style = style),
            Command::TextAlignment { alignment } => {
                self.change_selected_text(out, |text| text.alignment = alignment)
            }
            Command::TextFont { font } => self.change_selected_text(out, |text| text.font = font),
            Command::AddText { id } => {
                self.finish_text(true);
                if self.editing.entity(id).is_some() {
                    return;
                }
                let text = Text {
                    style: 1,
                    font: 0,
                    alignment: 1,
                    color: Color::WHITE,
                    font_size: 0.08,
                    width: (self.viewport.image[0] * 0.9).floor(),
                    string: Arc::from(""),
                };
                let scale = 1.0 / self.viewport.zoom;
                let item = self.item(id, self.new_position(true), scale, Content::Text(text));
                self.editing.start_text(item);
                out.ask = Some(Ask::Measure(id));
            }
            Command::AddShape { id, kind, size, line_width, tail, half } => {
                self.add_shape(id, kind, size, line_width, tail, half)
            }
            Command::AddSticker { id, payload, image, point } => {
                if point.is_some() {
                    self.finish_text(true);
                }
                let bounds = crate::element::reaction_size(self.viewport.image);
                let wide = bounds[0] / larger(1.0, image[0]);
                let high = bounds[1] / larger(1.0, image[1]);
                let fit = smaller(wide, high);
                let base = image.map(|side| (side * fit).floor());
                let position = match point {
                    Some(point) => self.viewport.reference(point),
                    None => self.new_position(false),
                };
                let scale = 1.0 / self.viewport.zoom;
                let mut item = self.item(id, position, scale, Content::Sticker { base, camera_inset: false });
                item.payload = payload;
                self.add(item);
            }
            Command::AddBadge { id, payload, content, measured } => {
                let reaction = matches!(content, Content::Reaction { .. });
                if (reaction || matches!(content, Content::Link { .. })) && !self.can_add(reaction, out) {
                    out.released.push(payload);
                    return;
                }
                let scale = if reaction { 1.175 } else { 1.0 } / self.viewport.zoom;
                let position = self.new_position(!reaction);
                let mut item = self.item(id, position, scale, content);
                item.payload = payload;
                item.measured = measured;
                self.add(item);
                if reaction {
                    out.ask = Some(Ask::ReactionPicker(id));
                }
            }
            Command::AskAdd { reaction } => {
                self.can_add(reaction, out);
            }
            Command::Typed { string, measured } => {
                if let Some(id) = self.editing.editing_id() {
                    self.update_item(id, |item| {
                        if let Content::Text(text) = &mut item.content {
                            text.string = Arc::from(string);
                            item.measured = measured;
                        }
                    });
                }
            }
            Command::FinishText { commit } => self.finish_text(commit),
            Command::EditText { id } => {
                self.editing.edit_text(id);
            }
            Command::NextStyle { id } => self.next_style(id),
            Command::Payload { id, payload, preview, measured, select } => {
                if self.editing.entity(id).is_none() {
                    out.released.extend((!self.live.contains(&payload)).then_some(payload));
                    return;
                }
                self.keep(payload);
                self.editing.update(true, |state| {
                    state.update_entity(id, |item| {
                        item.payload = payload;
                        item.measured = measured;
                        if let Content::Link { look, preview: shown } = &mut item.content {
                            *shown = preview;
                            if preview && look.style != style::BLACK {
                                look.style = style::WHITE;
                            }
                        }
                    });
                    if select {
                        state.selected_id = Some(id);
                    }
                });
                self.sweep(out);
            }
            Command::Measured { id, size } => self.update_item(id, |item| item.measured = size),
            Command::Preview { point, id } => {
                let image = self.viewport.image;
                let reference = [point[0] * image[0], point[1] * image[1]];
                let at = self.viewport.canvas(reference);
                if let Some(item) = self.hit_item(at) {
                    let (hit, reaction) = (item.id, item.is_reaction());
                    self.editing.update(false, |state| state.selected_id = Some(hit));
                    if reaction {
                        out.ask = Some(Ask::ReactionPicker(hit));
                    }
                } else {
                    self.run(Command::AddText { id }, out);
                }
            }
            Command::PrepareCancel => {
                if self.has_changes() {
                    out.flags |= flag::HAS_CHANGES;
                }
            }
            Command::Close => {}
        }
    }
}

/// Cheap multiplicative hasher for the stroke numbers and `Arc` addresses that
/// `sweep` collects; those keys are never attacker-chosen.
#[derive(Default)]
struct NumberHasher(u64);

impl Hasher for NumberHasher {
    fn finish(&self) -> u64 {
        // Aligned addresses have zero low bits; move the well mixed high bits down.
        self.0.rotate_left(26)
    }

    fn write(&mut self, bytes: &[u8]) {
        for &byte in bytes {
            self.write_u64(u64::from(byte));
        }
    }

    fn write_u64(&mut self, value: u64) {
        self.0 = (self.0.rotate_left(5) ^ value).wrapping_mul(0x517c_c1b7_2722_0a95);
    }

    fn write_usize(&mut self, value: usize) {
        self.write_u64(value as u64);
    }
}
