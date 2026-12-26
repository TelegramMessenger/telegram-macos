use super::{Digest, Random, longs, repository, words};
use path_raster::{CharacterMap, Contours, Outlines, uint};
use std::fs;

const FAMILIES: [&str; 4] = ["Italic", "Regular", "SemiBold", "SemiBoldItalic"];

pub struct Tables(Vec<u8>);

impl Tables {
    pub fn read(path: &str) -> Self {
        let path = repository(path);
        Self(fs::read(&path).unwrap_or_else(|error| panic!("{}: {error}", path.display())))
    }

    pub fn table(&self, tag: &[u8]) -> &[u8] {
        let number = |at: usize, size: usize| uint(&self.0, at, size).expect("a whole font");
        let entry = (0..number(4, 2)).map(|index| 12 + index * 16).find(|entry| self.0[*entry..].starts_with(tag));
        let entry = entry.expect("a font with this table");
        &self.0[number(entry + 8, 4)..][..number(entry + 12, 4)]
    }
}

fn add(outlines: &Outlines, glyf: &[u8], glyph: usize, room: &mut i64, digest: &mut Digest) {
    let mut contours = Contours::new();
    let read = |start: usize, size: usize| glyf.get(start..glyf.len().min(start + size));
    let is_whole = outlines.outline(glyph, room, &mut contours, read);
    digest.add(u64::from(is_whole));
    digest.add(*room as u64);
    digest.add_contours(&contours);
}

pub fn real(index: u64) -> String {
    let (family, group) = (index as usize / 48, index as usize % 48);
    let tables = Tables::read(&format!("skins/OfficialSkins/Fonts/OpenSans-{}.ttf", FAMILIES[family]));
    let (head, glyf, cmap) = (tables.table(b"head"), tables.table(b"glyf"), tables.table(b"cmap"));
    let mut digest = Digest::default();
    if group < 40 {
        let outlines = Outlines {
            locations: tables.table(b"loca"),
            has_long_locations: uint(head, 50, 2) != Some(0),
            glyphs: uint(tables.table(b"maxp"), 4, 2).unwrap_or_default(),
            units_per_em: uint(head, 18, 2).unwrap_or_default() as f64,
            size: Some(glyf.len()),
        };
        for glyph in group * 32..group * 32 + 32 {
            add(&outlines, glyf, glyph, &mut Outlines::MOST_STEPS.clone(), &mut digest);
        }
    } else {
        for table in 0..uint(cmap, 2, 2).unwrap_or_default() {
            let map = CharacterMap::new(&cmap[uint(cmap, 8 + table * 8, 4).unwrap_or_default()..]);
            digest.add(map.segments() as u64);
            for code in 0..0x2000 {
                digest.add_int(map.glyph((group - 40) * 0x2000 + code));
            }
        }
    }
    digest.text()
}

pub fn damaged(seed: u64) -> String {
    let (mut random, mut digest) = (Random(seed), Digest::default());
    let (mut glyf, mut places) = (Vec::new(), vec![0]);
    let (count, is_long) = (1 + random.below(6), random.below(2) == 0);
    for _ in 0..count {
        match random.below(6) {
            0 => {}
            1..4 => simple(&mut random, &mut glyf),
            _ => composite(&mut random, count, &mut glyf),
        }
        if glyf.len() % 2 != 0 {
            glyf.push(0);
        }
        places.push(glyf.len());
    }
    let mut locations = if is_long { longs(places) } else { words(places.iter().map(|place| place / 2)) };
    if random.below(2) == 0 {
        random.damage(&mut glyf, usize::MAX);
    }
    if random.below(6) == 0 {
        random.damage(&mut locations, usize::MAX);
    }
    let size = (random.below(2) == 0).then_some(glyf.len());
    let units_per_em = [1000.0, 2048.0, 0.0, 1.0][random.below(24).min(3)];
    let steps = if random.below(8) == 0 { random.below(200) as i64 } else { Outlines::MOST_STEPS };
    let outlines = Outlines { locations: &locations, has_long_locations: is_long, glyphs: count, units_per_em, size };
    for glyph in 0..count + 2 {
        add(&outlines, &glyf, glyph, &mut steps.clone(), &mut digest);
    }
    let characters = characters(&mut random);
    let map = CharacterMap::new(&characters);
    digest.add(map.segments() as u64);
    for code in (0..600).chain([0xFFFF, 0x10000, 0x10FFFF]) {
        digest.add_int(map.glyph(code));
    }
    digest.text()
}

fn simple(random: &mut Random, file: &mut Vec<u8>) {
    let (mut ends, mut points) = (Vec::new(), 0);
    for _ in 0..random.below(5) {
        let most = if random.below(20) == 0 { 300 } else { 7 };
        points += 1 + random.below(most);
        ends.push(points - 1);
    }
    let hints = random.below(3);
    file.extend(words([ends.len(), 0, 0, 0, 0]));
    file.extend(words(ends));
    file.extend(words([hints]));
    file.resize(file.len() + hints, 0);
    let mut flags = Vec::new();
    while flags.len() < points {
        let flag = random.below(64) as u8;
        file.push(flag);
        let times = if flag & 8 == 0 { 0 } else { random.below(4) };
        if flag & 8 != 0 {
            file.push(times as u8);
        }
        flags.resize(flags.len() + times + 1, flag);
    }
    for axis in 0..2 {
        for flag in &flags[..points] {
            if flag & (2 << axis) != 0 {
                file.push(random.byte());
            } else if flag & (16 << axis) == 0 {
                file.extend(words([random.below(0x10000)]));
            }
        }
    }
}

fn composite(random: &mut Random, glyphs: usize, file: &mut Vec<u8>) {
    file.extend(words([0x8000 + random.below(0x8000), 0, 0, 0, 0]));
    let parts = 1 + random.below(3);
    for part in 1..=parts {
        let flags = random.below(256) & 0xCB | if part < parts { 0x20 } else { 0 };
        let glyph = random.below(glyphs + 1);
        file.extend(words([flags, glyph]));
        for _ in 0..if flags & 1 != 0 { 4 } else { 2 } {
            file.push(random.byte());
        }
        let factors = match flags {
            _ if flags & 8 != 0 => 1,
            _ if flags & 0x40 != 0 => 2,
            _ if flags & 0x80 != 0 => 4,
            _ => 0,
        };
        for _ in 0..factors {
            file.extend(words([random.below(0x10000)]));
        }
    }
}

fn characters(random: &mut Random) -> Vec<u8> {
    let format = [4, 4, 4, 6, 12, 0, 2][random.below(7)];
    let mut file = words([format, 0, 0]);
    match format {
        4 => {
            let segments = 1 + random.below(5);
            let (mut end, mut lists) = (0, [const { Vec::new() }; 4]);
            for _ in 0..segments {
                end += random.below(200);
                lists[0].push(end);
                lists[1].push(end.saturating_sub(random.below(100)));
                lists[2].push(random.below(0x10000));
                let place = random.below(40) * 2;
                lists[3].push([0, 0xFFFF, place][random.below(3)]);
            }
            let odd = usize::from(random.below(8) == 0);
            file.extend(words([segments * 2 + odd, 0, 0, 0]));
            let [ends, starts, deltas, offsets] = lists;
            file.extend(words(ends.into_iter().chain([0]).chain(starts).chain(deltas).chain(offsets)));
            for _ in 0..40 {
                file.extend(words([random.below(300)]));
            }
        }
        6 => {
            let (first, count) = (random.below(300), random.below(40));
            file.extend(words([first, count]));
            for _ in 0..count {
                file.extend(words([random.below(300)]));
            }
        }
        12 => {
            let (groups, mut last) = (random.below(6), 0);
            file = words([12, 0]);
            file.extend(longs([0, 0, groups]));
            for _ in 0..groups {
                let first = last + random.below(60);
                last = first + random.below(60);
                file.extend(longs([first, last, random.below(300)]));
            }
        }
        0 => {
            for _ in 0..256 {
                file.push(random.byte());
            }
        }
        _ => file.extend(words([0])),
    }
    if random.below(3) == 0 {
        random.damage(&mut file, usize::MAX);
    }
    file
}
