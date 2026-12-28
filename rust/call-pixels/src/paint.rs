use crate::block::{Block, SIDE};
use crate::boxes::Sums;
use crate::colors::{Pixels, Tint, paint, tint};
use crate::plane::{Plane, Shown};
use crate::turn::transpose;
use crate::{Frame, Order, Size, Turn};

const BLOCKS: usize = 4;
const TILE: usize = SIDE * BLOCKS;
const WIDEST: usize = 4096;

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

fn paint_part<'a>(frame: &Frame<'a>, size: Size, turn: Turn, order: Order, picture: &mut [u8]) {
    let turned = turn.turned(size);
    let is_plain = size == frame.size && !turn.quarter;
    let [whole, halved] = [frame.size, size].map(Size::halved);
    let y = Shown::new(frame.y, frame.size, size);
    let [u, v] = [frame.u, frame.v].map(|plane| Shown::new(plane, whole, halved));
    let stride = turned.width.min(WIDEST).next_multiple_of(TILE);
    let mut stripes = [stride, stride / 4, stride / 4].map(|stride| vec![0; if is_plain { 0 } else { stride * TILE }]);
    let mut sums = None;
    let blocks = stride / SIDE;
    let mut lines = [blocks, blocks / 2, blocks / 2].map(|blocks| vec![Block::default(); blocks]);
    let mut tints = vec![Tint::default(); blocks];
    let mut wide = vec![Pixels::default(); blocks];
    let pixels = picture.as_chunks_mut::<4>().0;
    let parts =
        (0..turned.height).step_by(TILE).flat_map(|top| (0..turned.width).step_by(WIDEST).map(move |left| (top, left)));
    for (top, left) in parts {
        let width = WIDEST.min(turned.width - left);
        let [luma, blueness, redness] = &mut stripes;
        let [y, u, v] = if is_plain {
            let part = |plane: Plane<'a>, part| plane.offset(top / part, false).offset(left / part, true);
            [part(frame.y, 1), part(frame.u, 2), part(frame.v, 2)]
        } else {
            let (place, half) = ([left, top], [left / 2, top / 2]);
            [
                fill::<BLOCKS>(&y, place, turn.quarter, luma, stride, &mut sums),
                fill::<{ BLOCKS / 2 }>(&u, half, turn.quarter, blueness, stride / 2, &mut sums),
                fill::<{ BLOCKS / 2 }>(&v, half, turn.quarter, redness, stride / 2, &mut sums),
            ]
        };
        for line in 0..TILE.min(turned.height - top) {
            let [luma, blueness, redness] = &mut lines;
            if line % 2 == 0 {
                let [u, v] = [(u, blueness), (v, redness)]
                    .map(|(plane, blocks)| padded(plane.row(line / 2, width.div_ceil(2)), blocks));
                tint(u, v, order, &mut tints);
            }
            let luma = padded(y.row(line, width), luma);
            let row = if turn.mirrors_rows { turned.height - 1 - top - line } else { top + line };
            let row = &mut pixels[row * turned.width..][..turned.width];
            if turn.mirrors_columns {
                paint(luma, &tints, &mut wide);
                for (pixel, &painted) in row[..turned.width - left].iter_mut().rev().zip(wide.as_flattened()) {
                    *pixel = painted;
                }
            } else {
                let (row, rest) = row[left..][..width].as_chunks_mut();
                paint(luma, &tints, row);
                if !rest.is_empty() {
                    let last = row.len();
                    paint(&luma[last..], &tints[last..], &mut wide[..1]);
                    rest.copy_from_slice(&wide[0][..rest.len()]);
                }
            }
        }
    }
}

#[inline(never)]
fn fill<'a, const COUNT: usize>(
    plane: &Shown,
    [left, top]: [usize; 2],
    quarter: bool,
    stripe: &'a mut [u8],
    stride: usize,
    sums: &mut Option<Box<Sums>>,
) -> Plane<'a> {
    let side = SIDE * COUNT;
    let width = stride.min(if quarter { plane.size.height } else { plane.size.width } - left);
    let mut tile: Tile<COUNT> = [[[Block::default(); COUNT]; SIDE]; COUNT];
    let mut turned = [[Block::default(); COUNT]; SIDE];
    for at in (0..width).step_by(side) {
        let (column, line) = if quarter { (top, left + at) } else { (left + at, top) };
        let count = side.min(plane.size.height - line);
        plane.read(column, line, &mut tile.as_flattened_mut()[..count], sums);
        let mut rows = stripe.chunks_exact_mut(stride);
        for (across, lines) in tile.iter().enumerate() {
            let lines = if quarter {
                transpose(&tile, across, &mut turned);
                &turned
            } else {
                lines
            };
            for (line, row) in lines.iter().zip(&mut rows) {
                row[at..][..side].copy_from_slice(line.as_flattened());
            }
        }
    }
    Plane { bytes: stripe, stride }
}

fn padded<'a>(row: &'a [u8], blocks: &'a mut [Block]) -> &'a [Block] {
    let (whole, rest) = row.as_chunks();
    if rest.is_empty() {
        return whole;
    }
    blocks.as_flattened_mut()[..row.len()].copy_from_slice(row);
    blocks
}
