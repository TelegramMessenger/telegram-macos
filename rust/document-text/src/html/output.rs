use super::{
    Html, Limits, Run,
    style::{HIDDEN, LASTING, PREFORMATTED},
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

    pub fn push(&mut self, style: Style, text: &[u8]) -> Result<(), Refused> {
        if style.has(HIDDEN) {
            return Ok(());
        }
        let mut text = text;
        if style.has(PREFORMATTED) && text.starts_with(b"\n") {
            if self.space.is_none() && self.soft_end == Some(self.text.len()) {
                text = &text[1..];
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
        self.text.extend_from_slice(text);
        self.units += utf16_length(text);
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
        if !self.is_started {
            return Ok(());
        }
        if is_needed || self.text.last() != Some(&b'\n') {
            self.text.push(b'\n');
            self.units += 1;
            self.soft_end = Some(self.text.len());
        }
        self.check()
    }

    pub fn push_tab(&mut self) -> Result<(), Refused> {
        self.text.push(b'\t');
        self.units += 1;
        self.is_started = true;
        self.check()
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
