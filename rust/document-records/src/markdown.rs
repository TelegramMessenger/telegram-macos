use crate::limits::{SHARED_RUNS, SHARED_TEXT_BYTES, SHARED_TEXT_UNITS};
use crate::links::is_safe_link;
use crate::units::Place;
use telegram_characters::is_same;

const IDENTITIES: u32 = 100_000;
const NODES: usize = 10_000;
const DEPTH: usize = 128;
const VALUES: u32 = 1_000_000_000;
const HINT_BYTES: usize = 32 << 10;
const COLUMNS: usize = 32;
const INLINE_STYLES: u32 = 0x1FF;
const TOTAL_BYTES: usize = 16 << 20;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Block<'a> {
    Paragraph,
    Header(u32),
    OrderedList,
    UnorderedList,
    ListItem(u32),
    Code(Option<&'a str>),
    Quote,
    Divider,
    Table(&'a [u8]),
    HeaderRow,
    Row(u32),
    Cell(u32),
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Component<'a> {
    pub identity: u32,
    pub kind: u32,
    pub value: u32,
    pub hint: Option<&'a str>,
    pub columns: &'a [u8],
}

impl<'a> Component<'a> {
    pub fn block(&self) -> Option<Block<'a>> {
        let is_valid = (1..=IDENTITIES).contains(&self.identity)
            && self.value <= VALUES
            && self.hint.is_none_or(|hint| hint.len() <= HINT_BYTES)
            && self.columns.len() <= COLUMNS
            && self.columns.iter().all(|&column| column <= 2);
        Some(match self.kind {
            _ if !is_valid => return None,
            0 => Block::Paragraph,
            1 if (1..=6).contains(&self.value) => Block::Header(self.value),
            2 => Block::OrderedList,
            3 => Block::UnorderedList,
            4 => Block::ListItem(self.value),
            5 => Block::Code(self.hint),
            6 => Block::Quote,
            7 => Block::Divider,
            8 => Block::Table(self.columns),
            9 => Block::HeaderRow,
            10 => Block::Row(self.value),
            11 if self.value < COLUMNS as u32 => Block::Cell(self.value),
            _ => return None,
        })
    }

    fn is_same(&self, other: &Self) -> bool {
        let has_same_hint = match (self.hint, other.hint) {
            (Some(hint), Some(other)) => is_same(hint, other),
            (hint, other) => hint == other,
        };
        has_same_hint && Self { hint: None, ..*self } == Self { hint: None, ..*other }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct MarkdownRun<'a> {
    pub location: u32,
    pub length: u32,
    pub components: &'a [Component<'a>],
    pub inline: u32,
    pub link: Option<&'a str>,
    pub image: Option<&'a str>,
    pub alternate: Option<&'a str>,
}

impl<'a> MarkdownRun<'a> {
    fn strings(&self) -> impl Iterator<Item = &'a str> {
        let hints = self.components.iter().map(|component| component.hint);
        hints.chain([self.link, self.image, self.alternate]).flatten()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Markdown<'a> {
    text: &'a str,
    runs: &'a [MarkdownRun<'a>],
}

struct Tree<'a> {
    nodes: Vec<(&'a Component<'a>, u32)>,
    places: Vec<u16>,
}

impl<'a> Tree<'a> {
    fn accepts(&mut self, components: &'a [Component<'a>]) -> bool {
        let mut parent = 0;
        components.len() <= DEPTH
            && components.iter().rev().all(|component| {
                let node = (component, std::mem::replace(&mut parent, component.identity));
                component.block().is_some() && self.holds(node)
            })
    }

    fn holds(&mut self, node: (&'a Component<'a>, u32)) -> bool {
        let identity = node.0.identity as usize;
        if self.places.len() <= identity {
            self.places.resize(identity + 1, 0);
        }
        let place = &mut self.places[identity];
        if let Some(&(component, parent)) = usize::from(*place).checked_sub(1).and_then(|place| self.nodes.get(place)) {
            return parent == node.1 && component.is_same(node.0);
        }
        self.nodes.push(node);
        *place = self.nodes.len() as u16;
        self.nodes.len() <= NODES
    }
}

impl<'a> Markdown<'a> {
    pub fn new(text: &'a str, runs: &'a [MarkdownRun<'a>]) -> Option<Self> {
        let mut place = Place::new(text);
        if place.total() > SHARED_TEXT_UNITS || runs.len() > SHARED_RUNS {
            return None;
        }
        let mut tree = Tree { nodes: Vec::new(), places: Vec::new() };
        let (mut end, mut bytes) = (0, 0);
        let is_valid = runs.iter().all(|run| {
            let follows = run.location as usize == end;
            end += run.length as usize;
            follows
                && run.length > 0
                && place.reach(end)
                && run.inline <= INLINE_STYLES
                && run.strings().all(|string| {
                    bytes += string.len();
                    string.len() <= SHARED_TEXT_BYTES && bytes <= TOTAL_BYTES
                })
                && tree.accepts(run.components)
        });
        (is_valid && end == place.total()).then_some(Self { text, runs })
    }

    pub fn text(&self) -> &'a str {
        self.text
    }

    pub fn runs(&self) -> &'a [MarkdownRun<'a>] {
        self.runs
    }

    pub fn is_sanitized(&self) -> bool {
        self.runs.iter().all(|run| run.image.is_none() && run.link.is_none_or(is_safe_link))
    }
}
