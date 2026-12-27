#![forbid(unsafe_code)]

use std::ops::Range;

const INSET: f64 = 12.0;
const SIZE: f64 = 36.0;

#[derive(Clone, Copy, Debug)]
pub struct Row {
    pub height: f64,
    pub channel: Option<i64>,
    pub gallery_top: f64,
    pub gallery_height: f64,
    pub gallery_offset: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Avatar {
    Hidden,
    Own(f64),
    End(f64),
}

#[derive(Clone, Debug, PartialEq)]
pub struct Run {
    pub rows: Range<usize>,
    pub top: f64,
    pub bottom: f64,
}

#[derive(Debug, PartialEq)]
pub struct Pinned {
    pub first: usize,
    pub owner: usize,
    pub x: f64,
    pub y: f64,
}

#[derive(Debug, Default, PartialEq)]
pub struct Placement {
    pub runs: Vec<Run>,
    pub rows: Vec<Option<Avatar>>,
    pub pinned: Vec<Pinned>,
}

#[derive(Clone, Copy, Debug)]
pub struct PlacedRow {
    pub top: f64,
    pub height: f64,
    pub gallery_top: f64,
    pub gallery_height: f64,
    pub gallery_offset: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Placed {
    Own(f64),
    End(f64),
    Pinned { owner: usize, x: f64, y: f64 },
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ChangedRow {
    pub index: usize,
    pub avatar: Avatar,
    pub changed: bool,
}

#[derive(Debug, Default, PartialEq)]
pub struct ScrollPlacement {
    pub updates: Vec<ChangedRow>,
    pub pinned: Vec<Pinned>,
}

#[derive(Clone, Default)]
pub struct FeedRuns {
    rows: Vec<Row>,
    runs: Vec<Run>,
    avatars: Vec<Option<Avatar>>,
    placed: Range<usize>,
    dirty_offsets: Vec<usize>,
}

pub fn place_run(rows: &[PlacedRow], viewport_top: f64, inset: f64) -> Option<Placed> {
    let first = rows.first()?;
    let last = rows.last()?;
    let pin = viewport_top + INSET;
    let attached = first.top + INSET;
    let ended = last.top + last.height - SIZE - INSET;
    let target = if pin - attached < 1.0 { attached } else { pin };
    let y = if ended < target { ended } else { target };
    let owner = rows
        .iter()
        .position(|row| row.top <= y && row.top + row.height > y)
        .unwrap_or(0);
    let row = &rows[owner];
    let x = if row.gallery_height > 0.0
        && row.gallery_top < y + SIZE
        && row.gallery_top + row.gallery_height > y
    {
        -row.gallery_offset.max(0.0).min(60.0)
    } else {
        0.0
    };
    Some(if y == ended {
        Placed::End(x)
    } else if y == attached {
        Placed::Own(x)
    } else {
        Placed::Pinned {
            owner,
            x,
            y: inset + INSET,
        }
    })
}

fn place_group(
    rows: &[Row],
    start: usize,
    end: usize,
    top: f64,
    bottom: f64,
    viewport_top: f64,
    visible_bottom: f64,
    inset: f64,
) -> Placed {
    let pin = viewport_top + INSET;
    let attached = top + INSET;
    let ended = bottom - SIZE - INSET;
    let target = if pin - attached < 1.0 { attached } else { pin };
    let y = if ended < target { ended } else { target };
    let mut owner = start;
    let mut owner_top = top;
    let mut row_top = top;
    for (i, row) in rows[start..end].iter().enumerate() {
        let next = row_top + row.height;
        if row_top <= y && next > y {
            owner = start + i;
            owner_top = row_top;
            break;
        }
        row_top = next;
    }
    let x = rows[owner].shift(owner_top, y, viewport_top, visible_bottom);
    if y == ended {
        Placed::End(x)
    } else if y == attached {
        Placed::Own(x)
    } else {
        Placed::Pinned {
            owner,
            x,
            y: inset + INSET,
        }
    }
}

pub fn rebuild(rows: &[Row], viewport_top: f64, inset: f64, height: f64) -> Placement {
    let mut result = Placement {
        rows: Vec::with_capacity(rows.len()),
        ..Placement::default()
    };
    let visible_bottom = viewport_top + (height - inset).max(0.0);
    let mut bottom = 0.0;
    for group in rows.chunk_by(|a, b| a.channel == b.channel) {
        let start = result.rows.len();
        let end = start + group.len();
        let top = bottom;
        for row in group {
            bottom += row.height;
        }
        if group[0].channel.is_none() {
            result.rows.resize(end, None);
            continue;
        }
        result.runs.push(Run {
            rows: start..end,
            top,
            bottom,
        });
        result.rows.resize(end, Some(Avatar::Hidden));
        match place_group(
            rows,
            start,
            end,
            top,
            bottom,
            viewport_top,
            visible_bottom,
            inset,
        ) {
            Placed::End(x) => result.rows[end - 1] = Some(Avatar::End(x)),
            Placed::Own(x) => result.rows[start] = Some(Avatar::Own(x)),
            Placed::Pinned { owner, x, y } => result.pinned.push(Pinned {
                first: start,
                owner,
                x,
                y,
            }),
        }
    }
    result
}

impl FeedRuns {
    fn run_range(&self, top: f64, bottom: f64) -> Range<usize> {
        let low = self.runs.partition_point(|run| run.bottom <= top);
        let mut end = low;
        while end < self.runs.len() && self.runs[end].top < bottom {
            end += 1;
        }
        low..end
    }

    pub fn row_count(&self) -> usize {
        self.rows.len()
    }

    pub fn rebuild(
        &mut self,
        rows: Vec<Row>,
        viewport_top: f64,
        inset: f64,
        height: f64,
    ) -> Placement {
        let placement = rebuild(&rows, viewport_top, inset, height);
        self.dirty_offsets.clear();
        for (index, row) in rows.iter().enumerate() {
            if row.gallery_offset != 0.0 {
                self.dirty_offsets.push(index);
            }
        }
        self.rows = rows;
        self.runs = placement
            .runs
            .iter()
            .map(|r| Run {
                rows: r.rows.clone(),
                top: r.top,
                bottom: r.bottom,
            })
            .collect();
        self.avatars = placement.rows.clone();
        let span = height.max(1.0);
        self.placed = self.run_range(viewport_top - span, viewport_top + span * 2.0);
        placement
    }

    pub fn suspend(&mut self) {
        for slot in &mut self.avatars {
            *slot = None;
        }
        self.placed = 0..0;
    }

    pub fn scroll(
        &mut self,
        viewport_top: f64,
        inset: f64,
        height: f64,
        offsets: &[(usize, f64)],
    ) -> ScrollPlacement {
        for index in self.dirty_offsets.drain(..) {
            if let Some(row) = self.rows.get_mut(index) {
                row.gallery_offset = 0.0;
            }
        }
        for &(index, offset) in offsets {
            if let Some(row) = self.rows.get_mut(index) {
                row.gallery_offset = offset;
                self.dirty_offsets.push(index);
            }
        }
        let visible_bottom = viewport_top + (height - inset).max(0.0);
        let span = height.max(1.0);
        let window = self.run_range(viewport_top - span, viewport_top + span * 2.0);
        let lower = if self.placed.is_empty() {
            window.start
        } else {
            window.start.min(self.placed.start)
        };
        let upper = if self.placed.is_empty() {
            window.end
        } else {
            window.end.max(self.placed.end)
        }
        .min(self.runs.len());
        let mut out = ScrollPlacement::default();
        for run in &self.runs[lower..upper] {
            let start = run.rows.start;
            let end = run.rows.end;
            let placed = place_group(
                &self.rows,
                start,
                end,
                run.top,
                run.bottom,
                viewport_top,
                visible_bottom,
                inset,
            );
            if let Placed::Pinned { owner, x, y } = placed {
                out.pinned.push(Pinned {
                    first: start,
                    owner,
                    x,
                    y,
                });
            }
            for index in start..end {
                let avatar = match placed {
                    Placed::End(x) if index == end - 1 => Avatar::End(x),
                    Placed::Own(x) if index == start => Avatar::Own(x),
                    _ => Avatar::Hidden,
                };
                if self.avatars[index] != Some(avatar) {
                    let changed = self.avatars[index].unwrap_or(Avatar::Own(0.0)) != avatar;
                    self.avatars[index] = Some(avatar);
                    out.updates.push(ChangedRow {
                        index,
                        avatar,
                        changed,
                    });
                }
            }
        }
        self.placed = window;
        out
    }
}

impl Row {
    fn shift(&self, top: f64, y: f64, viewport_top: f64, visible_bottom: f64) -> f64 {
        let gallery_top = top + self.gallery_top;
        if self.gallery_height > 0.0
            && gallery_top < y + SIZE
            && gallery_top + self.gallery_height > y
        {
            if top < visible_bottom && top + self.height > viewport_top && self.gallery_offset > 0.0
            {
                -self.gallery_offset.min(60.0)
            } else {
                -0.0
            }
        } else {
            0.0
        }
    }
}
