use telegram_characters::cluster_end;

use super::nodes::{Id, Part, Run};
use super::{ForeignText, Letter, Typesetter};
use crate::formula::{Content, FontStyle, Span};
use crate::letters::styled;
use crate::numbers::{Bounds, most};

fn may_join(character: char) -> bool {
    match character {
        '\n' => true,
        '\u{370}'..='\u{3FF}' | '\u{2100}'..='\u{2BFF}' | '\u{1D400}'..='\u{1D7FF}' => false,
        _ => character >= '\u{300}',
    }
}

fn is_mark(character: char) -> bool {
    matches!(character, '\u{300}'..='\u{36F}' | '\u{20D0}'..='\u{20FF}')
}

impl Typesetter<'_> {
    pub(super) fn text_node(&mut self, span: Span, size: f64) -> (Id, f64) {
        let font = self.font;
        let unit = size / font.units_per_em;
        let (letter_unit, text_unit) = if font.has_control_boxes { (unit, 1.0) } else { (1.0, unit) };
        let first_letter = self.letters.len() as u32;
        let (mut advance, mut bounds) = (0.0, Bounds::default());
        let (mut is_foreign, mut has_joined) = (false, false);
        for character in self.formula.text[span.range()].chars() {
            let small = font.script_prime(character).filter(|_| size < self.em);
            let id = small.unwrap_or_else(|| font.glyph_of(character));
            let glyph = font.glyph(id);
            let own = if font.has_control_boxes { glyph.bounds.scaled_by_edges(unit) } else { glyph.bounds };
            bounds = bounds.joined(own.moved(advance));
            advance += f64::from(glyph.advance) * letter_unit;
            self.letters.push(Letter { glyph: id, advance: glyph.advance });
            is_foreign |= id == 0;
            has_joined |= may_join(character);
        }
        let (mut advance, mut bounds) = (advance * text_unit, bounds.scaled(text_unit));
        let is_shaped = font.has_control_boxes && self.formula.text[span.range()].starts_with(is_mark);
        if is_foreign || is_shaped || (has_joined && self.has_long_cluster(span)) {
            if let Some(outside) = (self.measure)(&self.formula.text[span.range()], size) {
                (advance, bounds) = (outside.advance, outside.bounds);
            }
            self.foreign.push(ForeignText { text: span.start..span.end, size });
        }
        let text = Run { start: span.start, end: span.end };
        let [ascent, descent, width] = [bounds.ascent(), bounds.descent(), most(advance, bounds.right())];
        let size_and_edges = self.nodes.keep([size, bounds.x, width, ascent, -descent]);
        (self.nodes.add(Part::Text { text, first_letter, size_and_edges }, [ascent, descent, width]), advance)
    }

    fn has_long_cluster(&self, span: Span) -> bool {
        let text = &self.formula.text[span.range()];
        let next = |start: &usize| Some(cluster_end(text, *start)).filter(|end| end > start);
        let starts = || std::iter::successors(Some(0), next);
        starts().zip(starts().skip(1)).any(|(start, end)| text[start..end].chars().nth(1).is_some())
    }

    pub(super) fn is_one_letter(&self, span: Span) -> bool {
        !span.is_empty()
            && cluster_end(&self.formula.text[..span.end as usize], span.start as usize) == span.end as usize
    }

    pub(super) fn add_text(&mut self, write: impl FnOnce(&mut String)) -> Span {
        let start = self.formula.text.len() as u32;
        write(&mut self.formula.text);
        Span { start, end: self.formula.text.len() as u32 }
    }

    pub(super) fn nucleus(&mut self, content: Content) -> Span {
        match content {
            Content::Text(span) | Content::Operator { name: span, .. } => span,
            Content::Accent { mark, .. } => self.add_text(|text| text.push(mark.character())),
            _ => Span::EMPTY,
        }
    }

    pub(super) fn styled(&mut self, span: Span, style: FontStyle) -> Span {
        if self.formula.text[span.range()].chars().all(|character| styled(character, style) == character) {
            return span;
        }
        self.add_text(|text| {
            let mut at = span.start as usize;
            while let Some(character) = text[at..span.end as usize].chars().next() {
                at += character.len_utf8();
                text.push(styled(character, style));
            }
        })
    }

    pub(super) fn fuse(&mut self, first: usize, second: usize) {
        let more = self.formula.atoms[second];
        let (left, right) = (self.nucleus(self.formula.atoms[first].content), self.nucleus(more.content));
        let is_last = left.end as usize == self.formula.text.len();
        let joined = if left.is_empty() {
            right
        } else if right.is_empty() {
            left
        } else if left.end == right.start {
            Span { start: left.start, end: right.end }
        } else {
            let added = self.add_text(|text| {
                if !is_last {
                    text.extend_from_within(left.range());
                }
                text.extend_from_within(right.range());
            });
            Span { start: if is_last { left.start } else { added.start }, end: added.end }
        };
        let atom = &mut self.formula.atoms[first];
        atom.content = Content::Text(joined);
        atom.superscript = more.superscript;
        atom.subscript = more.subscript;
    }
}
