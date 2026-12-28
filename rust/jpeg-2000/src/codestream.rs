use crate::packets::Order;

pub(crate) const MOST_COMPONENTS: usize = 40;
const MOST_CHANGES: usize = 256;
const MOST_LEVELS: usize = 32;
const MOST_BANDS: usize = 3 * MOST_LEVELS + 1;
const LARGEST: u32 = 1 << 30;

#[derive(Clone, Copy)]
pub(crate) struct Input<'a>(pub &'a [u8]);

impl<'a> Input<'a> {
    pub fn take(&mut self, count: usize) -> Option<&'a [u8]> {
        self.0.split_off(..count)
    }
    pub fn array<const N: usize>(&mut self) -> Option<[u8; N]> {
        self.take(N)?.try_into().ok()
    }
    pub fn byte(&mut self) -> Option<u8> {
        self.take(1).map(|b| b[0])
    }
    pub fn word(&mut self) -> Option<u16> {
        self.array().map(u16::from_be_bytes)
    }
    pub fn long(&mut self) -> Option<u32> {
        self.array().map(u32::from_be_bytes)
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(crate) struct Area {
    pub left: u32,
    pub top: u32,
    pub right: u32,
    pub bottom: u32,
}

impl Area {
    pub fn width(&self) -> usize {
        self.right.saturating_sub(self.left) as usize
    }
    pub fn height(&self) -> usize {
        self.bottom.saturating_sub(self.top) as usize
    }
    pub fn count(&self) -> usize {
        self.width() * self.height()
    }
    pub fn map(&self, across: impl Fn(u32) -> u32, down: impl Fn(u32) -> u32) -> Self {
        Self { left: across(self.left), top: down(self.top), right: across(self.right), bottom: down(self.bottom) }
    }
    pub fn halved(&self, times: usize) -> Self {
        let half = |v: u32| ((u64::from(v) + (1 << times) - 1) >> times) as u32;
        self.map(half, half)
    }
    pub fn within(&self, other: Self) -> Self {
        Self {
            left: self.left.max(other.left),
            top: self.top.max(other.top),
            right: self.right.min(other.right),
            bottom: self.bottom.min(other.bottom),
        }
    }
}

#[derive(Clone, Copy)]
pub(crate) struct Component {
    pub depth: u32,
    pub across: u32,
    pub down: u32,
}

#[derive(Clone, Copy)]
pub(crate) struct Style {
    pub levels: usize,
    pub width: u32,
    pub height: u32,
    pub modes: u8,
    pub exact: bool,
    pub precincts: [u8; MOST_LEVELS + 1],
}

#[derive(Clone)]
pub(crate) struct Steps {
    kind: u8,
    pub guard: u32,
    sizes: Vec<u16>,
}

impl Steps {
    pub fn band(&self, index: usize) -> Option<(u32, u32)> {
        let size = *self.sizes.get(if self.kind == 1 { 0 } else { index })?;
        if self.kind == 0 {
            return Some((u32::from(size >> 3), 0));
        }
        let mut exponent = u32::from(size >> 11);
        if self.kind == 1 && index > 0 {
            exponent = exponent.checked_sub((index as u32 - 1) / 3)?;
        }
        Some((exponent, u32::from(size & 2047)))
    }
}

#[derive(Clone, Default)]
pub(crate) struct Part {
    pub style: Option<(u8, Style)>,
    pub steps: Option<(u8, Steps)>,
    pub shift: u32,
}

#[derive(Clone, Copy)]
pub(crate) struct Change {
    pub order: Order,
    pub layers: usize,
    pub levels: (usize, usize),
    pub components: (usize, usize),
}

#[derive(Clone, Default)]
pub(crate) struct Settings {
    pub order: Order,
    pub layers: usize,
    pub mixed: bool,
    pub parts: Vec<Part>,
    pub changes: Vec<Change>,
    own_changes: bool,
}

impl Settings {
    pub fn read(&mut self, marker: u8, body: &[u8], in_tile: bool) -> Option<()> {
        let rank = 1 + 2 * u8::from(in_tile);
        let mut input = Input(body);
        match marker {
            0x52 => {
                let flags = input.byte()?;
                self.order = Order::new(input.byte()?)?;
                self.layers = input.word()?.into();
                self.mixed = input.byte()? != 0;
                let style = style(&mut input, flags)?;
                self.each_part(|part| set(&mut part.style, rank, &style));
            }
            0x53 => {
                let index = input.byte()?;
                let flags = input.byte()?;
                let style = style(&mut input, flags)?;
                set(&mut self.parts.get_mut(usize::from(index))?.style, rank + 1, &style);
            }
            0x5c => {
                let steps = steps(&mut input)?;
                self.each_part(|part| set(&mut part.steps, rank, &steps));
            }
            0x5d => {
                let index = input.byte()?;
                let steps = steps(&mut input)?;
                set(&mut self.parts.get_mut(usize::from(index))?.steps, rank + 1, &steps);
            }
            0x5e => {
                let (index, kind, shift) = (input.byte()?, input.byte()?, input.byte()?);
                if kind != 0 {
                    return None;
                }
                self.parts.get_mut(usize::from(index))?.shift = shift.into();
            }
            0x5f => {
                if in_tile && !self.own_changes {
                    self.changes.clear();
                    self.own_changes = true;
                }
                while input.0.len() >= 7 {
                    if self.changes.len() == MOST_CHANGES {
                        return None;
                    }
                    let (level, component) = (input.byte()?, input.byte()?);
                    let layers = input.word()?;
                    let (last_level, last_component, order) = (input.byte()?, input.byte()?, input.byte()?);
                    let last_component = if last_component == 0 { 256 } else { usize::from(last_component) };
                    self.changes.push(Change {
                        order: Order::new(order)?,
                        layers: layers.into(),
                        levels: (level.into(), last_level.into()),
                        components: (component.into(), last_component.min(self.parts.len())),
                    });
                }
            }
            _ => {}
        }
        Some(())
    }

    fn each_part(&mut self, change: impl FnMut(&mut Part)) {
        self.parts.iter_mut().for_each(change);
    }
}

fn set<Value: Clone>(place: &mut Option<(u8, Value)>, rank: u8, value: &Value) {
    if place.as_ref().is_none_or(|(old, _)| *old <= rank) {
        *place = Some((rank, value.clone()));
    }
}

fn style(input: &mut Input<'_>, flags: u8) -> Option<Style> {
    let [levels, width, height, modes, filter] = input.array()?;
    let (levels, width, height) = (usize::from(levels), u32::from(width) + 2, u32::from(height) + 2);
    if levels > MOST_LEVELS || width > 10 || height > 10 || width + height > 12 || modes & 0xc0 != 0 || filter > 1 {
        return None;
    }
    let mut precincts = [0xff; MOST_LEVELS + 1];
    if flags & 1 != 0 {
        precincts[..=levels].copy_from_slice(input.take(levels + 1)?);
        if precincts[1..=levels].iter().any(|size| size & 15 == 0 || size >> 4 == 0) {
            return None;
        }
    }
    Some(Style { levels, width, height, modes, exact: filter == 1, precincts })
}

fn steps(input: &mut Input<'_>) -> Option<Steps> {
    let first = input.byte()?;
    let kind = first & 31;
    let sizes = match kind {
        0 => input.0.iter().take(MOST_BANDS).map(|&b| b.into()).collect(),
        1 | 2 => input.0.as_chunks().0.iter().take(MOST_BANDS).map(|&b| u16::from_be_bytes(b)).collect(),
        _ => return None,
    };
    Some(Steps { kind, guard: u32::from(first >> 5), sizes })
}

#[derive(Default)]
pub(crate) struct Tile<'a> {
    pub parts: Vec<&'a [u8]>,
    pub headers: Vec<((usize, u8), &'a [u8])>,
    pub packed: Vec<u8>,
    pub markers: Vec<(u8, &'a [u8])>,
}

pub(crate) struct Codestream<'a> {
    pub area: Area,
    pub components: Vec<Component>,
    pub settings: Settings,
    pub tiles: Vec<Tile<'a>>,
    tile: Area,
    wide: usize,
}

impl<'a> Codestream<'a> {
    pub fn read(bytes: &'a [u8]) -> Option<Self> {
        let mut input = Input(bytes);
        if input.word()? != 0xff4f || input.word()? != 0xff51 {
            return None;
        }
        let mut stream = Self::sizes(segment(&mut input)?)?;
        let mut packed = Vec::new();
        loop {
            let marker = input.word()?;
            if marker == 0xff90 {
                break;
            }
            if marker >> 8 != 0xff {
                return None;
            }
            if (0xff30..=0xff3f).contains(&marker) {
                continue;
            }
            let body = segment(&mut input)?;
            match marker as u8 {
                0x60 => packed.push((*body.first()?, &body[1..])),
                marker => stream.settings.read(marker, body, false)?,
            }
        }
        if stream.settings.parts.iter().any(|part| part.style.is_none() || part.steps.is_none()) {
            return None;
        }
        packed.sort_by_key(|&(index, _)| index);
        let packed: Vec<_> = packed.into_iter().flat_map(|(_, body)| body).copied().collect();
        let mut packed = Input(&packed);
        let mut at = bytes.len() - input.0.len() - 2;
        while let Some(next) = stream.tile_part(bytes, at, &mut packed) {
            at = next;
        }
        stream.tiles.iter().any(|tile| !tile.parts.is_empty()).then_some(stream)
    }

    fn sizes(body: &[u8]) -> Option<Self> {
        let mut input = Input(body);
        input.word()?;
        let mut long = || input.long();
        let (right, bottom, left, top) = (long()?, long()?, long()?, long()?);
        let (wide, high, across, down) = (long()?, long()?, long()?, long()?);
        let area = Area { left, top, right, bottom };
        let count = usize::from(input.word()?);
        if left >= right
            || top >= bottom
            || right.max(bottom) > LARGEST
            || across > left
            || down > top
            || across.checked_add(wide)? <= left
            || down.checked_add(high)? <= top
            || !(1..=MOST_COMPONENTS).contains(&count)
        {
            return None;
        }
        let components = (input.take(count * 3)?.as_chunks::<3>().0.iter())
            .map(|&[depth, across, down]| {
                let component =
                    Component { depth: u32::from(depth & 127) + 1, across: across.into(), down: down.into() };
                (component.depth <= 24 && across > 0 && down > 0).then_some(component)
            })
            .collect::<Option<Vec<_>>>()?;
        let tiles_wide = (right - across).div_ceil(wide) as usize;
        let tiles_high = (bottom - down).div_ceil(high) as usize;
        let tiles = tiles_wide.checked_mul(tiles_high).filter(|&n| n <= 0xffff)?;
        Some(Self {
            area,
            settings: Settings { parts: vec![Part::default(); count], ..Settings::default() },
            components,
            tiles: (0..tiles).map(|_| Tile::default()).collect(),
            tile: Area { left: across, top: down, right: wide, bottom: high },
            wide: tiles_wide,
        })
    }

    fn tile_part(&mut self, bytes: &'a [u8], at: usize, packed: &mut Input<'_>) -> Option<usize> {
        let mut input = Input(bytes.get(at..)?);
        if input.word()? != 0xff90 {
            return None;
        }
        let mut header = Input(segment(&mut input)?);
        let index = usize::from(header.word()?);
        let size = header.long()? as usize;
        let end = if size == 0 { bytes.len() } else { at.checked_add(size.max(14))?.min(bytes.len()) };
        let mut input = Input(bytes.get(bytes.len() - input.0.len()..end)?);
        let tile = self.tiles.get_mut(index)?;
        loop {
            match input.word()? {
                0xff93 => break,
                marker if marker >> 8 == 0xff => {
                    let body = segment(&mut input)?;
                    match marker as u8 {
                        0x61 => tile.headers.push(((tile.parts.len(), *body.first()?), &body[1..])),
                        marker @ (0x52 | 0x53 | 0x5c..=0x5f) => tile.markers.push((marker, body)),
                        _ => {}
                    }
                }
                _ => return None,
            }
        }
        if let Some(size) = packed.long() {
            let size = (size as usize).min(packed.0.len());
            tile.packed.extend_from_slice(packed.take(size)?);
        }
        tile.parts.push(input.0);
        Some(end)
    }

    pub fn tile_area(&self, index: usize) -> Area {
        let edge = |start: u32, size: u32, place: usize, most: u32| {
            (u64::from(start) + u64::from(size) * place as u64).min(most.into()) as u32
        };
        let (x, y) = (index % self.wide, index / self.wide);
        let Area { left, top, right: wide, bottom: high } = self.tile;
        Area {
            left: edge(left, wide, x, u32::MAX).max(self.area.left),
            top: edge(top, high, y, u32::MAX).max(self.area.top),
            right: edge(left, wide, x + 1, self.area.right),
            bottom: edge(top, high, y + 1, self.area.bottom),
        }
    }

    pub fn component_area(&self, index: usize, area: Area, halvings: usize) -> Area {
        let Component { across, down, .. } = self.components[index];
        area.map(|x| x.div_ceil(across), |y| y.div_ceil(down)).halved(halvings)
    }

    pub fn size(&self, halvings: usize) -> (usize, usize) {
        let areas = (0..self.components.len()).map(|i| self.component_area(i, self.area, halvings));
        areas.fold((0, 0), |(wide, high), area| (wide.max(area.width()), high.max(area.height())))
    }

    pub fn most_halvings(&self) -> usize {
        let parts = self.settings.parts.iter().filter_map(|part| part.style.as_ref());
        parts.map(|(_, style)| style.levels).min().unwrap_or(0)
    }
}

fn segment<'a>(input: &mut Input<'a>) -> Option<&'a [u8]> {
    let size = usize::from(input.word()?).checked_sub(2)?;
    input.take(size)
}
