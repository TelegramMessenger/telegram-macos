use telegram_characters::cluster_end;

use super::Typesetter;
use super::nodes::{Chain, Id, Node, Part};
use crate::font::Constant;
use crate::formula::{Atom, Content, FontStyle, Kind, LineStyle, List, Span};
use crate::numbers::{Point, most};

#[derive(Clone, Copy)]
pub(super) struct Line {
    pub size: f64,
    pub nominal: f64,
    pub style: LineStyle,
    pub is_final: bool,
}

struct Row {
    line: Line,
    outer_style: LineStyle,
    chain: Chain,
    x: f64,
    has_content: bool,
}

struct Shifts {
    up: f64,
    down: f64,
    correction: f64,
}

fn style_for_scripts(style: LineStyle) -> LineStyle {
    match style {
        LineStyle::Display | LineStyle::Text => LineStyle::Script,
        LineStyle::Script | LineStyle::ScriptOfScript => LineStyle::ScriptOfScript,
    }
}

fn is_unary_after(previous: Option<Kind>) -> bool {
    use Kind::*;
    matches!(previous, None | Some(BinaryOperator | Relation | Open | Punctuation | LargeOperator))
}

impl Typesetter<'_> {
    pub(super) fn line(&mut self, list: List, line: Line) -> Option<Id> {
        self.styled_line(list, line, None)
    }

    pub(super) fn line_or_empty(&mut self, list: List, line: Line) -> Id {
        self.line(list, line).unwrap_or_else(|| self.nodes.empty_list())
    }

    pub(super) fn styled_line(&mut self, list: List, line: Line, style: Option<LineStyle>) -> Option<Id> {
        let mut row = Row {
            line: Line { style: style.unwrap_or(line.style), ..line },
            outer_style: line.style,
            chain: Chain::default(),
            x: 0.0,
            has_content: list.is_empty(),
        };
        let mut previous = None;
        let mut waiting = None;
        let mut next = list.first();
        while let Some(index) = next {
            if self.is_full() {
                return None;
            }
            let needs_style = self.settle(index, previous, line.is_final);
            let atom = self.formula.atoms[index];
            next = atom.rest.first();
            if !matches!(atom.kind, Kind::Space | Kind::Style) {
                previous = Some(atom.kind);
            }
            let fused = waiting.filter(|waiting: &usize| {
                let waiting = &self.formula.atoms[*waiting];
                waiting.font == atom.font
                    && waiting.scaled_size == atom.scaled_size
                    && !waiting.has_scripts()
                    && match (waiting.kind, atom.kind) {
                        (Kind::Ordinary, Kind::Ordinary) => true,
                        (Kind::Relation, Kind::Relation) if !atom.has_scripts() => {
                            matches!((waiting.content, atom.content), (Content::Text(a), Content::Text(b))
                                if matches!((self.formula.text(a), self.formula.text(b)), ("∶", "=") | ("=", "∶")))
                        }
                        _ => false,
                    }
            });
            if let (None, Some(waiting)) = (fused, waiting) {
                self.place(waiting, &mut row, line.size);
            }
            if let (true, Content::Text(span)) = (needs_style, atom.content) {
                self.formula.atoms[index].content = Content::Text(self.styled(span, atom.font));
            }
            match fused {
                Some(waiting) => self.fuse(waiting, index),
                None => waiting = Some(index),
            }
        }
        if let Some(waiting) = waiting {
            self.place(waiting, &mut row, line.size);
        }
        (row.has_content || row.chain.first.is_some()).then(|| self.nodes.list(row.chain))
    }

    fn settle(&mut self, index: usize, previous: Option<Kind>, is_final: bool) -> bool {
        let Atom { kind, content, rest, .. } = self.formula.atoms[index];
        match kind {
            Kind::Variable | Kind::Number => {
                if is_final && kind == Kind::Number {
                    self.join_numbers(index);
                }
                self.formula.atoms[index].kind = Kind::Ordinary;
                return true;
            }
            Kind::BinaryOperator => {
                let next = rest.first().map(|next| self.formula.atoms[next].kind);
                let ends = matches!(next, None | Some(Kind::Relation | Kind::Punctuation | Kind::Close));
                if is_unary_after(previous) || (is_final && ends) {
                    self.formula.make_ordinary(index);
                }
            }
            Kind::Ordinary if !matches!(content, Content::Text(_)) => {
                self.formula.atoms[index].content = Content::Text(self.nucleus(content));
            }
            _ => {}
        }
        false
    }

    fn join_numbers(&mut self, index: usize) {
        while !self.formula.atoms[index].has_scripts()
            && let Some(next) = self.formula.atoms[index].rest.first()
            && self.formula.atoms[next].kind == Kind::Number
            && self.formula.atoms[index].scaled_size == self.formula.atoms[next].scaled_size
        {
            self.fuse(index, next);
            self.formula.atoms[index].rest = self.formula.atoms[next].rest;
        }
    }

    fn place(&mut self, index: usize, row: &mut Row, inherited_size: f64) {
        let atom = self.formula.atoms[index];
        row.line.size = match atom.scaled_size {
            0 => inherited_size,
            scaled => row.line.nominal * f64::from(scaled) / 1000.0,
        };
        if let Content::Style(style) = atom.content {
            row.line.style = style;
            return;
        }
        if let (false, FontStyle::Roman, Content::Text(span) | Content::Operator { name: span, .. }) =
            (atom.has_scripts(), atom.font, atom.content)
            && !span.is_empty()
            && !self.is_one_letter(span)
        {
            return self.place_letters(span, row);
        }
        if atom.is_modulus {
            let space = if row.line.style == LineStyle::Display { 18.0 } else { 8.0 };
            row.x += space * (row.line.size / 18.0);
        }
        let before = row.chain.last;
        let width = self.place_base(index, row);
        row.has_content |= width.is_some();
        if atom.has_scripts() {
            self.place_scripts(index, width, before, row);
        } else {
            row.x += width.unwrap_or(0.0);
        }
    }

    fn place_letters(&mut self, span: Span, row: &mut Row) {
        let is_foreign = self.formula.text[span.range()].chars().any(|letter| self.font.glyph_of(letter) == 0);
        let mut start = span.start;
        while start < span.end {
            let text = &self.formula.text[..span.end as usize];
            let end = if is_foreign { span.end } else { cluster_end(text, start as usize) as u32 };
            let (run, advance) = self.text_node(Span { start, end }, row.line.size);
            self.nodes.append(&mut row.chain, run, Point { x: row.x, y: 0.0 });
            row.x += advance;
            start = end;
        }
    }

    fn place_base(&mut self, index: usize, row: &mut Row) -> Option<f64> {
        let line = row.line;
        let atom = self.formula.atoms[index];
        let base = match atom.content {
            Content::Style(_) => return None,
            Content::Space(space) => return Some(f64::from(space) * (line.size / 18.0)),
            Content::Text(span) => return self.place_text(atom, span, row),
            Content::Fraction { numerator, denominator, has_rule, brackets, continued } => {
                let line = if continued.is_some() { Line { style: LineStyle::Display, ..line } } else { line };
                let parts = [numerator, denominator].map(|part| self.line_or_empty(part, line));
                self.fraction(parts, has_rule, brackets, row.line)
            }
            Content::Radical { radicand, degree } => self.radical(index, radicand, degree, line),
            Content::Operator { name, .. } => self.operator(index, name, line),
            Content::Stack { base, spacing, .. } => self.stack(index, base, spacing, line)?,
            Content::Arrow { character, minimum } => self.arrow(index, character, minimum, line),
            Content::Inner { list, left, right, size } => self.inner(list, [left, right], size, line),
            Content::Overline(list) => self.overline(list, line),
            Content::Underline(list) => self.underline(list, line),
            Content::Boxed(list) => self.boxed(list, line),
            Content::Rule { width, height, raise } => self.bar([width, height, raise], atom.scaled_size),
            Content::Accent { mark, list } => match mark.stretched() {
                Some(sign) => self.spanned(list, sign, true, line),
                None => self.accent(index, mark, list, line),
            },
            Content::Brace { list, is_above } => {
                self.spanned(list, if is_above { '\u{23DE}' } else { '\u{23DF}' }, is_above, line)
            }
            Content::Phantom { list, has_width, has_height } => self.phantom(list, has_width, has_height, line),
            Content::Crossed { list, rises, falls } => self.crossed(list, rises, falls, line),
            Content::Resized { list, left_halves, has_width, has_ascent, has_descent } => {
                self.resized(list, left_halves, [has_ascent, has_descent, has_width], line)
            }
            Content::Middle(delimiter) => {
                let middle = self.nodes.empty_list();
                self.middles.extend(delimiter.character().map(|character| (middle, character)));
                middle
            }
            Content::Table(table) => self.table(table, line),
        };
        self.nodes.append(&mut row.chain, base, Point { x: row.x, y: 0.0 });
        let mut width = self.nodes[base].width;
        match atom.content {
            Content::Stack { .. } | Content::Arrow { .. }
                if atom.has_scripts() && !self.formula.atoms[index].has_scripts() =>
            {
                width -= self.units(Constant::SpaceAfterScript, line.size);
            }
            Content::Operator { .. } if self.formula.atoms[index].subscript.is_some() => {
                if let Some(glyph) = self.first_glyph(base) {
                    width -= self.italic_correction(glyph, line.size);
                }
            }
            _ => {}
        }
        Some(width)
    }

    fn place_text(&mut self, atom: Atom, span: Span, row: &mut Row) -> Option<f64> {
        let gap = f64::from(atom.kind.operator_spacing()) * (row.line.size / 18.0);
        if span.is_empty() && !matches!(atom.kind, Kind::Open | Kind::Close | Kind::Punctuation) {
            return (atom.kind == Kind::Relation).then_some(2.0 * gap);
        }
        let is_script = matches!(row.line.style, LineStyle::Script | LineStyle::ScriptOfScript);
        let (run, advance) = self.text_node(span, row.line.size);
        let width = if is_script { advance } else { advance + 2.0 * gap };
        let x = if atom.has_scripts() { row.x } else { row.x + (width - advance) / 2.0 };
        self.nodes.append(&mut row.chain, run, Point { x, y: 0.0 });
        Some(width)
    }

    pub(super) fn first_glyph(&self, id: Id) -> Option<u16> {
        match self.nodes[id].part {
            Part::Sign { pieces, .. } => Some(self.pieces[pieces.start as usize].glyph),
            _ => None,
        }
    }

    pub(super) fn smaller(&self, line: Line, style: LineStyle) -> Line {
        Line { size: self.scaled(line.size, style), nominal: self.scaled(line.nominal, style), style, ..line }
    }

    pub(super) fn scripts(&mut self, index: usize, line: Line) -> [Option<Id>; 2] {
        let atom = self.formula.atoms[index];
        let is_final = line.is_final && !matches!(atom.content, Content::Overline(_));
        let line = Line { is_final, ..self.smaller(line, style_for_scripts(line.style)) };
        [atom.superscript, atom.subscript].map(|list| list.and_then(|list| self.line(list, line)))
    }

    fn place_scripts(&mut self, index: usize, base_width: Option<f64>, before: Option<Id>, row: &mut Row) {
        let spacing = self.units(Constant::SpaceAfterScript, row.line.size);
        let lists = self.scripts(index, row.line);
        let atom = self.formula.atoms[index];
        let scripts = [0, 1].map(|i| {
            let source = [atom.superscript, atom.subscript][i];
            let list = lists[i]?;
            let first = self.formula.atoms(source?).find(|atom| atom.kind != Kind::Style);
            Some(if first.is_some_and(|atom| atom.kind == Kind::Space) { list } else { self.nodes.only_child(list) })
        });
        if let [None, None] = scripts {
            row.x += base_width.map_or(0.0, |width| width + spacing);
            return;
        }
        let base = match before {
            Some(before) => self.nodes[before].next,
            None => row.chain.first,
        };
        let is_arrow = matches!(atom.content, Content::Accent { mark, .. } if mark.stretched().is_some());
        let shifts = self.shifts(base.filter(|_| !is_arrow), scripts, row);
        let x = row.x + base_width.unwrap_or(0.0);
        let places = [Point { x: x + shifts.correction, y: shifts.up }, Point { x, y: -shifts.down }];
        for (list, at) in lists.into_iter().zip(places) {
            if let Some(list) = list {
                self.nodes.append(&mut row.chain, list, at);
            }
        }
        let [upper, lower] = scripts.map(|script| script.map_or(0.0, |script| self.nodes[script].width));
        let width = base_width.unwrap_or(0.0) + most(upper + shifts.correction, lower);
        if let Some(base) = base {
            self.widen(base, width);
        }
        row.x += width + spacing;
    }

    fn shifts(&self, base: Option<Id>, [upper, lower]: [Option<Id>; 2], row: &Row) -> Shifts {
        use Constant::*;
        let size = row.line.size;
        let mut shifts = Shifts {
            up: self.units(SuperscriptShiftUp, size),
            down: self.units(SubscriptShiftDown, size),
            correction: 0.0,
        };
        let Shifts { up, down, correction } = &mut shifts;
        if let Some(base) = base
            && !matches!(self.nodes[base].part, Part::Text { .. })
        {
            let script_size = self.scaled(size, style_for_scripts(row.outer_style));
            let Node { ascent, descent, .. } = self.nodes[base];
            *up = most(*up, ascent - self.units(SuperscriptBaselineDropMax, script_size));
            *down = most(*down, descent + self.units(SubscriptBaselineDropMin, script_size));
            if let (Some(glyph), true) = (self.first_glyph(base), upper.is_some()) {
                *correction = self.italic_correction(glyph, size);
            }
        }
        if let Some(base) = base
            && upper.is_some()
            && let Part::Text { text, first_letter, .. } = self.nodes[base].part
            && let Some(last) = self.formula.text[text.start as usize..text.end as usize].chars().count().checked_sub(1)
        {
            *correction = self.italic_correction(self.letters[first_letter as usize + last].glyph, size);
        }
        let bottom = upper.map(|upper| self.nodes[upper].descent);
        let top = lower.map(|lower| self.nodes[lower].ascent);
        if let Some(bottom) = bottom {
            *up = most(*up, bottom + self.units(SuperscriptBottomMin, size));
        }
        if let Some(top) = top {
            *down = most(*down, top - self.units(SubscriptTopMax, size));
        }
        if let (Some(bottom), Some(top)) = (bottom, top) {
            let gap = (*up - bottom) + (*down - top);
            let smallest = self.units(SubSuperscriptGapMin, size);
            if gap < smallest {
                *down += smallest - gap;
                let lift = most(0.0, self.units(SuperscriptBottomMaxWithSubscript, size) - (*up - bottom));
                *up += lift;
                *down -= lift;
            }
        }
        shifts
    }

    fn widen(&mut self, first: Id, width: f64) {
        let (mut ascent, mut descent) = (0.0, 0.0);
        for node in self.nodes.chained(Some(first)) {
            ascent = most(ascent, node.at.y + node.ascent);
            descent = most(descent, node.descent - node.at.y);
        }
        let [ascent, descent] = match self.nodes[first].part {
            Part::Fraction { .. }
            | Part::Radical { .. }
            | Part::Boxed { .. }
            | Part::Crossed { .. }
            | Part::Bar { .. } => return,
            Part::Limits { .. } => return self.nodes[first].width = width,
            Part::Sign { size_stretch_shift, .. } => {
                let [_, _, shift] = self.nodes.kept(size_stretch_shift);
                [ascent - shift, descent + shift]
            }
            _ => [ascent, descent],
        };
        let node = &mut self.nodes[first];
        (node.ascent, node.descent, node.width) = (ascent, descent, width);
    }
}
