use std::collections::BinaryHeap;
use std::ops::Range;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Style {
    pub face_and_ink: u32,
    pub strike: bool,
    pub underline: bool,
    pub spoiler: bool,
    pub monospace: bool,
    pub link: Option<u32>,
    pub sticker: Option<u32>,
    pub quote: Option<u32>,
    pub language: Option<u32>,
    pub emoji: Option<u32>,
}

#[derive(Clone, Copy, Debug)]
pub enum Format {
    Base { face_and_ink: u32, strike: bool, underline: bool, link: Option<u32> },
    Strike,
    Underline,
    Spoiler,
    Monospace,
    Link(u32),
    Sticker(Option<u32>),
    Quote(u32),
    Language(u32),
    Emoji(u32),
    Boundary,
}

#[derive(Debug)]
pub struct Layer {
    pub range: Range<usize>,
    pub format: Format,
}

#[derive(Debug, Eq, PartialEq)]
pub struct Piece {
    pub range: Range<usize>,
    pub style: Style,
    pub continues: bool,
}

#[derive(Default)]
struct Active {
    base: BinaryHeap<usize>,
    link: BinaryHeap<usize>,
    sticker: BinaryHeap<usize>,
    quote: BinaryHeap<usize>,
    language: BinaryHeap<usize>,
    emoji: BinaryHeap<usize>,
    strike: usize,
    underline: usize,
    spoiler: usize,
    monospace: usize,
}

impl Active {
    fn add(&mut self, i: usize, layer: &Layer) {
        use Format::*;
        let end = layer.range.end;
        match layer.format {
            Base { .. } => self.base.push(i),
            Strike => self.strike = self.strike.max(end),
            Underline => self.underline = self.underline.max(end),
            Spoiler => self.spoiler = self.spoiler.max(end),
            Monospace => self.monospace = self.monospace.max(end),
            Link(_) => self.link.push(i),
            Sticker(_) => self.sticker.push(i),
            Quote(_) => self.quote.push(i),
            Language(_) => self.language.push(i),
            Emoji(_) => self.emoji.push(i),
            Boundary => {}
        }
    }

    fn style(&mut self, layers: &[Layer], start: usize) -> Style {
        use Format::*;
        let last = |heap: &mut BinaryHeap<usize>| {
            while let Some(&i) = heap.peek() {
                if layers[i].range.end > start {
                    return Some(layers[i].format);
                }
                heap.pop();
            }
            None
        };
        let mut style = Style::default();
        if let Some(Base { face_and_ink, strike, underline, link }) = last(&mut self.base) {
            style.face_and_ink = face_and_ink;
            style.strike = strike;
            style.underline = underline;
            style.link = link;
        }
        style.strike |= start < self.strike;
        style.underline |= start < self.underline;
        style.spoiler = start < self.spoiler;
        style.monospace = start < self.monospace;
        if let Some(Link(key)) = last(&mut self.link) {
            style.link = Some(key);
        }
        if let Some(Sticker(key)) = last(&mut self.sticker) {
            style.sticker = key;
        }
        if let Some(Quote(key)) = last(&mut self.quote) {
            style.quote = Some(key);
        }
        if let Some(Language(key)) = last(&mut self.language) {
            style.language = Some(key);
        }
        if let Some(Emoji(key)) = last(&mut self.emoji) {
            style.emoji = Some(key);
        }
        style
    }
}

pub fn pieces(length: usize, layers: &[Layer]) -> Vec<Piece> {
    let mut cuts = Vec::new();
    for (i, layer) in layers.iter().enumerate() {
        cuts.push((layer.range.start.min(length), i));
        cuts.push((layer.range.end.min(length), i));
    }
    cuts.sort_unstable();
    let mut cuts = cuts.into_iter().peekable();
    let mut active = Active::default();
    let mut result = Vec::new();
    let mut previous = None;
    let mut start = 0;
    while start < length {
        while let Some((_, i)) = cuts.next_if(|&(at, _)| at == start) {
            if layers[i].range.start == start && layers[i].range.end > start {
                active.add(i, &layers[i]);
            }
        }
        let end = cuts.peek().map_or(length, |&(at, _)| at);
        let style = active.style(layers, start);
        let continues = style.emoji.is_none() && previous == Some(style);
        result.push(Piece { range: start..end, style, continues });
        previous = Some(style);
        start = end;
    }
    result
}
