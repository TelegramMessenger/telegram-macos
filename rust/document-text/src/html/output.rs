use super::{
    Html, Limits, Run, after_cr,
    style::{HIDDEN, LASTING, PREFORMATTED, PRE_LINE},
};
use crate::{
    Refused, Span,
    letters::{is_same, utf16_length},
};

#[derive(Clone, Copy, Default)]
pub(super) struct Style {
    pub flags: u8,
    pub link: Option<Span>,
}

impl Style {
    pub fn has(self, flag: u8) -> bool {
        self.flags & flag != 0
    }
}

pub(super) struct Output<'a> {
    pub text: Vec<u8>,
    pub links: Vec<u8>,
    pub is_started: bool,
    pub space: Option<Style>,
    pub cell_start: Option<usize>,
    limits: &'a Limits,
    runs: Vec<Run>,
    units: usize,
    run_start: usize,
    soft_end: Option<usize>,
}

impl<'a> Output<'a> {
    pub fn new(limits: &'a Limits, size: usize) -> Self {
        Self {
            text: Vec::with_capacity(size.min(limits.units * 3)),
            links: Vec::new(),
            is_started: false,
            space: None,
            cell_start: None,
            limits,
            runs: Vec::new(),
            units: 0,
            run_start: 0,
            soft_end: None,
        }
    }

    pub fn is_same(&self, first: Style, second: Style) -> bool {
        let text = |link: Span| &self.links[link.range()];
        first.flags == second.flags
            && (first.link == second.link
                || match (first.link, second.link) {
                    (Some(first), Some(second)) => is_same(text(first), text(second)),
                    _ => false,
                })
    }

    pub fn end_run(&mut self, style: Style) -> Result<(), Refused> {
        if self.units == self.run_start {
            return Ok(());
        }
        if self.runs.len() == self.limits.runs {
            return Err(Refused);
        }
        self.runs.push(Run {
            location: self.run_start as u32,
            length: (self.units - self.run_start) as u32,
            style: style.flags & LASTING,
            link: style.link,
        });
        self.run_start = self.units;
        Ok(())
    }

    fn check(&self) -> Result<(), Refused> {
        match self.units > self.limits.units {
            true => Err(Refused),
            false => Ok(()),
        }
    }

    pub fn push(&mut self, style: Style, mut text: &[u8], is_reference: bool) -> Result<(), Refused> {
        if style.has(HIDDEN) {
            return Ok(());
        }
        let normalize = style.has(PREFORMATTED) && !is_reference;
        let starts_cr = normalize && text.starts_with(b"\r");
        if style.has(PREFORMATTED | PRE_LINE) && (starts_cr || text.starts_with(b"\n")) {
            if self.space.is_none() && self.soft_end == Some(self.text.len()) {
                let skip = if starts_cr { after_cr(text, 0) } else { 1 };
                text = &text[skip..];
            }
            self.space = None;
            self.soft_end = None;
        }
        if let Some(spaced) = self.space.take() {
            self.text.push(b' ');
            self.units += 1;
            if !self.is_same(spaced, style) {
                self.end_run(spaced)?;
            }
        }
        let start = self.text.len();
        if normalize {
            while let Some(cr) = text.iter().position(|&b| b == b'\r') {
                self.text.extend_from_slice(&text[..cr]);
                self.text.push(b'\n');
                text = &text[after_cr(text, cr)..];
            }
        }
        self.text.extend_from_slice(text);
        self.units += utf16_length(&self.text[start..]);
        self.is_started = true;
        self.check()
    }

    pub fn push_space(&mut self, style: Style) {
        if style.has(HIDDEN) {
            return;
        }
        if !self.is_started || matches!(self.text.last(), Some(b'\n' | b'\t')) {
            self.space = None;
        } else {
            self.space.get_or_insert(style);
        }
    }

    pub fn push_line(&mut self, is_needed: bool) -> Result<(), Refused> {
        self.space = None;
        let last = self.text.last();
        let is_cell_empty = self.cell_start == Some(self.text.len()) && last == Some(&b'\t');
        if !self.is_started || !is_needed && is_cell_empty {
            return Ok(());
        }
        if is_needed || last != Some(&b'\n') {
            self.text.push(b'\n');
            self.units += 1;
            self.soft_end = Some(self.text.len());
        }
        self.check()
    }

    pub fn push_tabs(&mut self, count: usize) -> Result<(), Refused> {
        if self.soft_end == Some(self.text.len()) && self.cell_start != self.soft_end {
            self.text.pop();
            self.units -= 1;
            if self.run_start > self.units
                && let Some(last) = self.runs.last_mut()
            {
                self.run_start = self.units;
                last.length -= 1;
                if last.length == 0 {
                    self.runs.pop();
                }
            }
        }
        if count > self.limits.units - self.units {
            return Err(Refused);
        }
        self.text.resize(self.text.len() + count, b'\t');
        self.units += count;
        self.is_started = true;
        Ok(())
    }

    pub fn finish(mut self, style: Style, ends_line: bool) -> Result<Html, Refused> {
        let mut style = style;
        if !ends_line && self.text.last() == Some(&b' ') {
            self.text.pop();
            self.units -= 1;
            if self.run_start > self.units
                && let Some(last) = self.runs.pop()
            {
                self.run_start = last.location as usize;
                style = Style { flags: last.style, link: last.link };
            }
        }
        self.end_run(style)?;
        Ok(Html { text: self.text, runs: self.runs, links: self.links })
    }
}
