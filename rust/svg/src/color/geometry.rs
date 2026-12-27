use super::words::{Kind, Name};
use crate::line::Lines;
use crate::matrix::Matrix;
use crate::memory::{Error, Memory};
use crate::number::{Reach, pixels};

const BYTES: usize = 1 << 27;
const BYTES_OF_THE_READER: usize = 40_056;
const BYTES_OF_A_SHAPE: usize = 184;

pub fn trace<'a>(
    kind: Kind,
    attributes: impl Iterator<Item = (Name, &'a [u8])>,
    view: [f32; 2],
    font_size: f32,
    records_joints: bool,
    lines: &mut Lines,
) -> Result<(), Error> {
    const PLAIN: &Matrix = &Matrix::IDENTITY;
    lines.restart(Memory::of(BYTES));
    lines.records_joints = records_joints && kind == Kind::Path;
    lines.memory.take(BYTES_OF_THE_READER)?;
    let diagonal = (view[0] * view[0] + view[1] * view[1]).sqrt() / 2f32.sqrt();
    let (mut from, mut to, mut radii) = ([0.0; 2], [0.0; 2], [-1.0; 2]);
    let mut data = None;
    for (name, value) in attributes {
        let length = |whole| pixels(value, font_size, Reach::of(whole));
        match (kind, name) {
            (Kind::Rect, Name::X) | (Kind::Circle | Kind::Ellipse, Name::Cx) | (Kind::Line, Name::X1) => {
                from[0] = length(view[0]);
            }
            (Kind::Rect, Name::Y) | (Kind::Circle | Kind::Ellipse, Name::Cy) | (Kind::Line, Name::Y1) => {
                from[1] = length(view[1]);
            }
            (Kind::Rect, Name::Width) | (Kind::Line, Name::X2) => to[0] = length(view[0]),
            (Kind::Rect, Name::Height) | (Kind::Line, Name::Y2) => to[1] = length(view[1]),
            (Kind::Rect | Kind::Ellipse, Name::Rx) => radii[0] = length(view[0]),
            (Kind::Rect | Kind::Ellipse, Name::Ry) => radii[1] = length(view[1]),
            (Kind::Circle, Name::R) => radii = [length(diagonal); 2],
            (Kind::Path, Name::D) => data = Some(value),
            (Kind::Polyline | Kind::Polygon, Name::Points) => lines.corners(value)?,
            _ => {}
        }
    }
    match kind {
        Kind::Path => lines.trace::<true>(data.unwrap_or_default(), PLAIN)?,
        Kind::Rect if to[0] > 0.0 && to[1] > 0.0 => lines.rect([from[0], from[1], to[0], to[1]], radii, PLAIN)?,
        Kind::Circle | Kind::Ellipse => {
            if radii[0] < 0.0 {
                radii[0] = radii[1];
            }
            if radii[1] < 0.0 {
                radii[1] = radii[0];
            }
            lines.oval(from, radii, PLAIN)?;
        }
        Kind::Line => lines.line(from, to, PLAIN)?,
        Kind::Polyline | Kind::Polygon => lines.end_path(PLAIN, kind == Kind::Polygon)?,
        _ => {}
    }
    if !lines.paths.is_empty() {
        lines.memory.take(BYTES_OF_A_SHAPE)?;
        lines.paths.reverse();
    }
    Ok(())
}
