use std::io::Read;

use telegram_images::canvas::{Area, Canvas, Grid, Layout, Planes, Space};

struct Bytes<'a>(&'a [u8]);

impl<'a> Bytes<'a> {
    fn number(&mut self) -> usize {
        let (head, rest) = self.0.split_first_chunk::<4>().expect("a number");
        self.0 = rest;
        u32::from_le_bytes(*head) as usize
    }

    fn blob(&mut self) -> &'a [u8] {
        let length = self.number();
        let (head, rest) = self.0.split_at(length);
        self.0 = rest;
        head
    }

    fn grid(&mut self) -> Grid {
        let (cell_width, cell_height, columns) = (self.number(), self.number(), self.number());
        let matrix = self.number().checked_sub(1);
        let is_full_range = self.number().checked_sub(1).map(|value| value != 0);
        Grid { cell_width, cell_height, columns, matrix, is_full_range }
    }

    fn planes(&mut self) -> Planes<'a> {
        let [width, height, chroma_width, chroma_height, matrix, full] = [(); 6].map(|()| self.number());
        let (luma, blue, red) = (self.blob(), self.blob(), self.blob());
        let is_full_range = full != 0;
        Planes { width, height, chroma_width, chroma_height, luma, blue, red, matrix, is_full_range }
    }
}

fn compose(mut canvas: Canvas, layout: Layout, tiles: &[Planes]) -> Option<Vec<u8>> {
    let mut rest = tiles;
    let mut held: [(Option<usize>, &[Planes]); 2] = [(None, &[]), (None, &[])];
    if let Some(threads) = std::env::var("CANVAS_THREADS").ok().and_then(|value| value.parse().ok()) {
        canvas.limit_threads(threads);
    }
    while let Some(bands) = canvas.next() {
        let grids = [Some(layout.colour), layout.alpha];
        for ((held, band), grid) in held.iter_mut().zip([bands.0, bands.1]).zip(grids) {
            let Some(grid) = grid else { continue };
            if held.0 != Some(band) {
                let (now, after) = rest.split_at_checked(grid.columns)?;
                if !now
                    .iter()
                    .all(|tile| tile.is_whole() && tile.width == grid.cell_width && tile.height == grid.cell_height)
                {
                    return None;
                }
                (*held, rest) = ((Some(band), now), after);
            }
        }
        if !canvas.draw(held[0].1, held[1].1, &mut || false) {
            return None;
        }
    }
    canvas.finish()
}

fn main() {
    let mut input = Vec::new();
    std::io::stdin().read_to_end(&mut input).expect("the answers of Swift");
    let mut bytes = Bytes(&input);
    let [mut checked, mut refused, mut unread, mut size, mut different] = [0_usize; 5];
    while !bytes.0.is_empty() {
        if bytes.number() == 0 {
            unread += 1;
            continue;
        }
        let [x, y, width, height] = [(); 4].map(|()| bytes.number());
        let colour = bytes.grid();
        let alpha = (bytes.number() != 0).then(|| bytes.grid());
        let layout = Layout { area: Area { x, y, width, height }, colour, alpha, orientation: bytes.number() };
        let space = match bytes.number() {
            0 => Space::Srgb,
            1 => Space::DisplayP3,
            _ => Space::Profile(bytes.blob()),
        };
        let (width, height, turned) = (bytes.number(), bytes.number(), bytes.number() != 0);
        let tiles: Vec<Planes> = (0..bytes.number()).map(|_| bytes.planes()).collect();
        let expected = (bytes.number() != 0).then(|| bytes.blob());
        let found =
            Canvas::new(layout, width, height, turned, space).and_then(|canvas| compose(canvas, layout, &tiles));
        checked += 1;
        refused += usize::from(expected.is_none() && found.is_none());
        size += expected.map_or(0, <[u8]>::len);
        different += usize::from(found.as_deref() != expected);
    }
    println!("{checked} {refused} {unread} {size} {different}");
}
