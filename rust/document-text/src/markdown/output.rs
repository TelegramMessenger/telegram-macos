use std::ops::Range;

use super::{
    Component, ComponentKind, Markdown, Run,
    blocks::{Block, Kind},
    html, style,
    text::BYTES_PER_ITEM,
};
use crate::{
    Refused, Span,
    address::{Address, Known, encoded, judge},
    letters::{is_same, utf16_length},
};

const MOST_UNITS: usize = 400_000;
const MOST_RUNS: usize = 20_000;
const MOST_COMPONENTS: usize = 10_000;
const HIGHEST_COMPONENT: usize = 100_000;
const DEEPEST: u8 = 128;
const HIGHEST_VALUE: u32 = 1_000_000_000;
const LONGEST_HINT: usize = 32_768;
const MOST_COLUMNS: usize = 32;
const LONGEST_STRING: usize = 2_097_152;
const MOST_STRINGS: usize = 16_777_216;

pub(super) struct Place<'a> {
    pub(super) destination: &'a [u8],
    pub(super) title: &'a [u8],
    pub(super) is_image: bool,
}

#[derive(Clone)]
struct Link {
    text: Range<usize>,
    is_safe: bool,
}

#[derive(Default)]
struct Last {
    link: Option<Range<usize>>,
    image: Option<Range<usize>>,
    title: Range<usize>,
}

struct HtmlRun {
    index: usize,
    source: Range<usize>,
}

pub(super) struct Output<'a> {
    text: Vec<u8>,
    strings: Vec<u8>,
    columns: Vec<u8>,
    length: usize,
    runs: Vec<Run>,
    last: Last,
    html: Vec<HtmlRun>,
    components: Vec<Component>,
    nearest: Vec<u32>,
    component: u32,
    written: Vec<u8>,
    link: Option<Link>,
    ask: &'a mut dyn FnMut(&[u8]) -> Option<Address>,
}

impl<'a> Output<'a> {
    pub(super) fn new(size: usize, columns: Vec<u8>, ask: &'a mut dyn FnMut(&[u8]) -> Option<Address>) -> Self {
        Self {
            text: Vec::with_capacity(size),
            strings: Vec::new(),
            columns,
            length: 0,
            runs: Vec::with_capacity(size / BYTES_PER_ITEM),
            last: Last::default(),
            html: Vec::new(),
            components: Vec::new(),
            nearest: Vec::new(),
            component: 0,
            written: Vec::new(),
            link: None,
            ask,
        }
    }

    pub(super) fn begin(&mut self, block: &Block, text: &[u8]) {
        let parent = self.nearest.get(block.parent as usize).copied().unwrap_or(0);
        self.component = parent;
        if !block.is_removed
            && let Some((kind, value)) = described(block)
        {
            let hint = match block.kind {
                Kind::FencedCode { info, .. } if !info.range().is_empty() => {
                    Some(self.push_string(&text[info.range()]).into())
                }
                _ => None,
            };
            let columns = match block.kind {
                Kind::Table { columns } => columns,
                _ => Span::default(),
            };
            self.components.push(Component { parent, value, hint, columns, kind, depth: self.depth(parent) + 1 });
            self.component = self.components.len() as u32;
        }
        self.nearest.push(self.component);
    }

    fn depth(&self, component: u32) -> u8 {
        match component {
            0 => 0,
            _ => self.components[component as usize - 1].depth,
        }
    }

    fn push_string(&mut self, text: &[u8]) -> Range<usize> {
        let start = self.strings.len();
        self.strings.extend_from_slice(text);
        start..self.strings.len()
    }

    pub(super) fn add(&mut self, text: &[u8], style: u16, place: Option<&Place>) -> Result<(), Refused> {
        if text.is_empty() {
            return Ok(());
        }
        let length = utf16_length(text);
        if length > MOST_UNITS - self.length {
            return Err(Refused);
        }
        let start = self.text.len();
        self.text.extend_from_slice(text);
        let location = self.length as u32;
        self.length += length;

        let mut link = None;
        let mut image = None;
        let mut title: &[u8] = b"";
        if let Some(place) = place {
            title = place.title;
            match place.is_image {
                true => image = self.find_link(place.destination),
                false => link = self.find_link(place.destination),
            }
        }
        if let Some(last) = self.runs.last_mut()
            && last.style == style
            && last.component == self.component
            && is_same_link(&self.strings, &self.last.link, &link)
            && is_same_link(&self.strings, &self.last.image, &image)
            && is_same(&self.strings[self.last.title.clone()], title)
        {
            last.length += length as u32;
            if style == style::HTML_BLOCK
                && let Some(html) = self.html.last_mut()
            {
                html.source.end = self.text.len();
            }
            return Ok(());
        }
        if self.runs.len() == MOST_RUNS {
            return Err(Refused);
        }
        if style == style::HTML_BLOCK {
            self.html.push(HtmlRun { index: self.runs.len(), source: start..self.text.len() });
        }
        let title = self.push_string(title);
        let safe_link = link.clone().filter(|link| link.is_safe);
        self.runs.push(Run {
            location,
            length: length as u32,
            component: self.component,
            style,
            link: safe_link.map(|link| link.text.into()),
            title: (!title.is_empty()).then_some(title.clone().into()),
        });
        self.last = Last { link: link.map(|link| link.text), image: image.map(|image| image.text), title };
        Ok(())
    }

    fn find_link(&mut self, destination: &[u8]) -> Option<Link> {
        if self.written != destination {
            self.written.clear();
            self.written.extend_from_slice(destination);
            let encoded = encoded(destination);
            let address = match judge(&encoded) {
                Known::Refused => None,
                Known::Same { is_safe } => Some(Address { text: encoded, is_safe }),
                Known::Unknown => (self.ask)(&encoded),
            };
            self.link = address.map(|address| Link { text: self.push_string(&address.text), is_safe: address.is_safe });
        }
        self.link.clone()
    }

    pub(super) fn finish(mut self) -> Option<Markdown> {
        if !self.html.is_empty() {
            self.read_html();
        }
        let markdown = Markdown {
            text: self.text,
            runs: self.runs,
            components: self.components,
            strings: self.strings,
            columns: self.columns,
        };
        markdown.is_valid().then_some(markdown)
    }

    fn read_html(&mut self) {
        let used = self.used_components();
        let count = used.iter().filter(|&&used| used).count();
        let mut available = MOST_COMPONENTS.saturating_sub(count);
        let highest = used.iter().rposition(|&used| used).map_or(0, |last| last + 1);
        self.components.truncate(highest);

        let text = std::mem::take(&mut self.text);
        let mut runs = std::mem::take(&mut self.runs).into_iter();
        let mut output = Vec::with_capacity(text.len());
        let mut start = 0;
        let mut location = 0;
        let mut index = 0;
        for html in std::mem::take(&mut self.html) {
            for mut run in runs.by_ref().take(html.index - index) {
                run.location = location;
                location += run.length;
                self.runs.push(run);
            }
            output.extend_from_slice(&text[start..html.source.start]);
            start = html.source.end;
            index = html.index + 1;
            let Some(parent) = runs.next().map(|run| run.component) else {
                break;
            };
            let depth = self.depth(parent) + 1;
            if depth > DEEPEST {
                continue;
            }
            html::blocks(&text[html.source], |text, is_code| {
                if available == 0 || self.components.len() >= HIGHEST_COMPONENT || self.runs.len() >= MOST_RUNS {
                    return;
                }
                available -= 1;
                self.components.push(Component {
                    parent,
                    value: 0,
                    hint: None,
                    columns: Span::default(),
                    kind: match is_code {
                        true => ComponentKind::Code,
                        false => ComponentKind::Paragraph,
                    },
                    depth,
                });
                let length = utf16_length(text) as u32;
                output.extend_from_slice(text);
                self.runs.push(Run {
                    location,
                    length,
                    component: self.components.len() as u32,
                    style: 0,
                    link: None,
                    title: None,
                });
                location += length;
            });
        }
        for mut run in runs {
            run.location = location;
            location += run.length;
            self.runs.push(run);
        }
        output.extend_from_slice(&text[start..]);
        self.text = output;
    }

    fn used_components(&self) -> Vec<bool> {
        let mut used = vec![false; self.components.len()];
        for run in &self.runs {
            let mut component = run.component as usize;
            while component > 0 && !used[component - 1] {
                used[component - 1] = true;
                component = self.components[component - 1].parent as usize;
            }
        }
        used
    }
}

fn is_same_link(strings: &[u8], last: &Option<Range<usize>>, link: &Option<Link>) -> bool {
    match (last, link) {
        (None, None) => true,
        (Some(last), Some(link)) => last == &link.text || is_same(&strings[last.clone()], &strings[link.text.clone()]),
        _ => false,
    }
}

fn described(block: &Block) -> Option<(ComponentKind, u32)> {
    Some(match block.kind {
        Kind::Document | Kind::Html(_) => return None,
        Kind::Paragraph => (ComponentKind::Paragraph, 0),
        Kind::Heading(level) => (ComponentKind::Heading, level.into()),
        Kind::List(b'-' | b'+' | b'*') => (ComponentKind::BulletList, 0),
        Kind::List(_) => (ComponentKind::NumberedList, 0),
        Kind::Item { .. } => (ComponentKind::Item, block.value),
        Kind::IndentedCode | Kind::FencedCode { .. } => (ComponentKind::Code, 0),
        Kind::Quote => (ComponentKind::Quote, 0),
        Kind::ThematicBreak => (ComponentKind::ThematicBreak, 0),
        Kind::Table { .. } => (ComponentKind::Table, 0),
        Kind::Row if block.value == 0 => (ComponentKind::HeaderRow, 0),
        Kind::Row => (ComponentKind::Row, block.value),
        Kind::Cell => (ComponentKind::Cell, block.value),
    })
}

impl Component {
    fn is_valid(&self, id: usize) -> bool {
        id <= HIGHEST_COMPONENT
            && self.depth <= DEEPEST
            && self.value <= HIGHEST_VALUE
            && self.hint.is_none_or(|hint| hint.range().len() <= LONGEST_HINT)
            && self.columns.range().len() <= MOST_COLUMNS
            && (self.kind != ComponentKind::Cell || self.value < MOST_COLUMNS as u32)
    }
}

impl Markdown {
    fn is_valid(&self) -> bool {
        let length = self.runs.last().map_or(0, |run| run.location + run.length);
        if self.runs.len() > MOST_RUNS || length as usize > MOST_UNITS {
            return false;
        }
        let mut seen = vec![false; self.components.len()];
        let mut count = 0;
        let mut size = 0;
        for run in &self.runs {
            let mut id = run.component as usize;
            while id > 0 && !seen[id - 1] {
                let component = &self.components[id - 1];
                seen[id - 1] = true;
                count += 1;
                if count > MOST_COMPONENTS || !component.is_valid(id) {
                    return false;
                }
                id = component.parent as usize;
            }
            for string in [run.link, run.title].into_iter().flatten() {
                let length = string.range().len();
                size += length;
                if length > LONGEST_STRING || size > MOST_STRINGS {
                    return false;
                }
            }
        }
        true
    }
}
