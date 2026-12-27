use std::ops::Range;

#[derive(Clone, Copy, Debug)]
pub struct Stretch {
    pub start: usize,
    pub end: usize,
    pub cover: Option<f32>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Part<'a> {
    Even { start: usize, end: usize, cover: f32 },
    Cells { start: usize, covers: &'a [f32] },
}

#[derive(Clone, Copy, Debug)]
pub struct Row<'a> {
    pub row: usize,
    pub start: usize,
    pub end: usize,
    pub(super) stretches: &'a [Stretch],
    pub(super) covers: &'a [f32],
}

impl<'a> Row<'a> {
    pub fn columns(&self) -> Range<usize> {
        self.start..self.end
    }

    pub fn parts(&self) -> impl Iterator<Item = Part<'a>> {
        let Self { start, end, stretches, covers, .. } = *self;
        stretches.iter().filter_map(move |stretch| {
            let (start, end) = (stretch.start.max(start), stretch.end.min(end));
            (start < end).then(|| match stretch.cover {
                Some(cover) => Part::Even { start, end, cover },
                None => Part::Cells { start, covers: &covers[start..end] },
            })
        })
    }
}
