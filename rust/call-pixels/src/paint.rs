use crate::block::{Block, SIDE};
use crate::boxes::Sums;
use crate::colors::{Pixels, Tint, paint, tint};
use crate::plane::Shown;
use crate::turn::transpose;
use crate::{Frame, Order, Size, Turn};

const BLOCKS: usize = 4;
const TILE: usize = SIDE * BLOCKS;

type Tile<const COUNT: usize> = [[[Block; COUNT]; SIDE]; COUNT];

pub fn paint_frame(frame: &Frame, size: Size, turn: Turn, order: Order, picture: &mut [u8]) {
    let turned = turn.turned(size);
    let most = (picture.len() / (4 << 20)).min(4).min(turned.height.div_ceil(TILE));
    if size != frame.size || most < 2 {
        return paint_part(frame, size, turn, order, picture);
    }
    let threads = std::thread::available_parallelism().map_or(1, usize::from).min(most);
    let rows = turned.height.div_ceil(threads).next_multiple_of(TILE);
    let mut rest = picture;
    let bands = std::sync::Mutex::new((0..turned.height).step_by(rows).map(|first| {
        let count = rows.min(turned.height - first);
        let len = count * turned.width * 4;
        let pixels = std::mem::take(&mut rest);
        let (head, tail) = pixels.split_at_mut(if turn.mirrors_rows { pixels.len() - len } else { len });
        let (band, remaining) = if turn.mirrors_rows { (tail, head) } else { (head, tail) };
        rest = remaining;
        (first, count, band)
    }));
    let work = || loop {
        let Some((first, count, band)) = bands.lock().unwrap_or_else(|e| e.into_inner()).next() else { break };
        let part = if turn.quarter { Size { width: count, ..size } } else { Size { height: count, ..size } };
        let input = Frame {
            size: part,
            y: frame.y.offset(first, turn.quarter),
            u: frame.u.offset(first / 2, turn.quarter),
            v: frame.v.offset(first / 2, turn.quarter),
        };
        paint_part(&input, part, turn, order, band);
    };
    std::thread::scope(|scope| {
        for _ in 1..threads {
            let _ = std::thread::Builder::new().spawn_scoped(scope, work);
        }
        work();
    });
}

fn paint_part(frame: &Frame, size: Size, turn: Turn, order: Order, picture: &mut [u8]) {
    let y = Shown::new(frame.y, frame.size, size);
    let u = Shown::new(frame.u, frame.size.halved(), size.halved());
    let v = Shown::new(frame.v, frame.size.halved(), size.halved());
    let turned = turn.turned(size);
    let pixels = picture.as_chunks_mut().0;
    let mut luma = Tile::<BLOCKS>::default();
    let [mut blueness, mut redness] = [Tile::<{ BLOCKS / 2 }>::default(); 2];
    let mut sums = None;
    let mut tints = [Tint::default(); BLOCKS];
    let mut wide = [Pixels::default(); BLOCKS];
    for line in (0..size.height).step_by(TILE) {
        for column in (0..size.width).step_by(TILE) {
            read(&y, column, line, turn, &mut luma, &mut sums);
            read(&u, column / 2, line / 2, turn, &mut blueness, &mut sums);
            read(&v, column / 2, line / 2, turn, &mut redness, &mut sums);
            let (column, line) = if turn.quarter { (line, column) } else { (column, line) };
            let count = TILE.min(turned.width - column);
            let blocks = count.div_ceil(SIDE * 2) * 2;
            let start = if turn.mirrors_columns { turned.width - column - count } else { column };
            for (at, luma) in luma.as_flattened().iter().enumerate().take(turned.height - line) {
                if at % 2 == 0 {
                    let [u, v] = [&blueness, &redness].map(|tile| &tile.as_flattened()[at / 2][..blocks / 2]);
                    tint(u, v, order, &mut tints);
                }
                let row = if turn.mirrors_rows { turned.height - 1 - line - at } else { line + at };
                let row = &mut pixels[row * turned.width + start..][..count];
                if count == TILE {
                    paint(luma, &tints, row.as_chunks_mut().0);
                } else {
                    paint(&luma[..blocks], &tints, &mut wide);
                    let skipped = if turn.mirrors_columns { blocks * SIDE - count } else { 0 };
                    row.copy_from_slice(&wide.as_flattened()[skipped..][..count]);
                }
            }
        }
    }
}

fn read<const COUNT: usize>(
    plane: &Shown,
    column: usize,
    line: usize,
    turn: Turn,
    tile: &mut Tile<COUNT>,
    sums: &mut Option<Sums>,
) {
    let lines = tile.as_flattened_mut();
    let count = lines.len().min(plane.size.height - line);
    plane.read(column, line, &mut lines[..count], sums);
    let step = SIDE * COUNT / 2;
    if turn.quarter {
        if turn.mirrors_columns {
            lines[..count.next_multiple_of(step)].reverse();
        }
        let rows = *tile;
        transpose(&rows, tile);
    } else if turn.mirrors_columns {
        let width = plane.size.width - column;
        for line in &mut lines[..count] {
            let line = line.as_flattened_mut();
            if width >= line.len() {
                line.reverse();
            } else {
                line[..width.next_multiple_of(step)].reverse();
            }
        }
    }
}
