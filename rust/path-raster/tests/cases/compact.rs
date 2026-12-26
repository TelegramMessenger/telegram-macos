use super::letters::Tables;
use super::{Digest, Random, longs, words};
use path_raster::{STANDARD_NAMES, cff, uint};
use std::collections::BTreeMap;
use std::ops::Range;

const FAMILIES: [&str; 2] = [
    "packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf",
    "Resources/fonts/SFCompactRounded-Semibold.otf",
];

type Index = Option<(Vec<Range<usize>>, usize)>;

pub fn answer(seed: u64) -> String {
    let (mut random, mut digest) = (Random(seed), Digest::default());
    if seed < 256 {
        let mut bytes = Tables::read(FAMILIES[seed as usize % 2]).table(b"CFF ").to_vec();
        if seed >= 2 {
            random.damage(&mut bytes, 4000);
        }
        font(&bytes, &mut digest);
        if seed < 2 {
            STANDARD_NAMES.iter().flat_map(|name| name.bytes()).for_each(|byte| digest.add(u64::from(byte)));
        }
        return digest.text();
    }
    let mut bytes = Vec::new();
    let is_index = random.below(2) == 0;
    let (count, size) = (random.below(6), 1 + random.below(if is_index { 4 } else { 5 }));
    if is_index {
        bytes = words([count]);
        bytes.push(size as u8);
        let mut place = 1;
        for _ in 0..=count {
            bytes.extend(&longs([place])[4 - size..]);
            place += random.below(12);
        }
    }
    for _ in 0..random.below(60) {
        let byte = if random.below(3) == 0 { random.below(32) as u8 } else { random.byte() };
        bytes.push(byte);
    }
    if random.below(3) == 0 {
        random.damage(&mut bytes, usize::MAX);
    }
    let limit = random.below(8);
    let items = cff::index(&bytes, 0, |count| count <= limit, |item| (item.len() != limit).then_some(item));
    add_index(&items, &mut digest);
    for skips_unknown in [false, true] {
        let first = random.below(4);
        let last = first + random.below(60);
        let missing = skips_unknown.then_some(0);
        let entries = cff::dictionary(&bytes, first..last, skips_unknown, limit + 1, |key, at| {
            cff::integer(&bytes, key, at, missing)
        });
        add_entries(entries.as_ref(), &mut digest);
    }
    let start = random.below(4);
    cff::charset(&bytes, start, random.below(400)).iter().for_each(|id| digest.add(u64::from(*id)));
    for first in 0..=255 {
        let mut at = random.below(70);
        let value = cff::integer(&bytes, first, &mut at, (first % 2 != 0).then_some(-7));
        digest.add(value.map_or(0x7FFF_FFFF_FFFF, |value| i64::from(value) as u64));
        digest.add(at as u64);
    }
    let stack: Vec<f64> = (0..random.below(14)).map(|_| random.below(2000) as f64 - 1000.0).collect();
    for command in [5, 6, 7] {
        cff::lines(command, &stack, |step| step.iter().for_each(|value| digest.add_double(*value)));
    }
    for command in [30, 31] {
        cff::alternating_curves(command, &stack, |steps| steps.iter().for_each(|value| digest.add_double(*value)));
    }
    digest.add(cff::bias(random.below(40000)) as u64);
    digest.text()
}

fn add_index(index: &Index, digest: &mut Digest) {
    let Some((items, end)) = index else { return digest.add(u64::MAX) };
    digest.add(items.len() as u64);
    for item in items {
        digest.add(item.start as u64);
        digest.add(item.end as u64);
    }
    digest.add(*end as u64);
}

fn add_entries(entries: Option<&BTreeMap<usize, Vec<i32>>>, digest: &mut Digest) {
    let Some(entries) = entries else { return digest.add(u64::MAX) };
    for (key, values) in entries {
        digest.add(*key as u64);
        digest.add(values.len() as u64);
        values.iter().for_each(|value| digest.add(i64::from(*value) as u64));
    }
}

fn font(bytes: &[u8], digest: &mut Digest) {
    let index = |start: usize| -> Index { cff::index(bytes, start, |_| true, Some) };
    let dictionary = |range: Range<usize>| {
        cff::dictionary(bytes, range, false, usize::MAX, |key, at| {
            if key != 30 {
                return cff::integer(bytes, key, at, None);
            }
            while let Some(byte) = bytes.get(*at) {
                *at += 1;
                if byte & 15 == 15 {
                    break;
                }
            }
            Some(0)
        })
    };
    let (mut start, mut tops) = (uint(bytes, 2, 1).unwrap_or(0), Vec::new());
    for part in 0..4 {
        let index = index(start);
        add_index(&index, digest);
        let Some((items, end)) = index else { return };
        if part == 1 {
            tops = items;
        }
        start = end;
    }
    for top in tops {
        let Some(entries) = dictionary(top) else { return digest.add(u64::MAX) };
        add_entries(Some(&entries), digest);
        let place = |key: usize| entries.get(&key).and_then(|values| usize::try_from(*values.first()?).ok());
        let mut glyphs = 0;
        if let Some(place) = place(17) {
            let index = index(place);
            add_index(&index, digest);
            glyphs = index.map_or(0, |(items, _)| items.len());
        }
        if let Some(place) = place(15) {
            cff::charset(bytes, place, glyphs).iter().for_each(|id| digest.add(u64::from(*id)));
        }
        if let Some([size, start]) = entries.get(&18).map(Vec::as_slice)
            && let (Ok(size), Ok(start)) = (usize::try_from(*size), usize::try_from(*start))
        {
            add_entries(dictionary(start..start + size).as_ref(), digest);
        }
    }
}
