use crate::{Block, spacing};

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub enum Fit {
    #[default]
    Fixed,
    Divider,
    Code,
    Formula,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Piece {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
    pub ink_right: f64,
    pub fit: Fit,
}

#[derive(Clone, Debug, PartialEq)]
pub struct MeasuredBlock {
    pub kind: Block,
    pub pill: f64,
    pub pieces: Vec<Piece>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Placement {
    pub dx: f64,
    pub dy: f64,
    pub width: f64,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Message {
    pub width: f64,
    pub height: f64,
    pub bottom: Option<usize>,
    pub placements: Vec<Placement>,
}

impl Message {
    pub fn prepare(column: f64, inset: f64, fit: bool, blocks: &[MeasuredBlock]) -> Option<Self> {
        if !column.is_finite() || column < 0. || !inset.is_finite() || inset < 0. {
            return None;
        }
        let mut answer = Self::default();
        let mut previous = None;
        let mut bottom = f64::NEG_INFINITY;
        for block in blocks {
            if !block.pill.is_finite() || block.pill < 0. {
                return None;
            }
            let dy = answer.height + spacing(previous, Some(block.kind));
            for piece in &block.pieces {
                let Piece { x, y, width, height, ink_right, .. } = *piece;
                let edge = (y + dy) + height;
                if ![x, y, width, height, ink_right, edge, x + width].into_iter().all(f64::is_finite)
                    || width < 0. || height < 0.
                {
                    return None;
                }
                if edge > bottom {
                    bottom = edge;
                    answer.bottom = Some(answer.placements.len());
                }
                if edge > answer.height {
                    answer.height = edge;
                    previous = Some(block.kind);
                }
                answer.width = answer.width.max(ink_right.ceil() + inset);
                answer.placements.push(Placement { dx: 0., dy, width });
            }
        }
        answer.height += spacing(previous, None);
        answer.width = if fit { column.min(answer.width) } else { column };
        let available = answer.width - inset * 2.;
        if !answer.height.is_finite() || !available.is_finite() {
            return None;
        }
        let mut places = answer.placements.iter_mut();
        for block in blocks {
            let shift = (answer.width - block.pill) / 2. - inset;
            for piece in &block.pieces {
                let place = places.next()?;
                if fit && block.pill > 0. && shift > 0.5 {
                    place.dx = shift;
                }
                match piece.fit {
                    Fit::Divider if fit => place.dx = inset + ((available - piece.width).max(0.) / 2.).floor() - piece.x,
                    Fit::Code if fit => place.width = (answer.width - inset - piece.x).max(0.),
                    Fit::Formula => place.dx = inset + ((available - piece.width) / 2.).max(0.) - piece.x,
                    _ => {}
                }
                if !place.dx.is_finite() || !place.width.is_finite() {
                    return None;
                }
            }
        }
        Some(answer)
    }
}
