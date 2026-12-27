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

#[derive(Debug, PartialEq)]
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

pub fn rebuild(rows: &[Row], viewport_top: f64, inset: f64, height: f64) -> Placement {
    let mut result = Placement {
        rows: Vec::with_capacity(rows.len()),
        ..Placement::default()
    };
    let visible_bottom = viewport_top + (height - inset).max(0.0);
    let pin = viewport_top + INSET;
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
        let attached = top + INSET;
        let ended = bottom - SIZE - INSET;
        let target = if pin - attached < 1.0 { attached } else { pin };
        let y = if ended < target { ended } else { target };
        let mut owner = start;
        let mut owner_top = top;
        let mut row_top = top;
        for (i, row) in group.iter().enumerate() {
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
            result.rows[end - 1] = Some(Avatar::End(x));
        } else if y == attached {
            result.rows[start] = Some(Avatar::Own(x));
        } else {
            result.pinned.push(Pinned {
                first: start,
                owner,
                x,
                y: inset + INSET,
            });
        }
    }
    result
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
