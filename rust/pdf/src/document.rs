use crate::{
    File, MAX_PIXELS, Page, PageBox, Unpack,
    budget::{Budget, PAGE_WORK},
    canvas::Canvas,
    font::FontSource,
    matrix::Matrix,
    painter::Painter,
};
use path_raster::Point;

impl PageBox {
    pub(crate) fn corners(self) -> [Point; 4] {
        [[self.left, self.bottom], [self.right, self.bottom], [self.right, self.top], [self.left, self.top]]
    }
}

impl Page<'_> {
    fn transform(&self, width: f64, height: f64) -> Matrix {
        let b = self.bounds;
        let (turn, w, h) = match self.turns {
            1 => ([0., 1., 1., 0., -b.bottom, -b.left], b.height(), b.width()),
            2 => ([-1., 0., 0., 1., b.right, -b.bottom], b.width(), b.height()),
            3 => ([0., -1., -1., 0., b.top, b.right], b.height(), b.width()),
            _ => ([1., 0., 0., -1., -b.left, b.top], b.width(), b.height()),
        };
        Matrix(turn) * Matrix([width / w, 0., 0., height / h, 0., 0.])
    }
}

pub struct Document<'a> {
    file: File<'a>,
    fonts: &'a dyn FontSource,
    cancelled: &'a dyn Fn() -> bool,
}

impl<'a> Document<'a> {
    pub fn open(bytes: &'a [u8], fonts: &'a dyn FontSource) -> Option<Self> {
        Self::with_options(bytes, &|| false, &(), fonts)
    }
    pub fn with_options(
        bytes: &'a [u8],
        cancelled: &'a dyn Fn() -> bool,
        unpack: &'a dyn Unpack,
        fonts: &'a dyn FontSource,
    ) -> Option<Self> {
        Some(Self { file: File::with_options(bytes, cancelled, unpack)?, fonts, cancelled })
    }
    pub fn page_count(&self) -> usize {
        self.file.pages.len()
    }
    pub fn size(&self, index: usize) -> Option<(f64, f64)> {
        self.file.size(index)
    }
    pub fn pixels(&mut self, index: usize, width: usize, height: usize) -> Option<Vec<u8>> {
        self.file.budget = Budget::new(PAGE_WORK, self.cancelled);
        self.file.paint(index, width, height, self.fonts)
    }
    pub fn text(&mut self, index: usize) -> Option<String> {
        self.file.budget = Budget::new(PAGE_WORK, self.cancelled);
        self.file.extract_text(index, self.fonts)
    }
}

impl<'a> File<'a> {
    pub fn paint(&mut self, index: usize, width: usize, height: usize, fonts: &'a dyn FontSource) -> Option<Vec<u8>> {
        if height == 0 || width == 0 || width > MAX_PIXELS / height {
            return None;
        }
        let page = self.pages.get(index)?.clone();
        let mut on_paper = page.dictionary.get("Group").is_none();
        loop {
            let mut canvas = Canvas::new(width, height, &mut self.budget)?;
            if on_paper {
                canvas.erase(255);
            }
            let mut painter = Painter::new(self, canvas, page.transform(width as f64, height as f64), false, fonts);
            painter.on_paper = on_paper;
            painter.draw(&page);
            if painter.needs_layer {
                on_paper = false;
                continue;
            }
            painter.canvas.flatten();
            return (!painter.file.budget.stopped()).then_some(painter.canvas.pixels);
        }
    }

    pub fn extract_text(&mut self, index: usize, fonts: &'a dyn FontSource) -> Option<String> {
        let page = self.pages.get(index)?.clone();
        let (w, h) = page.size();
        let canvas = Canvas::new(1, 1, &mut self.budget)?;
        let mut painter = Painter::new(self, canvas, page.transform(w, h), true, fonts);
        painter.draw(&page);
        (!painter.file.budget.stopped()).then_some(painter.string)
    }
}
