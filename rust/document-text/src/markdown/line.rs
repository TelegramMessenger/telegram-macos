use std::ops::Range;

use super::text::{is_blank, run_end, trimmed};

pub(super) const TAB: usize = 4;

pub(super) struct Marker {
    pub(super) character: u8,
    pub(super) number: u32,
    length: usize,
}

#[derive(Clone, Copy)]
pub(super) struct Line<'a> {
    pub(super) bytes: &'a [u8],
    pub(super) offset: usize,
    pub(super) text: usize,
    column: usize,
    text_column: usize,
    is_inside_tab: bool,
}

impl<'a> Line<'a> {
    pub(super) fn new(bytes: &'a [u8]) -> Self {
        let mut line = Self { bytes, offset: 0, text: 0, column: 0, text_column: 0, is_inside_tab: false };
        line.find_text();
        line
    }

    pub(super) fn indent(&self) -> usize {
        self.text_column - self.column
    }

    pub(super) fn is_indented(&self) -> bool {
        self.indent() >= TAB
    }

    pub(super) fn is_blank(&self) -> bool {
        self.text == self.bytes.len()
    }

    pub(super) fn first(&self) -> u8 {
        self.bytes.get(self.text).copied().unwrap_or(0)
    }

    pub(super) fn is_blank_from(&self, index: usize) -> bool {
        self.bytes[index..].iter().all(|&byte| is_blank(byte))
    }

    fn find_text(&mut self) {
        self.text = self.offset;
        self.text_column = self.column;
        while let Some(&byte) = self.bytes.get(self.text) {
            self.text_column += match byte {
                b' ' => 1,
                b'\t' => TAB - self.text_column % TAB,
                _ => break,
            };
            self.text += 1;
        }
    }

    pub(super) fn skip(&mut self, columns: usize) {
        let mut left = columns;
        while left > 0 && self.offset < self.bytes.len() {
            let width = match self.bytes[self.offset] {
                b'\t' => TAB - self.column % TAB,
                _ => 1,
            };
            self.is_inside_tab = width > left;
            self.column += width.min(left);
            left = left.saturating_sub(width);
            self.offset += usize::from(!self.is_inside_tab);
        }
        if self.offset > self.text {
            self.find_text();
        }
    }

    pub(super) fn skip_indent(&mut self) {
        self.offset = self.text;
        self.column = self.text_column;
        self.is_inside_tab = false;
    }

    pub(super) fn skip_quote_mark(&mut self) {
        self.skip_indent();
        self.skip(1);
        if self.bytes.get(self.offset).is_some_and(|&byte| is_blank(byte)) {
            self.skip(1);
        }
    }

    pub(super) fn skip_marker(&mut self, marker: &Marker) -> usize {
        let width = self.indent() + marker.length;
        self.skip_indent();
        self.skip(marker.length);
        let padding = match self.indent() {
            indent if !self.is_blank() && indent <= TAB => indent,
            _ => 1,
        };
        self.skip(padding);
        width + padding
    }

    pub(super) fn rest(&self) -> (usize, usize) {
        match self.is_inside_tab {
            true => (TAB - self.column % TAB, self.offset + 1),
            false => (0, self.offset.min(self.bytes.len())),
        }
    }

    pub(super) fn fence(&self, least: usize) -> Option<(u8, usize)> {
        let first = self.first();
        if first != b'`' && first != b'~' {
            return None;
        }
        let end = run_end(self.bytes, self.text, first);
        (end - self.text >= least).then_some((first, end))
    }

    pub(super) fn heading_level(&self) -> Option<u8> {
        if self.first() != b'#' {
            return None;
        }
        let end = run_end(self.bytes, self.text, b'#');
        let is_ended = self.bytes.get(end).is_none_or(|&byte| is_blank(byte));
        let level = u8::try_from(end - self.text).ok()?;
        (level <= 6 && is_ended).then_some(level)
    }

    pub(super) fn heading_text(&self, level: usize) -> Range<usize> {
        let range = trimmed(self.bytes, self.text + level..self.bytes.len());
        let text = &self.bytes[range.clone()];
        let marks = text.iter().rev().take_while(|&&byte| byte == b'#').count();
        match text[..text.len() - marks].last() {
            Some(&last) if marks == 0 || !is_blank(last) => range,
            _ => trimmed(self.bytes, range.start..range.end - marks),
        }
    }

    pub(super) fn setext_level(&self) -> Option<u8> {
        let level = match self.first() {
            b'=' => 1,
            b'-' => 2,
            _ => return None,
        };
        let end = run_end(self.bytes, self.text, self.first());
        self.is_blank_from(end).then_some(level)
    }

    pub(super) fn is_thematic_break(&self) -> bool {
        let first = self.first();
        if !matches!(first, b'*' | b'-' | b'_') {
            return false;
        }
        let mut count = 0;
        for &byte in &self.bytes[self.text..] {
            if byte == first {
                count += 1;
            } else if !is_blank(byte) {
                return false;
            }
        }
        count >= 3
    }

    pub(super) fn marker(&self, interrupts_paragraph: bool) -> Option<Marker> {
        const DIGITS: usize = 9;
        let rest = &self.bytes[self.text..];
        let (number, length) = match rest.first()? {
            b'-' | b'+' | b'*' => (1, 1),
            _ => {
                let digits = rest.iter().take(DIGITS).take_while(|byte| byte.is_ascii_digit());
                let length = digits.clone().count();
                if length == 0 || !matches!(rest.get(length)?, b'.' | b')') {
                    return None;
                }
                let number = digits.fold(0, |number, digit| number * 10 + u32::from(digit - b'0'));
                (number, length + 1)
            }
        };
        if rest.get(length).is_some_and(|&byte| !is_blank(byte)) {
            return None;
        }
        if interrupts_paragraph && (number != 1 || self.is_blank_from(self.text + length)) {
            return None;
        }
        Some(Marker { character: rest[length - 1], number, length })
    }
}
