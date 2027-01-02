use std::ops::Range;

use crate::{
    Limits,
    codestream::{Area, Change},
};

const MOST_PASSES: u32 = 120;
const MOST_PLANES: usize = 100;
const GRID_SIZE: usize = 480;
const BLOCK_SIZE: usize = 256;
const PIECE_SIZE: usize = 32;
const ROW_SIZE: usize = 16;

#[derive(Clone, Copy, Default, PartialEq, Eq)]
pub(crate) enum Order {
    #[default]
    Layers,
    Levels,
    LevelPlaces,
    Places,
    Components,
}

impl Order {
    pub fn new(value: u8) -> Option<Self> {
        [Self::Layers, Self::Levels, Self::LevelPlaces, Self::Places, Self::Components].get(usize::from(value)).copied()
    }
}

pub(crate) struct Piece {
    pub at: usize,
    pub size: u32,
    pub passes: u8,
    pub first: bool,
}

pub(crate) struct Block {
    pub area: Area,
    pub empty: u8,
    passes: u8,
    length: u8,
    pub pieces: Vec<Piece>,
}

pub(crate) struct Grid {
    wide: usize,
    included: Tree,
    empty: Tree,
    pub blocks: Vec<Block>,
}

impl Grid {
    fn new(area: Area, block: (u32, u32)) -> Self {
        let places = places(area, block);
        let (wide, high) = (places.width(), places.height());
        let blocks = (places.top..places.bottom).flat_map(|y| (places.left..places.right).map(move |x| (x, y)));
        let blocks = blocks.map(|corner| Block {
            area: square(corner, block).within(area),
            empty: 0,
            passes: 0,
            length: 3,
            pieces: Vec::new(),
        });
        Self { wide, included: Tree::new(wide, high), empty: Tree::new(wide, high), blocks: blocks.collect() }
    }
}

fn places(area: Area, (across, down): (u32, u32)) -> Area {
    if area.count() == 0 {
        return Area::default();
    }
    Area {
        left: area.left >> across,
        top: area.top >> down,
        right: area.right.div_ceil(1 << across),
        bottom: area.bottom.div_ceil(1 << down),
    }
}

fn square((x, y): (u32, u32), (across, down): (u32, u32)) -> Area {
    Area { left: x << across, top: y << down, right: (x + 1) << across, bottom: (y + 1) << down }
}

#[derive(Default)]
pub(crate) struct Precinct {
    done: usize,
    pub grids: Vec<Grid>,
}

pub(crate) struct Band {
    pub area: Area,
    pub planes: u32,
    pub step: f32,
}

pub(crate) struct Level {
    pub area: Area,
    pub bands: Vec<Band>,
    pub precinct: (u32, u32),
    pub block: (u32, u32),
    pub scale: (u64, u64),
    pub wide: usize,
    pub precincts: Vec<Precinct>,
}

impl Level {
    fn corner(&self, index: usize) -> (u32, u32) {
        let (across, down) = self.precinct;
        let (x, y) = ((index % self.wide) as u32, (index / self.wide) as u32);
        ((self.area.left >> across) + x, (self.area.top >> down) + y)
    }

    fn place(&self, index: usize, tile: Area) -> (u64, u64) {
        let (x, y) = self.corner(index);
        let place =
            |n: u32, exponent: u32, scale: u64, least: u32| ((u64::from(n) << exponent) * scale).max(least.into());
        (place(y, self.precinct.1, self.scale.1, tile.top), place(x, self.precinct.0, self.scale.0, tile.left))
    }

    fn areas(&self, index: usize) -> impl Iterator<Item = Area> {
        let halved = u32::from(self.bands.len() > 1);
        let whole = square(self.corner(index), (self.precinct.0 - halved, self.precinct.1 - halved));
        self.bands.iter().map(move |band| whole.within(band.area))
    }
}

struct Tree {
    levels: Vec<(usize, usize)>,
    nodes: Vec<(u8, bool)>,
}

impl Tree {
    fn new(mut wide: usize, mut high: usize) -> Self {
        let mut levels = Vec::new();
        let mut count = 0;
        while wide * high > 0 {
            levels.push((count, wide));
            count += wide * high;
            if wide * high == 1 {
                break;
            }
            (wide, high) = (wide.div_ceil(2), high.div_ceil(2));
        }
        Self { levels, nodes: vec![(0, false); count] }
    }

    fn reach(&mut self, x: usize, y: usize, limit: usize, bits: &mut Bits<'_>) -> Option<Option<u8>> {
        let mut low = 0;
        let mut found = false;
        for (depth, &(start, wide)) in self.levels.iter().enumerate().rev() {
            let node = &mut self.nodes[start + (y >> depth) * wide + (x >> depth)];
            low = node.0.max(low);
            found = node.1;
            while !found && usize::from(low) < limit {
                if bits.bit()? == 1 {
                    found = true;
                } else {
                    low = low.checked_add(1)?;
                }
            }
            *node = (low, found);
        }
        Some((found && usize::from(low) < limit).then_some(low))
    }
}

struct Bits<'a> {
    bytes: &'a [u8],
    at: usize,
    last: u8,
    left: u32,
}

impl<'a> Bits<'a> {
    fn new(bytes: &'a [u8], at: usize) -> Self {
        Self { bytes, at, last: 0, left: 0 }
    }

    #[inline(always)]
    fn bit(&mut self) -> Option<u32> {
        if self.left == 0 {
            self.left = if self.last == 0xff { 7 } else { 8 };
            self.last = *self.bytes.get(self.at)?;
            self.at += 1;
        }
        self.left -= 1;
        Some(u32::from(self.last >> self.left & 1))
    }

    #[inline(always)]
    fn number(&mut self, mut size: u32) -> Option<u32> {
        let mut sum = 0u32;
        while size > 0 {
            if self.left == 0 {
                self.left = if self.last == 0xff { 7 } else { 8 };
                self.last = *self.bytes.get(self.at)?;
                self.at += 1;
            }
            let take = size.min(self.left);
            self.left -= take;
            let mask = (1u32 << take) - 1;
            sum = (sum << take) | (u32::from(self.last >> self.left) & mask);
            size -= take;
        }
        Some(sum)
    }

    fn passes(&mut self) -> Option<u32> {
        for (size, base) in [(1, 1), (1, 2), (2, 3), (5, 6)] {
            let value = self.number(size)?;
            if value != (1 << size) - 1 {
                return Some(base + value);
            }
        }
        Some(37 + self.number(7)?)
    }

    fn end(self) -> usize {
        let end = self.at + usize::from(self.last == 0xff);
        end + if self.bytes.get(end..).is_some_and(|b| b.starts_with(&[0xff, 0x92])) { 2 } else { 0 }
    }
}

fn room(modes: u8, passes: u32) -> (u32, bool) {
    if modes & 4 != 0 {
        return (1, true);
    }
    if modes & 1 == 0 {
        return (MOST_PASSES, passes == 0);
    }
    match passes {
        0..10 => (10 - passes, passes == 0),
        _ => match (passes - 10) % 3 {
            0 => (2, true),
            1 => (1, false),
            _ => (1, true),
        },
    }
}

pub(crate) struct Packets<'a, L> {
    pub data: &'a [u8],
    pub packed: Option<&'a [u8]>,
    pub tile: Area,
    pub limits: &'a mut L,
    pub held: usize,
    at: usize,
    head: usize,
    pub stopped: bool,
    added: Vec<(usize, usize, Piece)>,
}

impl<'a, L: Limits> Packets<'a, L> {
    pub fn new(data: &'a [u8], packed: Option<&'a [u8]>, tile: Area, held: usize, limits: &'a mut L) -> Self {
        Self { data, packed, tile, limits, held, at: 0, head: 0, stopped: false, added: Vec::new() }
    }

    pub fn read(&mut self, planes: &mut [Vec<Level>], modes: &[u8], kept: &[usize], change: Change) -> Option<()> {
        let Change { order, layers, levels, components } = change;
        let most = planes.iter().map(Vec::len).max()?;
        let levels = levels.0..levels.1.min(most);
        let components = components.0..components.1.min(planes.len());
        let mut row = |packets: &mut Self, component: usize, level: usize, layer: usize| {
            let Some(place) = planes[component].get_mut(level) else { return packets.spend(1) };
            packets.spend(place.precincts.len() + 1)?;
            (0..place.precincts.len())
                .try_for_each(|index| packets.packet(place, index, layer, modes[component], level < kept[component]))
        };
        match order {
            Order::Layers => {
                for layer in 0..layers {
                    for level in levels.clone() {
                        components.clone().try_for_each(|component| row(self, component, level, layer))?;
                    }
                }
            }
            Order::Levels => {
                for level in levels {
                    for layer in 0..layers {
                        components.clone().try_for_each(|component| row(self, component, level, layer))?;
                    }
                }
            }
            _ => {
                let chosen = planes.iter().take(components.end).skip(components.start);
                let chosen = chosen.flat_map(|place| place.iter().take(levels.end).skip(levels.start));
                self.spend(1 + chosen.map(|level| level.precincts.len() * 16).sum::<usize>())?;
                for (_, component, level, index) in route(planes, order, levels, components, self.tile) {
                    let place = &mut planes[component][level];
                    for layer in 0..layers {
                        self.spend(1)?;
                        self.packet(place, index, layer, modes[component], level < kept[component])?;
                    }
                }
            }
        }
        Some(())
    }

    fn spend(&mut self, work: usize) -> Option<()> {
        self.stopped |= !self.limits.spend(work);
        (!self.stopped).then_some(())
    }

    fn packet(&mut self, level: &mut Level, index: usize, layer: usize, modes: u8, kept: bool) -> Option<()> {
        if level.precincts[index].done > layer {
            return Some(());
        }
        level.precincts[index].done = layer + 1;
        if self.data.get(self.at..)?.starts_with(&[0xff, 0x91]) {
            self.at += 6;
        }
        let mut bits = match self.packed {
            Some(packed) => Bits::new(packed, self.head),
            None => Bits::new(self.data, self.at),
        };
        self.added.clear();
        let size = if bits.bit()? == 1 { self.header(level, index, layer, modes, &mut bits)? } else { 0 };
        *(if self.packed.is_some() { &mut self.head } else { &mut self.at }) = bits.end();
        if kept {
            self.hold(self.added.len() * PIECE_SIZE)?;
            let data_len = self.data.len();
            let grids = &mut level.precincts[index].grids;
            for (grid, block, mut piece) in self.added.drain(..) {
                piece.at = piece.at.saturating_add(self.at).min(data_len);
                piece.size = piece.size.min((data_len - piece.at) as u32);
                grids[grid].blocks[block].pieces.push(piece);
            }
        }
        self.at = self.at.checked_add(size)?;
        self.packed.map_or(self.at < self.data.len(), |packed| self.head < packed.len()).then_some(())
    }

    fn hold(&mut self, bytes: usize) -> Option<()> {
        self.held += bytes;
        self.stopped |= !self.limits.hold(self.held);
        (!self.stopped).then_some(())
    }

    fn header(
        &mut self,
        level: &mut Level,
        index: usize,
        layer: usize,
        modes: u8,
        bits: &mut Bits<'_>,
    ) -> Option<usize> {
        if level.precincts[index].grids.is_empty() {
            let sizes = level.areas(index).map(|area| {
                let places = places(area, level.block);
                GRID_SIZE + places.count() * BLOCK_SIZE + places.width() * area.height() * ROW_SIZE
            });
            let size = sizes.sum();
            self.spend(size / 8)?;
            self.hold(size)?;
            level.precincts[index].grids = level.areas(index).map(|area| Grid::new(area, level.block)).collect();
        }
        let mut body = 0usize;
        for (at, grid) in level.precincts[index].grids.iter_mut().enumerate() {
            self.spend(grid.blocks.len())?;
            let wide = grid.wide;
            let (mut x, mut y) = (0, 0);
            for (place, block) in grid.blocks.iter_mut().enumerate() {
                let (bx, by) = (x, y);
                x += 1;
                if x == wide {
                    x = 0;
                    y += 1;
                }
                if block.passes > 0 {
                    if bits.bit()? == 0 {
                        continue;
                    }
                } else {
                    if grid.included.reach(bx, by, layer + 1, bits)?.is_none() {
                        continue;
                    }
                    block.empty = grid.empty.reach(bx, by, MOST_PLANES, bits)??;
                }
                let mut passes = bits.passes()?;
                if passes + u32::from(block.passes) > MOST_PASSES {
                    return None;
                }
                while bits.bit()? == 1 {
                    block.length += 1;
                    if block.length > 32 {
                        return None;
                    }
                }
                while passes > 0 {
                    let (room, first) = room(modes, block.passes.into());
                    let count = passes.min(room);
                    let size = bits.number((u32::from(block.length) + count.ilog2()).min(32))?;
                    self.added.push((at, place, Piece { at: body, size, passes: count as u8, first }));
                    body = body.checked_add(size as usize)?;
                    block.passes += count as u8;
                    passes -= count;
                }
            }
        }
        Some(body)
    }
}

type Place = ([u64; 4], usize, usize, usize);

fn route(
    planes: &[Vec<Level>],
    order: Order,
    levels: Range<usize>,
    components: Range<usize>,
    tile: Area,
) -> Vec<Place> {
    let mut places = Vec::new();
    for component in components {
        for index in levels.clone() {
            let Some(level) = planes[component].get(index) else { continue };
            let (c, r) = (component as u64, index as u64);
            places.extend((0..level.precincts.len()).map(|precinct| {
                let (y, x) = level.place(precinct, tile);
                let key = match order {
                    Order::LevelPlaces => [r, y, x, c],
                    Order::Components => [c, y, x, r],
                    _ => [y, x, c, r],
                };
                (key, component, index, precinct)
            }));
        }
    }
    places.sort_unstable();
    places
}
