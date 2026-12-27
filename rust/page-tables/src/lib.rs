#![forbid(unsafe_code)]

pub mod reader;
use std::collections::HashMap;
use std::ops::Range;

#[derive(Clone, Copy, Debug)]
pub struct Cell {
    pub colspan: i32,
    pub rowspan: i32,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Placement {
    pub rows: Range<usize>,
    pub columns: Range<usize>,
}

pub struct Table {
    rows: Vec<Range<usize>>,
    cells: Vec<Placement>,
    columns: usize,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Mode {
    Reader,
    RichMessage,
}

#[derive(Debug, PartialEq)]
pub struct Frame {
    pub cell: usize,
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

#[derive(Debug, PartialEq)]
pub struct Layout {
    pub frames: Vec<Frame>,
    pub height: f64,
}

impl Table {
    pub fn place(row_lengths: &[usize], cells: &[Cell]) -> Option<Self> {
        let bound = row_lengths.iter().copied().max().unwrap_or(0);
        let mut covered = HashMap::new();
        let mut rows = Vec::with_capacity(row_lengths.len());
        let mut placed = Vec::with_capacity(cells.len());
        let mut columns = 0;
        for (row, &count) in row_lengths.iter().enumerate() {
            let start = placed.len();
            let end = start.checked_add(count)?;
            let mut column = 0usize;
            for cell in cells.get(start..end)? {
                while let Some(&(until, next)) = covered.get(&column) {
                    if row >= until {
                        break;
                    }
                    column = next;
                }
                let width = (cell.colspan.max(1) as usize).min(bound);
                let height = (cell.rowspan.max(1) as usize).min(row_lengths.len() - row);
                let next = column.checked_add(width)?;
                if height > 1 {
                    covered.insert(column, (row + height, next));
                }
                placed.push(Placement {
                    rows: row..row + height,
                    columns: column..next,
                });
                column = next;
            }
            rows.push(start..end);
            columns = columns.max(column);
        }
        (placed.len() == cells.len()).then_some(Self {
            rows,
            cells: placed,
            columns,
        })
    }

    pub fn cells(&self) -> &[Placement] {
        &self.cells
    }

    pub fn column_count(&self) -> usize {
        self.columns
    }

    pub fn layout(
        &self,
        widths: &[f64],
        heights: &[Option<f64>],
        border: f64,
        mode: Mode,
    ) -> Option<Layout> {
        if heights.len() != self.cells.len() {
            return None;
        }
        let advance = |from: usize, to: usize, x: f64| {
            widths[from.min(widths.len())..to.min(widths.len())]
                .iter()
                .fold(x, |x, w| x + w)
        };
        let mut frames = Vec::with_capacity(self.cells.len());
        let mut finishing: Vec<Vec<Frame>> = (0..self.rows.len()).map(|_| Vec::new()).collect();
        let mut row_heights = Vec::with_capacity(self.rows.len());
        let mut covered_until = 0;
        let mut y = border / 2.0;
        let mut total = 0.0;
        for (row, range) in self.rows.iter().enumerate() {
            let mut height = 0.0f64;
            let mut content = false;
            let mut x = border / 2.0;
            let mut column = 0usize;
            let first = frames.len();
            frames.append(&mut finishing[row]);
            let single = frames.len();
            for cell in range.clone() {
                let p = &self.cells[cell];
                if heights[cell].is_some() || (mode == Mode::Reader && row < covered_until) {
                    content = true;
                }
                x = advance(column, p.columns.start, x);
                let width = advance(p.columns.start, p.columns.end, 0.0);
                let frame = Frame {
                    cell,
                    x,
                    y,
                    width,
                    height: heights[cell].unwrap_or(20.0),
                };
                if p.rows.len() == 1 {
                    height = height.max(heights[cell].unwrap_or(0.0));
                    frames.push(frame);
                } else {
                    covered_until = covered_until.max(p.rows.end);
                    finishing[p.rows.end - 1].push(frame);
                }
                x += width;
                column = p.columns.end;
            }
            for frame in &mut frames[first..single] {
                let start = self.cells[frame.cell].rows.start;
                let measured = row_heights[start..].iter().fold(0.0, |h, v| h + v) + height;
                if frame.height > measured {
                    height += frame.height - measured;
                } else {
                    frame.height = measured;
                }
            }
            for frame in &mut frames[single..] {
                frame.height = height;
            }
            row_heights.push(height);
            if content || (mode == Mode::RichMessage && row < covered_until) {
                total += height;
                y += height;
            }
        }
        Some(Layout {
            frames,
            height: total + border,
        })
    }
}
