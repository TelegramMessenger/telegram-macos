use crate::element::{Bubble, Content, Item, Look, Shape, Text, Vector};
use crate::session::{Ask, Command, Handle, Outcome, Session, Setup, StrokeEffect, Touch, flag, topmost};
use crate::{Color, Element, Tool, ToolSettings};
use std::sync::Arc;

pub const STEP_WORDS: usize = 256;

const ITEM_WORDS: usize = 12;

struct Reader<'a> {
    words: &'a [[u8; 8]],
}

impl<'a> Reader<'a> {
    fn new(input: &'a [u8]) -> Option<Self> {
        let (words, []) = input.as_chunks::<8>() else { return None };
        Some(Self { words })
    }

    fn word(&mut self) -> Option<u64> {
        let (first, rest) = self.words.split_first()?;
        self.words = rest;
        Some(u64::from_ne_bytes(*first))
    }

    fn below(&mut self, limit: u8) -> Option<u8> {
        u8::try_from(self.word()?).ok().filter(|&value| value < limit)
    }

    fn id(&mut self) -> Option<i64> {
        self.word().map(u64::cast_signed)
    }

    fn flag(&mut self) -> Option<bool> {
        self.below(2).map(|value| value == 1)
    }

    fn number(&mut self) -> Option<f64> {
        self.word().map(f64::from_bits)
    }

    fn pair(&mut self) -> Option<[f64; 2]> {
        Some([self.number()?, self.number()?])
    }

    fn color(&mut self) -> Option<Color> {
        Some(Color { red: self.number()?, green: self.number()?, blue: self.number()?, alpha: self.number()? })
    }

    fn optional_color(&mut self) -> Option<Option<Color>> {
        let has = self.flag()?;
        let color = self.color()?;
        Some(has.then_some(color))
    }

    fn look(&mut self) -> Option<Look> {
        Some(Look { style: self.below(4)?, custom: self.optional_color()? })
    }

    fn count(&mut self, least_words: usize) -> Option<usize> {
        let count = usize::try_from(self.word()?).ok()?;
        (count.checked_mul(least_words)? <= self.words.len()).then_some(count)
    }

    fn string(&mut self) -> Option<&'a str> {
        let length = usize::try_from(self.word()?).ok()?;
        let (taken, rest) = self.words.split_at_checked(length.div_ceil(8))?;
        self.words = rest;
        std::str::from_utf8(taken.as_flattened().get(..length)?).ok()
    }

    fn content(&mut self, kind: u8) -> Option<Content> {
        Some(match kind {
            0 => Content::Text(Text {
                style: self.below(3)?,
                font: self.below(8)?,
                alignment: self.below(3)?,
                color: self.color()?,
                font_size: self.number()?,
                width: self.number()?,
                string: Arc::from(self.string()?),
            }),
            1 => Content::Sticker { base: self.pair()?, camera_inset: self.flag()? },
            2 => Content::Location(self.look()?),
            3 => Content::Link { look: self.look()?, preview: self.flag()? },
            4 => Content::Reaction { dark: self.flag()? },
            5 => Content::Weather(self.look()?),
            6 => Content::Shape(Shape {
                kind: self.below(3)?,
                draw: self.below(2)?,
                color: self.color()?,
                line_width: self.number()?,
                size: self.pair()?,
            }),
            7 => Content::Bubble(Bubble {
                draw: self.below(2)?,
                color: self.color()?,
                line_width: self.number()?,
                size: self.pair()?,
                tail: self.pair()?,
            }),
            8 => Content::Vector(Vector {
                kind: self.below(3)?,
                color: self.color()?,
                line_width: self.number()?,
                start: self.pair()?,
                end: self.pair()?,
                mid: self.pair()?,
            }),
            _ => return None,
        })
    }

    fn items(&mut self) -> Option<Vec<Item>> {
        let count = self.count(ITEM_WORDS)?;
        let mut items = Vec::with_capacity(count);
        for _ in 0..count {
            items.push(self.item()?);
        }
        Some(items)
    }

    fn item(&mut self) -> Option<Item> {
        let id = self.id()?;
        let payload = self.word()?;
        let kind = self.below(9)?;
        let position = self.pair()?;
        let scale = self.number()?;
        let rotation = self.number()?;
        let mirrored = self.flag()?;
        let reference = self.pair()?;
        let measured = self.pair()?;
        let content = self.content(kind)?;
        Some(Item { id, payload, position, scale, rotation, mirrored, reference, measured, content })
    }
}

pub fn open(input: &[u8]) -> Option<Session> {
    let mut reader = Reader::new(input)?;
    let view = reader.pair()?;
    let image = reader.pair()?;
    let tool = reader.word()?;
    let mut saved = [None; 6];
    for state in &mut saved {
        if reader.flag()? {
            *state = Some([reader.number()?, reader.number()?, reader.number()?, reader.number()?, reader.number()?]);
        }
    }
    let settings = ToolSettings::saved(saved, i64::try_from(tool).ok()?);
    let max_links = reader.word()?;
    let max_reactions = reader.word()?;
    let count = reader.count(2)?;
    let mut touches = Vec::with_capacity(count);
    for _ in 0..count {
        touches.push(Touch { number: reader.word()?, action: reader.below(9)? });
    }
    let items = reader.items()?;
    reader.words.is_empty().then(|| Session::new(Setup { view, image, settings, max_links, max_reactions, touches, items }))
}

pub fn hit(input: &[u8], output: &mut [u8]) -> bool {
    let Some(mut reader) = Reader::new(input) else { return false };
    let (Some(point), Some(items)) = (reader.pair(), reader.items()) else { return false };
    let found = topmost(&items, point).filter(|_| reader.words.is_empty());
    let (Some(index), Some(word)) = (found, output.first_chunk_mut::<8>()) else { return false };
    *word = (index as u64).to_ne_bytes();
    true
}

pub fn command(input: &[u8]) -> Option<Command> {
    let mut r = Reader::new(input)?;
    let command = match r.word()? {
        0 => Command::Down { point: r.pair()?, clicks: r.word()?, number: r.word()? },
        1 => Command::Drag { point: r.pair()? },
        2 => Command::Up,
        3 => Command::Hold { number: r.word()? },
        4 => Command::Menu { point: r.pair()? },
        5 => Command::Pinch { magnification: r.number()?, point: r.pair()?, ended: r.flag()? },
        6 => Command::Twist { degrees: r.number()?, ended: r.flag()? },
        7 => Command::Pan { dx: r.number()?, dy: r.number()? },
        8 => Command::Resize { view: r.pair()? },
        9 => Command::ZoomOut,
        10 => {
            let tool = r.below(7)?;
            Command::Tool { tool: Tool::ALL.get(usize::from(tool)).copied() }
        }
        11 => Command::Size { value: r.number()?, last: r.flag()? },
        12 => {
            let has = r.flag()?;
            let value = r.number()?;
            Command::PreviewSize { value: has.then_some(value) }
        }
        13 => Command::Color { color: r.color()?, last: r.flag()? },
        14 => Command::EndContinuous,
        15 => Command::Undo,
        16 => Command::Redo,
        17 => Command::Clear,
        18 => Command::Deselect,
        19 => Command::DeleteSelected,
        20 => Command::Delete { id: r.id()? },
        21 => Command::FlipSelected,
        22 => Command::Flip { id: r.id()? },
        23 => Command::Front { id: r.id()? },
        24 => Command::Duplicate { id: r.id()?, new: r.id()? },
        25 => Command::DrawType { draw: r.below(2)? },
        26 => Command::VectorType { kind: r.below(3)? },
        27 => Command::TextStyle { style: r.below(3)? },
        28 => Command::TextAlignment { alignment: r.below(3)? },
        29 => Command::TextFont { font: r.below(8)? },
        30 => Command::AddText { id: r.id()? },
        31 => Command::AddShape {
            id: r.id()?,
            kind: r.below(5)?,
            size: r.pair()?,
            line_width: r.number()?,
            tail: r.pair()?,
            half: r.number()?,
        },
        32 => {
            let (id, payload, image) = (r.id()?, r.word()?, r.pair()?);
            let has = r.flag()?;
            let point = r.pair()?;
            Command::AddSticker { id, payload, image, point: has.then_some(point) }
        }
        33 => {
            let (id, payload, kind) = (r.id()?, r.word()?, r.below(6)?);
            if kind < 2 {
                return None;
            }
            let content = r.content(kind)?;
            Command::AddBadge { id, payload, content, measured: r.pair()? }
        }
        34 => Command::AskAdd { reaction: r.flag()? },
        35 => {
            let measured = r.pair()?;
            Command::Typed { string: r.string()?.to_owned(), measured }
        }
        36 => Command::FinishText { commit: r.flag()? },
        37 => Command::EditText { id: r.id()? },
        38 => Command::Payload {
            id: r.id()?,
            payload: r.word()?,
            preview: r.flag()?,
            measured: r.pair()?,
            select: r.flag()?,
        },
        39 => Command::Measured { id: r.id()?, size: r.pair()? },
        40 => Command::Preview { point: r.pair()?, id: r.id()? },
        41 => Command::PrepareCancel,
        42 => Command::Close,
        43 => Command::NextStyle { id: r.id()? },
        _ => return None,
    };
    r.words.is_empty().then_some(command)
}

struct Writer(Vec<u64>);

impl Writer {
    fn word(&mut self, value: u64) {
        self.0.push(value);
    }

    fn id(&mut self, value: i64) {
        self.word(value.cast_unsigned());
    }

    fn flag(&mut self, value: bool) {
        self.word(u64::from(value));
    }

    fn number(&mut self, value: f64) {
        self.word(value.to_bits());
    }

    fn numbers(&mut self, values: &[f64]) {
        self.0.extend(values.iter().map(|value| value.to_bits()));
    }

    fn color(&mut self, color: Color) {
        self.numbers(&[color.red, color.green, color.blue, color.alpha]);
    }

    fn optional_color(&mut self, color: Option<Color>) {
        self.flag(color.is_some());
        self.color(color.unwrap_or(Color { red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0 }));
    }

    fn look(&mut self, look: Look) {
        self.word(u64::from(look.style));
        self.optional_color(look.custom);
    }

    fn string(&mut self, string: &str) {
        self.word(string.len() as u64);
        for chunk in string.as_bytes().chunks(8) {
            let mut word = [0; 8];
            word[..chunk.len()].copy_from_slice(chunk);
            self.word(u64::from_ne_bytes(word));
        }
    }

    fn item(&mut self, item: &Item, with_string: bool) {
        self.id(item.id);
        self.word(item.payload);
        self.word(u64::from(kind(&item.content)));
        self.numbers(&item.position);
        self.number(item.scale);
        self.number(item.rotation);
        self.flag(item.mirrored);
        self.numbers(&item.reference);
        self.numbers(&item.measured);
        match &item.content {
            Content::Text(text) => {
                self.word(u64::from(text.style));
                self.word(u64::from(text.font));
                self.word(u64::from(text.alignment));
                self.color(text.color);
                self.numbers(&[text.font_size, text.width]);
                if with_string {
                    self.string(&text.string);
                }
            }
            Content::Sticker { base, camera_inset } => {
                self.numbers(base);
                self.flag(*camera_inset);
            }
            Content::Location(look) | Content::Weather(look) => self.look(*look),
            Content::Link { look, preview } => {
                self.look(*look);
                self.flag(*preview);
            }
            Content::Reaction { dark } => self.flag(*dark),
            Content::Shape(shape) => {
                self.word(u64::from(shape.kind));
                self.word(u64::from(shape.draw));
                self.color(shape.color);
                self.number(shape.line_width);
                self.numbers(&shape.size);
            }
            Content::Bubble(bubble) => {
                self.word(u64::from(bubble.draw));
                self.color(bubble.color);
                self.number(bubble.line_width);
                self.numbers(&bubble.size);
                self.numbers(&bubble.tail);
            }
            Content::Vector(vector) => {
                self.word(u64::from(vector.kind));
                self.color(vector.color);
                self.number(vector.line_width);
                self.numbers(&vector.start);
                self.numbers(&vector.end);
                self.numbers(&vector.mid);
            }
        }
    }

    fn finish(mut self, output: &mut [u8]) -> bool {
        let total = self.0.len() as u64;
        self.0[0] = total;
        let Some((words, _)) = output.split_at_mut_checked(self.0.len() * 8) else {
            let Some(first) = output.first_chunk_mut::<8>() else { return false };
            *first = total.to_ne_bytes();
            return true;
        };
        for (word, value) in words.as_chunks_mut::<8>().0.iter_mut().zip(self.0) {
            *word = value.to_ne_bytes();
        }
        true
    }
}

fn kind(content: &Content) -> u8 {
    match content {
        Content::Text(_) => 0,
        Content::Sticker { .. } => 1,
        Content::Location(_) => 2,
        Content::Link { .. } => 3,
        Content::Reaction { .. } => 4,
        Content::Weather(_) => 5,
        Content::Shape(_) => 6,
        Content::Bubble(_) => 7,
        Content::Vector(_) => 8,
    }
}

pub fn step(session: &mut Session, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() / 8 < STEP_WORDS + session.held() {
        return false;
    }
    let Some(command) = command(input) else { return false };
    let outcome = session.step(command);
    if let (flag::POINT_ONLY, Some(StrokeEffect::Point([x, y]))) = (outcome.flags, outcome.stroke) {
        let words = [4, outcome.flags, x.to_bits(), y.to_bits()];
        for (word, value) in output.as_chunks_mut::<8>().0.iter_mut().zip(words) {
            *word = value.to_ne_bytes();
        }
        return true;
    }
    let (full, page_end) = answer(session, &outcome);
    let idle = outcome.flags == 0
        && outcome.stroke.is_none()
        && outcome.ask.is_none()
        && outcome.changed.is_none()
        && outcome.released.is_empty();
    let page = &full.0[2..page_end];
    if idle && session.sent_page == page {
        return Writer(vec![0, flag::UNCHANGED]).finish(output);
    }
    session.sent_page = page.to_vec();
    full.finish(output)
}

fn answer(session: &Session, outcome: &Outcome) -> (Writer, usize) {
    let editing = &session.editing;
    let mut w = Writer(Vec::with_capacity(STEP_WORDS + outcome.released.len()));
    w.word(0);
    w.word(outcome.flags);
    w.word(editing.tool() as u64);
    for state in Tool::ALL.map(|tool| editing.settings().state(tool)) {
        w.color(state.color);
        w.number(state.size);
    }
    w.word(
        u64::from(editing.can_undo())
            | u64::from(editing.can_redo()) << 1
            | u64::from(editing.can_clear()) << 2
            | u64::from(editing.editing_id().is_some()) << 3
            | u64::from(editing.selected().is_some()) << 4,
    );
    let selected = editing.selected();
    w.id(selected.map_or(0, |item| item.id));
    w.word(selected.map_or(u64::MAX, |item| u64::from(kind(&item.content))));
    w.id(editing.editing_id().unwrap_or(0));
    let frame = session.viewport.frame();
    w.number(session.viewport.zoom);
    w.numbers(&frame.origin);
    w.numbers(&frame.size);
    w.number(session.viewport.scale());
    w.color(editing.current_color());
    let size = editing.current_size();
    w.flag(size.is_some());
    w.number(size.unwrap_or(0.0));
    let (mut draw, mut vector, mut text) = (1, 0, None);
    match selected.map(|item| &item.content) {
        Some(Content::Shape(shape)) => draw = shape.draw,
        Some(Content::Bubble(bubble)) => draw = bubble.draw,
        Some(Content::Vector(value)) => vector = value.kind,
        Some(Content::Text(value)) => text = Some([value.style, value.alignment, value.font]),
        _ => {}
    }
    w.word(u64::from(draw));
    w.word(u64::from(vector));
    for value in text.map_or([u64::MAX; 3], |values| values.map(u64::from)) {
        w.word(value);
    }
    w.number(session.size_preview);
    let selection = session.selection();
    w.word(
        u64::from(session.snap_x)
            | u64::from(session.snap_y) << 1
            | u64::from(session.guide.is_some()) << 2
            | u64::from(selection.is_some()) << 3,
    );
    w.number(session.guide.unwrap_or(0.0));
    if let Some(selection) = selection {
        w.numbers(&selection.center);
        let outline = selection.outline;
        w.word(outline.map_or(0, |outline| 1 + u64::from(outline.ellipse)));
        if let Some(outline) = outline {
            w.numbers(&outline.center);
            w.numbers(&outline.size);
            w.number(outline.rotation);
        }
        w.word(selection.handles.len() as u64);
        for (handle, point) in selection.handles {
            let (kind, dx, dy) = match handle {
                Handle::ScaleRotate => (0, 0, 0),
                Handle::Resize(dx, dy) => (1, dx, dy),
                Handle::Tail => (2, 0, 0),
                Handle::VectorStart => (3, 0, 0),
                Handle::VectorEnd => (4, 0, 0),
                Handle::VectorMid => (5, 0, 0),
            };
            w.word(kind);
            w.id(i64::from(dx));
            w.id(i64::from(dy));
            w.numbers(&point);
        }
    }
    let page_end = w.0.len();
    match outcome.stroke {
        None => w.word(0),
        Some(StrokeEffect::Point(point)) => {
            w.word(2);
            w.numbers(&point);
        }
        Some(StrokeEffect::Commit) => w.word(3),
        Some(StrokeEffect::Drop) => w.word(4),
        Some(StrokeEffect::Begin(stroke) | StrokeEffect::Fill(stroke)) => {
            w.word(if matches!(outcome.stroke, Some(StrokeEffect::Fill(_))) { 5 } else { 1 });
            w.word(stroke.number);
            w.word(u64::from(stroke.action));
            w.numbers(&stroke.point);
            w.numbers(&stroke.canvas);
            w.number(stroke.width);
            w.color(stroke.color);
        }
    }
    let (ask, id) = match outcome.ask {
        None => (0, 0),
        Some(Ask::Menu(id)) => (1, id),
        Some(Ask::ReactionPicker(id)) => (2, id),
        Some(Ask::Measure(id)) => (3, id),
    };
    w.word(ask);
    w.id(id);
    match outcome.changed.and_then(|index| editing.entities.get(index)) {
        None => w.word(0),
        Some(item) => {
            w.word(1 + u64::from(item.typed_text().is_some()));
            w.item(item, false);
        }
    }
    w.word(outcome.released.len() as u64);
    w.0.extend_from_slice(&outcome.released);
    (w, page_end)
}

pub fn list(session: &Session, output: &mut [u8]) -> bool {
    let editing = &session.editing;
    let mut w = Writer(Vec::new());
    w.word(0);
    if session.is_closed() {
        w.word(0);
        w.word(0);
        return w.finish(output);
    }
    w.word(editing.touches.len() as u64);
    for touch in editing.touches.iter() {
        w.word(touch.number);
        w.word(u64::from(touch.action));
    }
    w.word(editing.entities.len() as u64);
    for item in editing.entities.iter() {
        w.item(item, true);
    }
    w.finish(output)
}
