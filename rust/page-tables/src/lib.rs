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
    has_spans: bool,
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

impl Frame {
    pub fn rich_content(&self, border: f64, row: usize, spec: [f64; 6]) -> Option<[f64; 5]> {
        let [height, width, left, top, horizontal, vertical] = spec;
        if ![width, left, top, border].into_iter().all(|n| n.is_finite() && n >= 0.0) || height.is_infinite() || height < 0.0 {
            return None;
        }
        let x = match horizontal {
            0.0 => border + left,
            1.0 => border + (self.width - border - width) / 2.0,
            2.0 => self.width - width - left,
            _ => return None,
        };
        let y = match vertical {
            0.0 => top,
            1.0 => top.max((self.height - height) / 2.0),
            2.0 => top.max(self.height - height - top),
            _ => return None,
        };
        let line = |origin| if origin > border / 2.0 + 0.5 { border } else { 0.0 };
        Some([x, y, line(self.y), line(self.x), (row % 2) as f64])
    }
}

#[derive(Debug, PartialEq)]
pub struct Layout {
    pub frames: Vec<Frame>,
    pub height: f64,
}

impl Table {
    pub fn place(row_lengths: &[usize], cells: &[Cell]) -> Option<Self> {
        let bound = row_lengths.iter().copied().max().unwrap_or(0);
        if bound > cells.len() {
            return None;
        }
        let cut = Self::place_spans(row_lengths, cells, bound, bound)?;
        if cut.columns <= bound || cells.iter().all(|c| c.colspan.max(1) as usize <= bound) {
            return Some(cut);
        }
        let mut whole = Self::place_spans(row_lengths, cells, bound, bound.max(1000))?;
        let starts = whole.column_starts();
        let packed = |column| starts.partition_point(|&start| start < column);
        for cell in &mut whole.cells {
            cell.columns = packed(cell.columns.start)..packed(cell.columns.end);
        }
        whole.columns = starts.len();
        let mut until = vec![0; whole.columns];
        let overlap = whole.cells.iter().any(|p| {
            until[p.columns.clone()].iter_mut().any(|end| std::mem::replace(end, p.rows.end) > p.rows.start)
        });
        let mut edges = cut.column_starts();
        edges.push(cut.columns);
        let same = edges.len() == whole.columns + 1
            && whole.cells.iter().zip(&cut.cells).all(|(whole, cut)| {
                cut.columns == (edges[whole.columns.start]..edges[whole.columns.end])
            });
        Some(if same || overlap { cut } else { whole })
    }

    fn column_starts(&self) -> Vec<usize> {
        let mut starts: Vec<_> = self.cells.iter().map(|p| p.columns.start).collect();
        starts.sort_unstable();
        starts.dedup();
        starts
    }

    fn place_spans(
        row_lengths: &[usize],
        cells: &[Cell],
        bound: usize,
        longest_span: usize,
    ) -> Option<Self> {
        let mut covered = Vec::new();
        let mut sparse = HashMap::new();
        let mut covered_until = 0;
        let mut rows = Vec::with_capacity(row_lengths.len());
        let mut placed = Vec::with_capacity(cells.len());
        let mut columns = 0;
        for (row, &count) in row_lengths.iter().enumerate() {
            let start = placed.len();
            let end = start.checked_add(count)?;
            let cells = cells.get(start..end)?;
            rows.push(start..end);
            if row >= covered_until && cells.iter().all(|c| c.colspan <= 1 && c.rowspan <= 1) {
                placed.extend((0..count).map(|column| Placement {
                    rows: row..row + 1,
                    columns: column..column + 1,
                }));
                columns = columns.max(count);
                continue;
            }

            let mut column = 0usize;
            let mut run_start = 0;
            for cell in cells {
                while let Some(&(until, next)) = covered.get(column).or_else(|| sparse.get(&column))
                {
                    if row >= until {
                        break;
                    }
                    column = next;
                }
                let width = (cell.colspan.max(1) as usize).min(longest_span);
                let height = (cell.rowspan.max(1) as usize).min(row_lengths.len() - row);
                let next = column.checked_add(width)?;
                if height > 1 {
                    let until = row + height;
                    covered_until = covered_until.max(until);
                    if column < bound {
                        if covered.len() <= column {
                            covered.resize(column + 1, (0, 0));
                        }
                        if covered[run_start] == (until, column) {
                            covered[run_start].1 = next;
                        } else {
                            run_start = column;
                        }
                        covered[column] = (until, next);
                    } else {
                        sparse.insert(column, (until, next));
                    }
                }
                placed.push(Placement {
                    rows: row..row + height,
                    columns: column..next,
                });
                column = next;
            }
            columns = columns.max(column);
        }
        (placed.len() == cells.len()).then_some(Self {
            rows,
            cells: placed,
            columns,
            has_spans: covered_until > 0,
        })
    }

    pub fn cells(&self) -> &[Placement] {
        &self.cells
    }

    pub fn sides(&self, cell: usize, rtl: bool, mode: Mode) -> Option<u8> {
        let p = self.cells.get(cell)?;
        let end = if mode == Mode::Reader { p.rows.start + 1 } else { p.rows.end };
        let left = p.columns.start == 0;
        let right = p.columns.end == self.columns;
        Some(u8::from(p.rows.start == 0)
            | (u8::from(if rtl { right } else { left }) << 1)
            | (u8::from(if rtl { left } else { right }) << 2)
            | (u8::from(end == self.rows.len()) << 3))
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
        let span_rows = if self.has_spans { self.rows.len() } else { 0 };
        let mut finishing: Vec<Vec<Frame>> = (0..span_rows).map(|_| Vec::new()).collect();
        let mut row_heights = Vec::with_capacity(span_rows);
        let mut covered_until = 0;
        let mut y = border / 2.0;
        let mut leading_column = 0;
        let mut leading_x = border / 2.0;
        let mut total = 0.0;
        for (row, range) in self.rows.iter().enumerate() {
            let mut height = 0.0f64;
            let mut content = false;
            let mut x = border / 2.0;
            let mut column = 0usize;
            let first = frames.len();
            if self.has_spans {
                frames.append(&mut finishing[row]);
            }
            let single = frames.len();
            for cell in range.clone() {
                let p = &self.cells[cell];
                if heights[cell].is_some() || (mode == Mode::Reader && row < covered_until) {
                    content = true;
                }
                if column != p.columns.start {
                    if column == 0 && p.columns.start == leading_column {
                        x = leading_x;
                    } else {
                        x = advance(column, p.columns.start, x);
                        if column == 0 {
                            leading_column = p.columns.start;
                            leading_x = x;
                        }
                    }
                }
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
            let start_row = |frame: &Frame| self.cells[frame.cell].rows.start;
            let mut seen = 0;
            let mut grown_after = 0;
            let empty_reader_row = mode == Mode::Reader && range.is_empty();
            for group in frames[first..single].chunk_by_mut(|a, b| start_row(a) == start_row(b)) {
                let start = start_row(&group[0]);
                let earlier = row_heights[start..].iter().fold(0.0, |h, v| h + v);
                for frame in group {
                    let measured = earlier + height;
                    if frame.height > measured {
                        if !empty_reader_row || heights[frame.cell].is_some() {
                            height += frame.height - measured;
                            grown_after = seen;
                            content = true;
                        }
                    } else {
                        frame.height = measured;
                    }
                    seen += 1;
                }
            }
            for group in frames[first..first + grown_after]
                .chunk_by_mut(|a, b| start_row(a) == start_row(b))
            {
                let start = start_row(&group[0]);
                let earlier = row_heights[start..].iter().fold(0.0, |h, v| h + v);
                let measured = earlier + height;
                for frame in group {
                    if frame.height < measured {
                        frame.height = measured;
                    }
                }
            }
            for frame in &mut frames[single..] {
                frame.height = height;
            }
            if self.has_spans {
                row_heights.push(height);
            }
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
