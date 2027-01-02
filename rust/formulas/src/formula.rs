use std::num::{NonZeroU16, NonZeroU32};
use std::ops::Range;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Ordinary,
    Number,
    Variable,
    LargeOperator,
    BinaryOperator,
    Relation,
    Open,
    Close,
    Fraction,
    Radical,
    Punctuation,
    Placeholder,
    Inner,
    Underline,
    Overline,
    Accent,
    Space,
    Style,
    Table,
}

impl Kind {
    pub fn takes_scripts(self) -> bool {
        !matches!(self, Kind::Space | Kind::Style | Kind::Table)
    }

    pub(crate) fn operator_spacing(self) -> i8 {
        match self {
            Kind::Relation => 5,
            Kind::BinaryOperator => 4,
            _ => 0,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum FontStyle {
    #[default]
    Default,
    Roman,
    Bold,
    Calligraphic,
    Typewriter,
    Italic,
    SansSerif,
    Fraktur,
    Blackboard,
    BoldItalic,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LineStyle {
    Display,
    Text,
    Script,
    ScriptOfScript,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Limits {
    Side,
    Display,
    AboveBelow,
}

impl Limits {
    pub(crate) fn stack_in(self, style: LineStyle) -> bool {
        self == Self::AboveBelow || (self == Self::Display && style == LineStyle::Display)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Alignment {
    Left,
    Center,
    Right,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Brackets {
    None,
    Round,
    Square,
    Curly,
}

impl Brackets {
    pub fn characters(self) -> Option<(char, char)> {
        match self {
            Brackets::None => None,
            Brackets::Round => Some(('(', ')')),
            Brackets::Square => Some(('[', ']')),
            Brackets::Curly => Some(('{', '}')),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Delimiter(Option<NonZeroU16>);

impl Delimiter {
    pub const INVISIBLE: Self = Self(None);

    pub(crate) const fn new(character: char) -> Self {
        assert!(character as u32 <= 0xFFFF);
        Self(NonZeroU16::new(character as u16))
    }

    pub fn character(self) -> Option<char> {
        self.0.and_then(|value| char::from_u32(value.get().into()))
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DelimiterSize {
    Fitting,
    Big,
    Bigger,
    Huge,
    Hugest,
}

impl DelimiterSize {
    pub fn ems(self) -> Option<f64> {
        match self {
            DelimiterSize::Fitting => None,
            DelimiterSize::Big => Some(1.0),
            DelimiterSize::Bigger => Some(1.4),
            DelimiterSize::Huge => Some(1.8),
            DelimiterSize::Hugest => Some(2.2),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Mark {
    Grave,
    Acute,
    Hat,
    Tilde,
    Bar,
    Breve,
    Dot,
    DoubleDot,
    DoubleAcute,
    TripleDot,
    Ring,
    Check,
    Vector,
    WideHat,
    WideTilde,
    LeftArrow,
    RightArrow,
    BothArrow,
    Arc,
}

impl Mark {
    pub fn character(self) -> char {
        match self {
            Mark::Grave => '\u{300}',
            Mark::Acute => '\u{301}',
            Mark::Hat | Mark::WideHat => '\u{302}',
            Mark::Tilde | Mark::WideTilde => '\u{303}',
            Mark::Bar => '\u{304}',
            Mark::Breve => '\u{306}',
            Mark::Dot => '\u{307}',
            Mark::DoubleDot => '\u{308}',
            Mark::DoubleAcute => '\u{30B}',
            Mark::TripleDot => '\u{20DB}',
            Mark::Ring => '\u{30A}',
            Mark::Check => '\u{30C}',
            Mark::Vector | Mark::RightArrow => '\u{20D7}',
            Mark::LeftArrow => '\u{20D6}',
            Mark::BothArrow => '\u{20E1}',
            Mark::Arc => '\u{311}',
        }
    }

    pub(crate) fn stretched(self) -> Option<char> {
        match self {
            Mark::LeftArrow => Some('\u{2190}'),
            Mark::RightArrow => Some('\u{2192}'),
            Mark::BothArrow => Some('\u{2194}'),
            Mark::Arc => Some('\u{23DC}'),
            _ => None,
        }
    }

    pub fn glyph_name(self) -> Option<&'static str> {
        match self {
            Mark::Vector => Some("uni20D7"),
            Mark::WideHat => Some("circumflex"),
            Mark::WideTilde => Some("tilde"),
            Mark::LeftArrow => Some("arrowleft"),
            Mark::RightArrow => Some("arrowright"),
            Mark::BothArrow => Some("arrowboth"),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Span {
    pub(crate) start: u32,
    pub(crate) end: u32,
}

impl Span {
    pub(crate) const EMPTY: Self = Self { start: 0, end: 0 };

    pub(crate) fn range(self) -> Range<usize> {
        self.start as usize..self.end as usize
    }

    pub(crate) fn is_empty(self) -> bool {
        self.start == self.end
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct List(NonZeroU32);

impl List {
    pub const EMPTY: Self = Self(NonZeroU32::MIN);

    pub(crate) fn starting_at(index: usize) -> Self {
        Self(NonZeroU32::MIN.saturating_add(index as u32 + 1))
    }

    pub(crate) fn first(self) -> Option<usize> {
        (self.0.get() as usize).checked_sub(2)
    }

    pub fn is_empty(self) -> bool {
        self == Self::EMPTY
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct TableId(pub(crate) u32);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Content {
    Text(Span),
    Operator { name: Span, limits: Limits },
    Stack { base: List, spacing: i8, limits: Limits },
    Arrow { character: char, minimum: u16 },
    Fraction { numerator: List, denominator: List, has_rule: bool, brackets: Brackets, continued: Option<Alignment> },
    Radical { radicand: List, degree: Option<List> },
    Inner { list: List, left: Delimiter, right: Delimiter, size: DelimiterSize },
    Overline(List),
    Underline(List),
    Boxed(List),
    Accent { mark: Mark, list: List },
    Brace { list: List, is_above: bool },
    Phantom { list: List, has_width: bool, has_height: bool },
    Crossed { list: List, rises: bool, falls: bool },
    Resized { list: List, left_halves: u8, has_width: bool, has_ascent: bool, has_descent: bool },
    Middle(Delimiter),
    Space(i16),
    Rule { width: i16, height: i16, raise: i16 },
    Style(LineStyle),
    Table(TableId),
}

#[derive(Clone, Copy, Debug)]
pub struct Atom {
    pub kind: Kind,
    pub font: FontStyle,
    pub(crate) scaled_size: u16,
    pub(crate) is_modulus: bool,
    pub content: Content,
    pub superscript: Option<List>,
    pub subscript: Option<List>,
    pub(crate) rest: List,
}

impl Atom {
    pub(crate) fn new(kind: Kind, content: Content) -> Self {
        Self {
            kind,
            font: FontStyle::Default,
            scaled_size: 0,
            is_modulus: false,
            content,
            superscript: None,
            subscript: None,
            rest: List::EMPTY,
        }
    }

    pub(crate) fn has_scripts(&self) -> bool {
        self.superscript.is_some() || self.subscript.is_some()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Columns {
    Centered,
    All(Alignment),
    Alternating,
    Equations,
    Letters(Span),
}

#[derive(Clone, Copy, Debug)]
pub struct Table {
    pub cell_style: Option<LineStyle>,
    pub columns: u32,
    pub rows: u32,
    pub column_spacing: i8,
    pub row_spacing: i8,
    pub ends_with_rule: bool,
    pub(crate) alignments: Columns,
    pub(crate) first_cell: Option<u32>,
}

#[derive(Clone, Copy, Debug)]
pub struct Cell {
    pub list: List,
    pub ends_row: bool,
    pub has_rule_above: bool,
    pub(crate) next: Option<NonZeroU32>,
}

#[derive(Clone, Debug)]
pub struct Formula {
    pub(crate) text: String,
    pub(crate) atoms: Vec<Atom>,
    pub(crate) tables: Vec<Table>,
    pub(crate) cells: Vec<Cell>,
    pub(crate) root: List,
}

impl Formula {
    pub fn root(&self) -> List {
        self.root
    }

    pub fn text(&self, span: Span) -> &str {
        &self.text[span.range()]
    }

    pub(crate) fn make_ordinary(&mut self, index: usize) {
        let mut kind = Kind::Ordinary;
        if let Content::Stack { mut base, spacing, limits } = self.atoms[index].content {
            if spacing > 0 {
                base = base.first().map_or(base, |space| self.atoms[space].rest);
            }
            self.atoms[index].content = Content::Stack { base, spacing: 0, limits };
            kind = Kind::Underline;
        }
        self.atoms[index].kind = kind;
    }

    pub fn atoms(&self, list: List) -> impl Iterator<Item = &Atom> {
        let mut rest = list;
        std::iter::from_fn(move || {
            let atom = &self.atoms[rest.first()?];
            rest = atom.rest;
            Some(atom)
        })
    }

    pub fn table(&self, id: TableId) -> &Table {
        &self.tables[id.0 as usize]
    }

    pub fn cells(&self, table: &Table) -> impl Iterator<Item = &Cell> {
        let mut next = table.first_cell;
        std::iter::from_fn(move || {
            let cell = &self.cells[next? as usize];
            next = cell.next.map(NonZeroU32::get);
            Some(cell)
        })
    }

    pub(crate) fn column_rules(&self, table: &Table) -> Vec<usize> {
        let mut rules = vec![0; table.columns as usize + 1];
        if let Columns::Letters(span) = table.alignments {
            let mut column = 0;
            for letter in self.text(span).chars() {
                match letter {
                    '|' => {
                        if let Some(count) = rules.get_mut(column) {
                            *count += 1;
                        }
                    }
                    'l' | 'c' | 'r' => column += 1,
                    _ => {}
                }
            }
        }
        rules
    }

    pub fn alignments(&self, table: &Table) -> impl Iterator<Item = Alignment> {
        let columns = table.alignments;
        let mut letters = match columns {
            Columns::Letters(span) => self.text(span),
            _ => "",
        }
        .chars()
        .filter_map(|letter| match letter {
            'l' => Some(Alignment::Left),
            'c' => Some(Alignment::Center),
            'r' => Some(Alignment::Right),
            _ => None,
        });
        (0..table.columns).map(move |column| match columns {
            Columns::Centered => Alignment::Center,
            Columns::All(alignment) => alignment,
            Columns::Alternating if column % 2 == 0 => Alignment::Right,
            Columns::Alternating => Alignment::Left,
            Columns::Equations if column == 0 => Alignment::Right,
            Columns::Equations if column == 1 => Alignment::Center,
            Columns::Equations => Alignment::Left,
            Columns::Letters(_) => letters.next().unwrap_or(Alignment::Center),
        })
    }
}
