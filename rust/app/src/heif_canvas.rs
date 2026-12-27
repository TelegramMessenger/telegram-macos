use std::sync::{Mutex, PoisonError};

use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use telegram_images::canvas::{Area, Canvas, Grid, Layout, Planes, Space};

struct Drawing {
    canvas: Option<Canvas>,
    columns: (usize, usize),
}

fn number(input: &mut &[u8]) -> Option<usize> {
    let (head, rest) = input.split_first_chunk::<8>()?;
    *input = rest;
    Some(u64::from_le_bytes(*head) as usize)
}

fn part<'a>(input: &mut &'a [u8], count: usize) -> Option<&'a [u8]> {
    let (head, rest) = input.split_at_checked(count)?;
    *input = rest;
    Some(head)
}

fn grid(input: &mut &[u8]) -> Option<Grid> {
    let (cell_width, cell_height, columns) = (number(input)?, number(input)?, number(input)?);
    let (matrix, range) = (number(input)?, number(input)?);
    Some(Grid {
        cell_width,
        cell_height,
        columns,
        matrix: (matrix != usize::MAX).then_some(matrix),
        is_full_range: (range < 2).then_some(range == 1),
    })
}

fn tile<'a>(input: &mut &'a [u8]) -> Option<Planes<'a>> {
    let (width, height) = (number(input)?, number(input)?);
    let (chroma_width, chroma_height) = (number(input)?, number(input)?);
    let (matrix, range) = (number(input)?, number(input)?);
    let chroma = chroma_width.checked_mul(chroma_height)?;
    Some(Planes {
        width,
        height,
        chroma_width,
        chroma_height,
        luma: part(input, width.checked_mul(height)?)?,
        blue: part(input, chroma)?,
        red: part(input, chroma)?,
        matrix,
        is_full_range: range == 1,
    })
}

fn session(mut input: &[u8]) -> Option<Mutex<Drawing>> {
    let input = &mut input;
    let area = Area {
        x: number(input)?,
        y: number(input)?,
        width: number(input)?,
        height: number(input)?,
    };
    let colour = grid(input)?;
    let has_alpha = number(input)? != 0;
    let alpha = Some(grid(input)?).filter(|_| has_alpha);
    let orientation = number(input)?;
    let (width, height, is_turned) = (number(input)?, number(input)?, number(input)? != 0);
    let space = match number(input)? {
        0 => Space::Srgb,
        1 => Space::DisplayP3,
        2 => Space::Profile(input),
        _ => return None,
    };
    let layout = Layout {
        area,
        colour,
        alpha,
        orientation,
    };
    let canvas = Canvas::new(layout, width, height, is_turned, space)?;
    let columns = (colour.columns, alpha.map_or(0, |grid| grid.columns));
    Some(Mutex::new(Drawing {
        canvas: Some(canvas),
        columns,
    }))
}

pub fn open(_id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || session(input))
}

fn band(id: u64, mut input: &[u8]) -> bool {
    let Some(session) = find::<Mutex<Drawing>>(id) else {
        return false;
    };
    let mut session = session.lock().unwrap_or_else(PoisonError::into_inner);
    let (colour, alpha) = session.columns;
    let mut tiles = Vec::new();
    while !input.is_empty() {
        let Some(tile) = tile(&mut input) else {
            return false;
        };
        tiles.push(tile);
    }
    if colour.checked_add(alpha) != Some(tiles.len()) {
        return false;
    }
    let (colour, alpha) = tiles.split_at(colour);
    session
        .canvas
        .as_mut()
        .is_some_and(|canvas| canvas.draw(colour, alpha, &mut || false))
}

pub fn draw(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| band(id, input).then(Vec::new))
}

pub fn pixels(id: u64, _input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        find::<Mutex<Drawing>>(id)?
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .canvas
            .take()?
            .finish()
    })
}

#[cfg(test)]
mod tests {
    fn numbers(values: &[usize]) -> Vec<u8> {
        values
            .iter()
            .flat_map(|&value| (value as u64).to_le_bytes())
            .collect()
    }

    fn setup(width: usize) -> Vec<u8> {
        let none = usize::MAX;
        numbers(&[
            0, 0, 2, 2, 2, 2, 1, none, 2, 0, 0, 0, 0, 0, 0, 1, width, 2, 0, 0,
        ])
    }

    fn gray(level: u8) -> Vec<u8> {
        let mut tile = numbers(&[2, 2, 0, 0, 1, 1]);
        tile.extend([level; 4]);
        tile
    }

    #[test]
    fn wrong_sizes_are_refused() {
        assert!(super::session(&setup(2)).is_some());
        assert!(super::session(&setup(3)).is_none());
        assert!(super::session(&setup(2)[..100]).is_none());
        assert!(super::tile(&mut gray(7).as_slice()).is_some());
        assert!(super::tile(&mut &gray(7)[..51]).is_none());
        assert!(super::tile(&mut numbers(&[usize::MAX, 2, 0, 0, 1, 1]).as_slice()).is_none());
        assert!(super::tile(&mut numbers(&[2, 2, usize::MAX, 2, 1, 1]).as_slice()).is_none());
    }
}
