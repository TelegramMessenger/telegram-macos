use std::borrow::Cow;

use crate::{
    Limits,
    block::Job,
    codestream::{Area, Change, Codestream, Component, Part, Steps, Style},
    packets::{Band, Level, Packets, Precinct},
    threads::{each, most_threads},
    wavelet::{Bands, LOW, Wave},
};

const MOST_PRECINCTS: usize = 1 << 20;
const PRECINCT_SIZE: usize = 96;
const LEVEL_WORK: usize = 64;
const GROUP: usize = 96;
const PART: usize = 64;

pub struct Plane {
    pub(crate) area: Area,
    pub samples: Vec<u16>,
}

impl Plane {
    pub fn width(&self) -> usize {
        self.area.width()
    }
    pub fn height(&self) -> usize {
        self.area.height()
    }
}

enum Values {
    Whole(Vec<i32>),
    Real(Vec<f32>),
}

pub(crate) fn threads(samples: usize, each: usize) -> usize {
    (samples / each).clamp(1, most_threads())
}

pub(crate) fn planes(stream: &Codestream<'_>, halvings: usize, limits: &mut impl Limits) -> Option<Vec<Plane>> {
    let areas: Vec<_> = (0..stream.components.len()).map(|i| stream.component_area(i, stream.area, halvings)).collect();
    let held = areas.iter().map(Area::count).sum::<usize>().checked_mul(2)?;
    if !limits.hold(held) || !limits.spend(held) {
        return None;
    }
    let mut planes: Vec<_> = areas.into_iter().map(|area| Plane { area, samples: vec![0; area.count()] }).collect();
    for index in 0..stream.tiles.len() {
        if !limits.spend(1) || tile(stream, index, halvings, held, &mut planes, limits).is_err() {
            return None;
        }
    }
    Some(planes)
}

struct Stopped;

fn tile(
    stream: &Codestream<'_>,
    index: usize,
    halvings: usize,
    held: usize,
    planes: &mut [Plane],
    limits: &mut impl Limits,
) -> Result<(), Stopped> {
    let tile = &stream.tiles[index];
    let area = stream.tile_area(index);
    if tile.parts.is_empty() || area.count() == 0 {
        return Ok(());
    }
    if !limits.spend(stream.settings.changes.len()) {
        return Err(Stopped);
    }
    let mut settings = stream.settings.clone();
    if tile.markers.iter().any(|&(marker, body)| settings.read(marker, body, true).is_none()) {
        return Ok(());
    }
    let mut styles = Vec::new();
    let mut levels = Vec::new();
    let mut left = MOST_PRECINCTS;
    for (index, part) in settings.parts.iter().enumerate() {
        let Part { style: Some((_, style)), steps: Some((_, steps)), shift } = part else { return Ok(()) };
        if !limits.spend((style.levels + 1) * LEVEL_WORK) {
            return Err(Stopped);
        }
        let place = stream.component_area(index, area, 0);
        let Some(built) = build(&stream.components[index], place, style, steps, &mut left) else { return Ok(()) };
        if style.levels < halvings {
            return Ok(());
        }
        levels.push(built);
        styles.push((*style, *shift));
    }
    let data = match &tile.parts[..] {
        [part] => Cow::Borrowed(*part),
        parts => Cow::Owned(parts.concat()),
    };
    let mut headers = tile.headers.clone();
    headers.sort_by_key(|&(index, _)| index);
    let headers: Vec<_> = headers.into_iter().flat_map(|(_, body)| body).copied().collect();
    let packed = [headers.as_slice(), &tile.packed].into_iter().find(|bytes| !bytes.is_empty());
    let modes: Vec<_> = styles.iter().map(|(style, _)| style.modes).collect();
    let kept: Vec<_> = styles.iter().map(|(style, _)| style.levels + 1 - halvings).collect();
    let mut packets = Packets::new(&data, packed, area, held + (MOST_PRECINCTS - left) * PRECINCT_SIZE, limits);
    let whole =
        Change { order: settings.order, layers: settings.layers, levels: (0, usize::MAX), components: (0, usize::MAX) };
    let changes = if settings.changes.is_empty() { &[whole][..] } else { &settings.changes };
    for &change in changes {
        let change = Change { layers: change.layers.min(settings.layers), ..change };
        if packets.read(&mut levels, &modes, &kept, change).is_none() {
            break;
        }
    }
    if packets.stopped {
        return Err(Stopped);
    }
    let mut used = packets.held;
    let mut values = Vec::new();
    for ((levels, &(style, shift)), &kept) in levels.iter_mut().zip(&styles).zip(&kept) {
        levels.truncate(kept);
        let count = levels[kept - 1].area.count();
        if !limits.hold(used + count * 12) {
            return Err(Stopped);
        }
        used += count * 4;
        values.push(if style.exact {
            Values::Whole(component(&data, levels, style.modes, shift, limits).ok_or(Stopped)?)
        } else {
            weigh(levels);
            Values::Real(component(&data, levels, style.modes, shift, limits).ok_or(Stopped)?)
        });
    }
    let areas: Vec<_> = levels.iter().map(|levels| levels[levels.len() - 1].area).collect();
    let samples: usize = areas.iter().map(Area::count).sum();
    if !limits.spend(samples) {
        return Err(Stopped);
    }
    let threads = threads(samples, 1 << 16);
    let mixed = settings.mixed && areas.len() > 2 && areas[0] == areas[1] && areas[1] == areas[2];
    let alone = match &values[..] {
        [Values::Whole(a), Values::Whole(b), Values::Whole(c), ..] if mixed => {
            store(planes, [0, 1, 2], &areas, [a, b, c], &stream.components, threads, Wave::mix);
            3
        }
        [Values::Real(a), Values::Real(b), Values::Real(c), ..] if mixed => {
            store(planes, [0, 1, 2], &areas, [a, b, c], &stream.components, threads, Wave::mix);
            3
        }
        _ => 0,
    };
    for (index, values) in values.iter().enumerate().skip(alone) {
        match values {
            Values::Whole(a) => store(planes, [index], &areas, [a], &stream.components, threads, |v| v),
            Values::Real(a) => store(planes, [index], &areas, [a], &stream.components, threads, |v| v),
        }
    }
    Ok(())
}

fn build(component: &Component, area: Area, style: &Style, steps: &Steps, left: &mut usize) -> Option<Vec<Level>> {
    (0..=style.levels)
        .map(|index| {
            let below = style.levels - index;
            let place = area.halved(below);
            let precinct = (u32::from(style.precincts[index] & 15), u32::from(style.precincts[index] >> 4));
            let halved = u32::from(index > 0);
            let count = |low: u32, high: u32, exponent: u32| {
                if place.count() == 0 { 0 } else { high.div_ceil(1 << exponent) - (low >> exponent) }
            };
            let wide = count(place.left, place.right, precinct.0) as usize;
            let high = count(place.top, place.bottom, precinct.1) as usize;
            *left = left.checked_sub(wide.checked_mul(high)?)?;
            let kinds: &[(u32, u32, i32)] = if index == 0 { &[(0, 0, 0)] } else { &[(1, 0, 1), (0, 1, 1), (1, 1, 2)] };
            let bands = kinds.iter().enumerate().map(|(kind, &(across, down, gain))| {
                let (exponent, part) = steps.band(if index == 0 { 0 } else { index * 3 - 2 + kind })?;
                let depth = below as u32 + halved;
                let edge = |value: u32, shifted: u32| {
                    let skipped = u64::from(shifted) << depth >> 1;
                    ((u64::from(value) + (1 << depth) - 1 - skipped) >> depth) as u32
                };
                let size = 2f32.powi(component.depth as i32 + gain - exponent as i32 - 1);
                Some(Band {
                    area: area.map(|x| edge(x, across), |y| edge(y, down)),
                    planes: (steps.guard + exponent).saturating_sub(1),
                    step: size * (1. + part as f32 / 2048.),
                })
            });
            Some(Level {
                area: place,
                bands: bands.collect::<Option<_>>()?,
                block: (style.width.min(precinct.0 - halved), style.height.min(precinct.1 - halved)),
                scale: (u64::from(component.across) << below, u64::from(component.down) << below),
                wide,
                precinct,
                precincts: (0..wide * high).map(|_| Precinct::default()).collect(),
            })
        })
        .collect()
}

fn weigh(levels: &mut [Level]) {
    let mut outer = 1.;
    for level in levels.iter_mut().rev() {
        let weight = |size: usize| if size == 1 { (1., 1.) } else { (LOW, 1. / LOW) };
        let (across, down) = (weight(level.area.width()), weight(level.area.height()));
        if let [first, second, third] = &mut level.bands[..] {
            first.step = (f64::from(first.step) * outer * across.1 * down.0) as f32;
            second.step = (f64::from(second.step) * outer * across.0 * down.1) as f32;
            third.step = (f64::from(third.step) * outer * across.1 * down.1) as f32;
            outer *= across.0 * down.0;
        } else {
            level.bands[0].step = (f64::from(level.bands[0].step) * outer) as f32;
        }
    }
}

fn component<T: Wave>(
    data: &[u8],
    levels: &[Level],
    modes: u8,
    shift: u32,
    limits: &mut impl Limits,
) -> Option<Vec<T>> {
    let mut bands: Vec<Vec<T>> =
        (levels.iter().flat_map(|level| &level.bands)).map(|band| vec![T::default(); band.area.count()]).collect();
    let mut buffers = bands.iter_mut();
    let mut jobs = Vec::new();
    for level in levels {
        for (kind, band) in level.bands.iter().enumerate() {
            let mut blocks: Vec<_> = (level.precincts.iter())
                .filter_map(|precinct| precinct.grids.get(kind))
                .flat_map(|grid| &grid.blocks)
                .filter(|block| !block.pieces.is_empty())
                .collect();
            blocks.sort_unstable_by_key(|block| (block.area.top, block.area.left));
            let mut rest = &mut buffers.next()?[..];
            let mut top = band.area.top;
            let width = band.area.width();
            for blocks in blocks.chunk_by(|a, b| a.area.top == b.area.top) {
                let area = blocks[0].area;
                rest.split_off_mut(..(area.top - top) as usize * width)?;
                let lines = rest.split_off_mut(..area.height() * width)?;
                top = area.bottom;
                let first = jobs.len();
                jobs.extend(blocks.iter().map(|block| Job {
                    data,
                    block,
                    rows: Vec::with_capacity(area.height()),
                    kind: if level.bands.len() == 1 { 0 } else { [1, 0, 2][kind] },
                    planes: band.planes,
                    shift,
                    step: band.step,
                    modes,
                }));
                for mut line in lines.chunks_exact_mut(width) {
                    let mut left = band.area.left;
                    for job in &mut jobs[first..] {
                        let area = job.block.area;
                        line.split_off_mut(..(area.left - left) as usize)?;
                        job.rows.push(line.split_off_mut(..area.width())?);
                        left = area.right;
                    }
                }
            }
        }
    }
    let samples: usize = jobs.iter().map(|job| job.block.area.count()).sum();
    let count = threads(samples, 1 << 13);
    let mut jobs = jobs.into_iter();
    loop {
        let group: Vec<_> = jobs.by_ref().take(GROUP * count).collect();
        if group.is_empty() {
            break;
        }
        if !limits.spend(group.iter().map(Job::cost).sum()) {
            return None;
        }
        let helpers = group.len().min(count.saturating_sub(1));
        if helpers == 0 {
            let mut field = crate::block::Field::new();
            let mut joined = Vec::new();
            for job in group {
                job.run(&mut field, &mut joined);
            }
        } else {
            let items = std::sync::Mutex::new(group.into_iter());
            let run = || {
                let mut field = crate::block::Field::new();
                let mut joined = Vec::new();
                while let Some(job) = items.lock().ok().and_then(|mut iter| iter.next()) {
                    job.run(&mut field, &mut joined);
                }
            };
            std::thread::scope(|scope| {
                let _ = (0..helpers).try_for_each(|_| std::thread::Builder::new().spawn_scoped(scope, run).map(drop));
                run();
            });
        }
    }
    let mut bands = bands.into_iter();
    let mut low = bands.next()?;
    for level in &levels[1..] {
        let others = [bands.next()?, bands.next()?, bands.next()?];
        let count = level.area.count();
        if !limits.spend(count) {
            return None;
        }
        let bands = Bands { area: level.area, low: &low, others: others.each_ref().map(|band| &band[..]) };
        low = bands.join(threads(count, 1 << 16));
    }
    Some(low)
}

fn store<T: Wave, const N: usize>(
    planes: &mut [Plane],
    indices: [usize; N],
    areas: &[Area],
    values: [&Vec<T>; N],
    components: &[Component],
    threads: usize,
    mix: impl Fn([T; N]) -> [T; N] + Sync,
) {
    let area = areas[indices[0]];
    if area.count() == 0 {
        return;
    }
    let most = indices.map(|index| (1i32 << components[index].depth) - 1);
    let extra = indices.map(|index| components[index].depth.saturating_sub(16));
    let Ok(planes) = planes.get_disjoint_mut(indices) else { return };
    let mut rows = planes.map(|plane| {
        let width = plane.area.width();
        let first = (area.top - plane.area.top) as usize * width + (area.left - plane.area.left) as usize;
        plane.samples.get_mut(first..).unwrap_or_default().chunks_mut(width)
    });
    let width = area.width();
    let lines: Vec<_> = (0..area.height())
        .filter_map(|y| {
            let rows = rows.each_mut().map(|rows| rows.next().and_then(|row| row.get_mut(..width)));
            rows.iter().all(Option::is_some).then(|| (y * width, rows.map(Option::unwrap_or_default)))
        })
        .collect();
    each(
        lines.into_iter(),
        threads,
        || {},
        |(start, mut rows)| {
            for first in (0..width).step_by(PART) {
                let size = PART.min(width - first);
                let mut parts = values.map(|values| {
                    let mut part = [T::default(); PART];
                    part[..size].copy_from_slice(&values[start + first..][..size]);
                    part
                });
                for x in 0..PART {
                    let mixed = mix(parts.each_ref().map(|part| part[x]));
                    parts.iter_mut().zip(mixed).for_each(|(part, value)| part[x] = value);
                }
                for (channel, (row, part)) in rows.iter_mut().zip(&parts).enumerate() {
                    let (offset, most, extra) = ((most[channel] >> 1) + 1, most[channel], extra[channel]);
                    let row = &mut row[first..][..size];
                    row.iter_mut().zip(part).for_each(|(output, value)| *output = value.whole(offset, most, extra));
                }
            }
        },
    );
}
