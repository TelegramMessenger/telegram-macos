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

impl Style {
    fn apply(&mut self, format: Format) {
        use Format::*;
        match format {
            Base { face_and_ink, strike, underline, link } => {
                self.face_and_ink = face_and_ink;
                self.strike = strike;
                self.underline = underline;
                self.link = link;
            }
            Strike => self.strike = true,
            Underline => self.underline = true,
            Spoiler => self.spoiler = true,
            Monospace => self.monospace = true,
            Link(key) => self.link = Some(key),
            Sticker(key) => self.sticker = key,
            Quote(key) => self.quote = Some(key),
            Language(key) => self.language = Some(key),
            Emoji(key) => self.emoji = Some(key),
            Boundary => {}
        }
    }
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
        let mut style = Style::default();
        for heap in
            [&mut self.base, &mut self.link, &mut self.sticker, &mut self.quote, &mut self.language, &mut self.emoji]
        {
            while let Some(&i) = heap.peek() {
                if layers[i].range.end > start {
                    style.apply(layers[i].format);
                    break;
                }
                heap.pop();
            }
        }
        style.strike |= start < self.strike;
        style.underline |= start < self.underline;
        style.spoiler = start < self.spoiler;
        style.monospace = start < self.monospace;
        style
    }
}

fn emit(result: &mut Vec<Piece>, range: Range<usize>, style: Style) {
    let continues = style.emoji.is_none() && result.last().is_some_and(|last| last.style == style);
    result.push(Piece { range, style, continues });
}

fn ordered(length: usize, mut layers: &[Layer]) -> Option<Vec<Piece>> {
    let mut base = Style::default();
    if let Some((first, rest)) = layers.split_first()
        && matches!(first.format, Format::Base { .. })
        && first.range == (0..length)
    {
        base.apply(first.format);
        layers = rest;
    }
    let mut end = 0;
    let mut count = 0;
    for layer in layers {
        if layer.range.start < end || layer.range.is_empty() || layer.range.end > length {
            return None;
        }
        count += 1 + usize::from(layer.range.start > end);
        end = layer.range.end;
    }
    let mut result = Vec::with_capacity(count + usize::from(end < length));
    let mut start = 0;
    for layer in layers {
        if start < layer.range.start {
            emit(&mut result, start..layer.range.start, base);
        }
        let mut style = base;
        style.apply(layer.format);
        emit(&mut result, layer.range.clone(), style);
        start = layer.range.end;
    }
    if start < length {
        emit(&mut result, start..length, base);
    }
    Some(result)
}

pub fn pieces(length: usize, layers: &[Layer]) -> Vec<Piece> {
    if let Some(result) = ordered(length, layers) {
        return result;
    }
    let mut cuts = Vec::with_capacity(2 * layers.len());
    for (i, layer) in layers.iter().enumerate() {
        cuts.push((layer.range.start.min(length), i));
        cuts.push((layer.range.end.min(length), i));
    }
    cuts.sort_unstable();
    let mut cuts = cuts.into_iter().peekable();
    let mut active = Active::default();
    let mut result = Vec::new();
    let mut start = 0;
    while start < length {
        while let Some((_, i)) = cuts.next_if(|&(at, _)| at == start) {
            if layers[i].range.start == start && layers[i].range.end > start {
                active.add(i, &layers[i]);
            }
        }
        let end = cuts.peek().map_or(length, |&(at, _)| at);
        let style = active.style(layers, start);
        emit(&mut result, start..end, style);
        start = end;
    }
    result
}
