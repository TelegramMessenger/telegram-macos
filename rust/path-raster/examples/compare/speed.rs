use crate::cases::{Digest, Random, repository};
use path_raster::{Bend, Cap, CharacterMap, Contours, Coverage, Ink, Join, Lines, Outlines, Point, Rule, Stroke, uint};
use std::f64::consts::PI;
use std::fs;
use std::hint::black_box;
use std::time::Instant;

struct Font<'a> {
    outlines: Outlines<'a>,
    characters: CharacterMap<'a>,
    glyf: &'a [u8],
}

impl<'a> Font<'a> {
    fn new(file: &'a [u8]) -> Option<Self> {
        let table = |tag: &[u8]| {
            let entry = (0..uint(file, 4, 2)?).map(|index| 12 + index * 16).find(|at| &file[*at..at + 4] == tag)?;
            let start = uint(file, entry + 8, 4)?;
            file.get(start..start + uint(file, entry + 12, 4)?)
        };
        let (head, glyf, cmap) = (table(b"head")?, table(b"glyf")?, table(b"cmap")?);
        let start = (0..uint(cmap, 2, 2)?)
            .filter_map(|index| uint(cmap, 8 + index * 8, 4))
            .find(|at| uint(cmap, *at, 2) == Some(4))?;
        let outlines = Outlines {
            locations: table(b"loca")?,
            has_long_locations: uint(head, 50, 2)? != 0,
            glyphs: uint(table(b"maxp")?, 4, 2)?,
            units_per_em: uint(head, 18, 2)? as f64,
            size: Some(glyf.len()),
        };
        Some(Self { outlines, characters: CharacterMap::new(&cmap[start..]), glyf })
    }
}

fn flat(contours: &Contours, size: f64, x: f64, y: f64, lines: &mut Lines) {
    let place = |point: Point| [x + point[0] * size, y - point[1] * size];
    for contour in contours.iter() {
        let mut from = place(contour[0]);
        lines.start(from);
        for bend in contour[1..].as_chunks::<3>().0 {
            let end = place(bend[2]);
            lines.curve(&Bend::new(from, place(bend[0]), place(bend[1]), end, 0.04));
            from = end;
        }
        lines.close();
    }
}

struct Speed {
    pixels: Vec<u8>,
    width: usize,
    last: Instant,
    times: Vec<[f64; 4]>,
}

impl Speed {
    fn mark(&mut self, stage: usize) {
        let now = Instant::now();
        if let Some(times) = self.times.last_mut() {
            times[stage] += (now - self.last).as_secs_f64() * 1000.0;
        }
        self.last = now;
    }

    fn paint(&mut self, coverage: &mut Coverage<16>, color: [f32; 4]) {
        let ink = Ink::new(color);
        let mut rows = coverage.rows();
        while let Some(row) = rows.next_row() {
            ink.paint(&row, &mut self.pixels[row.row * self.width * 4..][..self.width * 4]);
        }
    }
}

fn quad(x: f64, y: f64, width: f64, slant: f64, height: f64) -> [Point; 4] {
    [[x, y], [x + width, y], [x + width + slant, y + height], [x + slant, y + height]]
}

fn hostile(name: &str, random: &mut Random, polygons: &mut Contours) -> bool {
    match name {
        "spikes" => polygons.push((0..10_000).map(|index| {
            let (angle, far) = (2.0 * PI * f64::from(index) / 10_000.0, if index % 2 == 0 { 1000.0 } else { 100.0 });
            [1024.0 + far * angle.cos(), 1024.0 + far * angle.sin()]
        })),
        "hatching" => {
            (0..1000).for_each(|index| polygons.push(quad(f64::from(index) * 3.0 - 1000.0, 0.0, 1.5, 1024.0, 2048.0)));
        }
        "scribble" => polygons.push((0..2000).map(|_| [random.unit() * 2048.0, random.unit() * 2048.0])),
        "band" => polygons.push((0..5000).map(|_| [random.unit() * 2048.0, 1000.0 + random.unit() * 4.0])),
        "stack" | "weave" => {
            let slant = if name == "stack" { 1.0 } else { 8.0 };
            for _ in 0..2000 {
                let x = 500.0 + random.unit() * 3.0;
                polygons.push(quad(x, 500.0, 1.0, random.unit() * slant, 64.0));
            }
        }
        "dust" => {
            for _ in 0..100_000 {
                let [x, y] = [random.unit() * 2048.0, random.unit() * 2048.0];
                polygons.push((0..3).map(|_| [x + random.unit(), y + random.unit()]));
            }
        }
        _ => return false,
    }
    true
}

pub fn run(name: &str, repeats: u64) -> Result<(), Box<dyn std::error::Error>> {
    let file = fs::read(repository("skins/OfficialSkins/Fonts/OpenSans-Regular.ttf"))?;
    let font = Font::new(&file).ok_or("font")?;
    let (width, height) = match name {
        "page" => (1240, 1754),
        "glyphs" => (1024, 1024),
        _ => (2048, 2048),
    };
    let mut speed = Speed { pixels: vec![0; width * height * 4], width, last: Instant::now(), times: Vec::new() };
    for _ in 0..repeats {
        black_box(&mut speed.pixels).fill(0);
        speed.times.push([0.0; 4]);
        speed.last = Instant::now();
        let (mut random, mut coverage) = (Random(7), Coverage::<16>::new(width, height));
        let (mut contours, mut lines, mut pieces) = (Contours::new(), Lines::new(), Contours::new());
        match name {
            _ if hostile(name, &mut random, &mut pieces) => {
                speed.mark(0);
                coverage.take(&pieces, if name == "scribble" { Rule::EvenOdd } else { Rule::NonZero });
                speed.mark(2);
                speed.paint(&mut coverage, [0.2, 0.4, 0.6, 1.0]);
                speed.mark(3);
            }
            "shape" | "tangle" => {
                let (least, most) = if name == "shape" { (0.97, 0.03) } else { (0.7, 0.3) };
                for ring in 0..3 {
                    let (count, size) = (1000, 1000.0 - f64::from(ring) * 250.0);
                    let places: Vec<Point> = (0..count * 3)
                        .map(|index| {
                            let angle = 2.0 * PI * index as f64 / (count * 3) as f64;
                            let far = size * (least + most * random.unit());
                            [1024.0 + far * angle.cos(), 1024.0 + far * angle.sin()]
                        })
                        .collect();
                    lines.start(places[0]);
                    for at in (0..count).map(|index| index * 3) {
                        let end = places[(at + 3) % places.len()];
                        lines.curve(&Bend::new(places[at], places[at + 1], places[at + 2], end, 0.04));
                    }
                }
                speed.mark(0);
                coverage.take(lines.contours(), Rule::EvenOdd);
                speed.mark(2);
                speed.paint(&mut coverage, [0.2, 0.4, 0.6, 1.0]);
                speed.mark(3);
            }
            "strokes" => {
                for _ in 0..400 {
                    let mut from = [random.unit() * 2048.0, random.unit() * 2048.0];
                    lines.clear();
                    pieces.clear();
                    lines.start(from);
                    for _ in 0..8 {
                        let mut near = |from: Point| {
                            let step = [random.unit() - 0.5, random.unit() - 0.5];
                            [from[0] + step[0] * 400.0, from[1] + step[1] * 400.0]
                        };
                        let first = near(from);
                        let second = near(first);
                        let end = near(second);
                        lines.curve(&Bend::new(from, first, second, end, 0.04));
                        from = end;
                    }
                    speed.mark(0);
                    let stroke = Stroke::new(0.7 + random.unit(), 10.0, Cap::Round, Join::Round, 0.04);
                    for line in lines.iter() {
                        stroke.outline(line, 1 << 20, &mut pieces);
                    }
                    speed.mark(1);
                    coverage.take(&pieces, Rule::NonZero);
                    speed.mark(2);
                    speed.paint(&mut coverage, [0.1, 0.2, 0.3, 0.9]);
                    speed.mark(3);
                }
            }
            _ => {
                let is_page = name == "page";
                for index in 0..if is_page { 4000 } else { 1000 } {
                    let code = 33 + random.below(90);
                    let size = if is_page { 15.0 } else { 10.0 + random.unit() * 14.0 };
                    let x = if is_page { 60.0 + f64::from(index % 100) * 11.2 } else { random.unit() * 1000.0 };
                    let y = if is_page { 80.0 + f64::from(index / 100) * 40.3 } else { 20.0 + random.unit() * 1000.0 };
                    let mut room = Outlines::MOST_STEPS;
                    contours.clear();
                    let glyph = font.characters.glyph(code).unwrap_or(0);
                    font.outlines.outline(glyph, &mut room, &mut contours, |start, size| {
                        font.glyf.get(start..font.glyf.len().min(start + size))
                    });
                    speed.mark(0);
                    if !is_page {
                        lines.clear();
                    }
                    flat(&contours, size, x, y, &mut lines);
                    speed.mark(1);
                    if !is_page {
                        coverage.take(lines.contours(), Rule::NonZero);
                        speed.mark(2);
                        speed.paint(&mut coverage, [0.0, 0.0, 0.0, 1.0]);
                        speed.mark(3);
                    }
                }
                if is_page {
                    coverage.take(lines.contours(), Rule::NonZero);
                    speed.mark(2);
                    speed.paint(&mut coverage, [0.0, 0.0, 0.0, 1.0]);
                    speed.mark(3);
                }
            }
        }
    }
    let mut digest = Digest::default();
    speed.pixels.iter().for_each(|value| digest.add(u64::from(*value)));
    let middle = |mut values: Vec<f64>| {
        values.sort_by(f64::total_cmp);
        values[values.len() / 2]
    };
    let sum = middle(speed.times.iter().map(|times| times.iter().sum()).collect());
    let stages =
        [0, 1, 2, 3].map(|stage| format!("{:.2}", middle(speed.times.iter().map(|times| times[stage]).collect())));
    let status = fs::read_to_string("/proc/self/status").unwrap_or_default();
    let peak = status.lines().find(|line| line.starts_with("VmHWM")).unwrap_or_default();
    println!("{name} {} sum {sum:.2} stages {} {peak}", digest.text(), stages.join(" "));
    Ok(())
}
