use crate::{Color, Size, Turn};

const GRID: usize = 12;
const ONE: i32 = 1 << 14;
const SMALLEST: usize = 16;

pub struct Picture<'a> {
    pub size: Size,
    pub rgba: &'a [u8],
}

pub struct Decoration<'a> {
    pub watermark: Picture<'a>,
    pub planes: Picture<'a>,
    pub frames: usize,
}

pub struct Circle {
    side: usize,
    channels: [Channel; 3],
    size: Size,
    scales: [Scale; 2],
    turn: Turn,
    frame: usize,
}

impl Circle {
    pub fn new(side: usize, color: Color, decoration: Option<Decoration>) -> Option<Self> {
        let size = Size { width: side, height: side };
        size.bytes().filter(|_| side >= SMALLEST && side.is_multiple_of(2))?;
        let marks = decoration.and_then(|Decoration { watermark, planes, frames }| {
            let edge = side / 8 * 2;
            Some([watermark.mark(edge, side - edge, 1)?, planes.mark(side * 17 / 200 * 2, 0, frames)?])
        });
        let channels = std::array::from_fn(|index| {
            let step = if index == 0 { 1 } else { 2 };
            let side = side / step;
            let (weights, neutral) = color.channel(index);
            let covers = Cover::all(side);
            let blur = Scale::whole(Size { width: side, height: side }, GRID, GRID);
            let layers = marks.iter().flatten().map(|mark| mark.layer(&covers, side, step, weights)).collect();
            Channel { side, neutral, covers, blur, layers }
        });
        Some(Self { side, channels, size, scales: Scale::middle(size, side), turn: Turn::None, frame: 0 })
    }

    pub fn aim(&mut self, size: Size, turn: Turn, frame: usize) -> Option<()> {
        size.bytes().filter(|_| size.width.min(size.height) >= SMALLEST)?;
        if self.size != size {
            self.scales = Scale::middle(size, self.side);
        }
        (self.size, self.turn, self.frame) = (size, turn, frame);
        Some(())
    }

    pub fn draw(&self, planes: &[u8], picture: &mut [u8]) -> Option<()> {
        if planes.len() != self.size.bytes()? || picture.len() != self.side * self.side / 2 * 3 {
            return None;
        }
        let (y, uv) = planes.split_at(self.size.width * self.size.height);
        let (u, v) = uv.split_at(uv.len() / 2);
        let [whole, half] = &self.scales;
        let mut rest = picture;
        for ((channel, plane), scale) in self.channels.iter().zip([y, u, v]).zip([whole, half, half]) {
            let (out, next) = rest.split_at_mut(channel.side * channel.side);
            scale.write(plane, out, Path::mirrored(channel.side, self.turn));
            channel.surround(out, self.frame);
            rest = next;
        }
        Some(())
    }
}

struct Channel {
    side: usize,
    neutral: i32,
    covers: Vec<Cover>,
    blur: Scale,
    layers: Vec<Layer>,
}

impl Channel {
    fn surround(&self, plane: &mut [u8], frame: usize) {
        let mut blur = [0; GRID * GRID];
        self.blur.write(plane, &mut blur, Path { corner: 0, row: GRID as isize, column: 1 });
        let soft = |cover: &Cover| {
            let first = usize::from(cover.top_left).min(GRID * GRID - GRID - 2);
            let [s0, s1, s2, s3] = cover.shares;
            let sum = i32::from(blur[first]) * i32::from(s0)
                + i32::from(blur[first + 1]) * i32::from(s1)
                + i32::from(blur[first + GRID]) * i32::from(s2)
                + i32::from(blur[first + GRID + 1]) * i32::from(s3);
            (sum - self.neutral * 4096) / 4
        };
        if self.layers.is_empty() {
            for cover in &self.covers {
                let value = soft(cover);
                let place = cover.place as usize;
                let outside = i32::from(cover.outside);
                let mixed = if outside == 256 {
                    value / 256 * 256
                } else {
                    let inside = (i32::from(plane[place]) - self.neutral) * 4096;
                    inside / 256 * (256 - outside) + value / 256 * outside
                };
                plane[place] = (((mixed + 2048) >> 12) + self.neutral).clamp(0, 255) as u8;
            }
            return;
        }
        let mut values: Vec<i32> = self.covers.iter().map(soft).collect();
        for layer in &self.layers {
            let tints = &layer.tints[frame % layer.frames * (layer.tints.len() / layer.frames)..];
            for &(cover, pixel) in &layer.overlays {
                let [value, alpha] = tints[pixel];
                values[cover] = value * 4096 + values[cover] / 255 * (255 - alpha);
            }
        }
        for (cover, value) in self.covers.iter().zip(values) {
            let place = cover.place as usize;
            let outside = i32::from(cover.outside);
            let inside = (i32::from(plane[place]) - self.neutral) * 4096;
            let mixed = inside / 256 * (256 - outside) + value / 256 * outside;
            plane[place] = (((mixed + 2048) >> 12) + self.neutral).clamp(0, 255) as u8;
        }
    }
}

struct Cover {
    place: u32,
    shares: [u16; 4],
    outside: u16,
    top_left: u8,
}

impl Cover {
    fn all(side: usize) -> Vec<Self> {
        let center = |index: usize| ((index as f64 + 0.5) / side as f64 * 2.0 - 1.0) * 0.996;
        let spot = |index: usize| {
            let place = ((index as f64 + 0.5) * GRID as f64 / side as f64 - 0.5).clamp(0.0, (GRID - 1) as f64);
            let first = (place as usize).min(GRID - 2);
            (first, place - first as f64)
        };
        let mut covers = Vec::new();
        for row in 0..side {
            let (top, low) = spot(row);
            let low = (low * 4096.0).round() as i32;
            for column in 0..side {
                let outside = outside(center(column), center(row));
                if outside == 0 {
                    continue;
                }
                let (left, right) = spot(column);
                let first = top * GRID + left;
                let [upper, lower] = [4096 - low, low].map(|share| {
                    let right = (f64::from(share) * right).round() as i32;
                    [share - right, right]
                });
                covers.push(Self {
                    place: (row * side + column) as u32,
                    outside: (outside * 64) as u16,
                    top_left: first as u8,
                    shares: [upper[0] as u16, upper[1] as u16, lower[0] as u16, lower[1] as u16],
                });
            }
        }
        covers
    }
}

fn outside(x: f64, y: f64) -> i32 {
    match x * x + y * y {
        distance if distance < 0.98 => 0,
        distance if distance > 1.02 => 4,
        _ => {
            let corners = [(-0.005, -0.005), (-0.005, 0.005), (0.005, -0.005), (0.005, 0.005)];
            corners.into_iter().map(|(right, down)| i32::from((x + right).hypot(y + down) >= 1.0)).sum()
        }
    }
}

struct Layer {
    tints: Vec<[i32; 2]>,
    overlays: Vec<(usize, usize)>,
    frames: usize,
}

struct Mark {
    pixels: Vec<[u8; 4]>,
    edge: usize,
    left: usize,
    frames: usize,
}

impl Picture<'_> {
    fn mark(&self, edge: usize, left: usize, frames: usize) -> Option<Mark> {
        let (source, []) = self.rgba.as_chunks::<4>() else {
            return None;
        };
        if source.is_empty() || self.size.width.checked_mul(self.size.height)? != source.len() {
            return None;
        }
        if !(1..=self.size.height).contains(&frames) {
            return None;
        }
        let scale = Scale::whole(self.size, edge, edge * frames);
        let mut pixels = vec![[0; 4]; edge * edge * frames];
        for part in 0..4 {
            let plane: Vec<u8> = source.iter().map(|pixel| pixel[part]).collect();
            let path = Path { corner: part as isize, row: edge as isize * 4, column: 4 };
            scale.write(&plane, pixels.as_flattened_mut(), path);
        }
        Some(Mark { pixels, edge, left, frames })
    }
}

impl Mark {
    fn layer(&self, covers: &[Cover], side: usize, step: usize, weights: [f64; 3]) -> Layer {
        let (edge, left) = (self.edge / step, self.left / step);
        let top = side - edge;
        let overlay = |(index, cover): (usize, &Cover)| {
            let place = cover.place as usize;
            let (x, y) = (place % side, place / side);
            ((left..left + edge).contains(&x) && y >= top).then(|| (index, (y - top) * edge + x - left))
        };
        let tint = |(rows, column): (&[[u8; 4]], usize)| {
            let mut sums = [0.0; 2];
            for pixel in rows.chunks_exact(self.edge).flat_map(|row| &row[column * step..][..step]) {
                let [red, green, blue, alpha] = pixel.map(f64::from);
                sums[0] += red * weights[0] + green * weights[1] + blue * weights[2];
                sums[1] += alpha;
            }
            sums.map(|sum| (sum / (step * step) as f64).round() as i32)
        };
        let rows = self.pixels.chunks_exact(self.edge * step);
        let places = rows.flat_map(|rows| (0..edge).map(move |column| (rows, column)));
        Layer {
            tints: places.map(tint).collect(),
            overlays: covers.iter().enumerate().filter_map(overlay).collect(),
            frames: self.frames,
        }
    }
}

struct Path {
    corner: isize,
    row: isize,
    column: isize,
}

impl Path {
    fn mirrored(side: usize, turn: Turn) -> Self {
        let side = side as isize;
        let (corner, row, column) = match turn {
            Turn::None => (side - 1, side, -1),
            Turn::Quarter => (0, 1, side),
            Turn::Half => ((side - 1) * side, -side, 1),
            Turn::ThreeQuarters => (side * side - 1, -1, -side),
        };
        Self { corner, row, column }
    }
}

struct Scale {
    stride: usize,
    down: Axis,
    across: Axis,
}

impl Scale {
    fn whole(size: Size, columns: usize, rows: usize) -> Self {
        let axis = |length: usize, count| Axis::new(0.0, length as f64, length, count);
        Self { stride: size.width, down: axis(size.height, rows), across: axis(size.width, columns) }
    }

    fn middle(size: Size, side: usize) -> [Self; 2] {
        let edge = size.width.min(size.height) as f64;
        [1, 2].map(|step| {
            let part = step as f64;
            let axis = |length: usize| {
                Axis::new((length as f64 - edge) / 2.0 / part, edge / part, length.div_ceil(step), side / step)
            };
            Self { stride: size.width.div_ceil(step), down: axis(size.height), across: axis(size.width) }
        })
    }

    fn write(&self, plane: &[u8], out: &mut [u8], path: Path) {
        let (Some(&left), Some(&right)) = (self.across.starts.first(), self.across.starts.last()) else {
            return;
        };
        let used = right + self.across.taps - left;
        let across_groups = self.across.taps.div_ceil(4);
        let mut sums = if self.down.taps > 4 { vec![0; used] } else { Vec::new() };
        let mut line = vec![0u16; used + 3];
        let mut active = [(0usize, 0u32); 4];
        for (row, (first, weights)) in self.down.rows().enumerate() {
            if self.down.taps <= 4 {
                let mut count = 0;
                for (tap, &weight) in weights.as_flattened().iter().enumerate() {
                    if weight != 0 {
                        active[count] = ((first + tap) * self.stride + left, u32::from(weight));
                        count += 1;
                    }
                }
                let out_line = &mut line[..used];
                match count {
                    1 => {
                        let (o0, w0) = active[0];
                        let r0 = &plane[o0..o0 + used];
                        let (oc, orest) = out_line.as_chunks_mut::<8>();
                        let (c0, rest0) = r0.as_chunks::<8>();
                        for (to, a) in oc.iter_mut().zip(c0) {
                            for i in 0..8 {
                                to[i] = ((32 + u32::from(a[i]) * w0) >> 6) as u16;
                            }
                        }
                        for (to, &v0) in orest.iter_mut().zip(rest0) {
                            *to = ((32 + u32::from(v0) * w0) >> 6) as u16;
                        }
                    }
                    2 => {
                        let (o0, w0) = active[0];
                        let (o1, w1) = active[1];
                        let r0 = &plane[o0..o0 + used];
                        let r1 = &plane[o1..o1 + used];
                        let (oc, orest) = out_line.as_chunks_mut::<8>();
                        let (c0, rest0) = r0.as_chunks::<8>();
                        let (c1, rest1) = r1.as_chunks::<8>();
                        for ((to, a), b) in oc.iter_mut().zip(c0).zip(c1) {
                            for i in 0..8 {
                                to[i] = ((32 + u32::from(a[i]) * w0 + u32::from(b[i]) * w1) >> 6) as u16;
                            }
                        }
                        for ((to, &v0), &v1) in orest.iter_mut().zip(rest0).zip(rest1) {
                            *to = ((32 + u32::from(v0) * w0 + u32::from(v1) * w1) >> 6) as u16;
                        }
                    }
                    3 => {
                        let (o0, w0) = active[0];
                        let (o1, w1) = active[1];
                        let (o2, w2) = active[2];
                        let r0 = &plane[o0..o0 + used];
                        let r1 = &plane[o1..o1 + used];
                        let r2 = &plane[o2..o2 + used];
                        let (oc, orest) = out_line.as_chunks_mut::<8>();
                        let (c0, rest0) = r0.as_chunks::<8>();
                        let (c1, rest1) = r1.as_chunks::<8>();
                        let (c2, rest2) = r2.as_chunks::<8>();
                        for (((to, a), b), c) in oc.iter_mut().zip(c0).zip(c1).zip(c2) {
                            for i in 0..8 {
                                to[i] = ((32
                                    + u32::from(a[i]) * w0
                                    + u32::from(b[i]) * w1
                                    + u32::from(c[i]) * w2)
                                    >> 6) as u16;
                            }
                        }
                        for (((to, &v0), &v1), &v2) in orest.iter_mut().zip(rest0).zip(rest1).zip(rest2) {
                            *to = ((32 + u32::from(v0) * w0 + u32::from(v1) * w1 + u32::from(v2) * w2) >> 6) as u16;
                        }
                    }
                    4 => {
                        let (o0, w0) = active[0];
                        let (o1, w1) = active[1];
                        let (o2, w2) = active[2];
                        let (o3, w3) = active[3];
                        let r0 = &plane[o0..o0 + used];
                        let r1 = &plane[o1..o1 + used];
                        let r2 = &plane[o2..o2 + used];
                        let r3 = &plane[o3..o3 + used];
                        let (oc, orest) = out_line.as_chunks_mut::<8>();
                        let (c0, rest0) = r0.as_chunks::<8>();
                        let (c1, rest1) = r1.as_chunks::<8>();
                        let (c2, rest2) = r2.as_chunks::<8>();
                        let (c3, rest3) = r3.as_chunks::<8>();
                        for ((((to, a), b), c), d) in oc.iter_mut().zip(c0).zip(c1).zip(c2).zip(c3) {
                            for i in 0..8 {
                                to[i] = ((32
                                    + u32::from(a[i]) * w0
                                    + u32::from(b[i]) * w1
                                    + u32::from(c[i]) * w2
                                    + u32::from(d[i]) * w3)
                                    >> 6) as u16;
                            }
                        }
                        for ((((to, &v0), &v1), &v2), &v3) in orest.iter_mut().zip(rest0).zip(rest1).zip(rest2).zip(rest3) {
                            *to = ((32
                                + u32::from(v0) * w0
                                + u32::from(v1) * w1
                                + u32::from(v2) * w2
                                + u32::from(v3) * w3)
                                >> 6) as u16;
                        }
                    }
                    _ => out_line.fill(0),
                }
            } else {
                sums.fill(32);
                for (tap, &weight) in weights.as_flattened().iter().enumerate() {
                    if weight != 0 {
                        add(&plane[(first + tap) * self.stride + left..][..used], weight, &mut sums);
                    }
                }
                for (to, sum) in line.iter_mut().zip(&sums) {
                    *to = (sum >> 6) as u16;
                }
            }
            let mut place = path.corner + row as isize * path.row;
            if across_groups == 1 {
                for (&start, &[w0, w1, w2, w3]) in self.across.starts.iter().zip(&self.across.weights) {
                    let values = &line[start - left..][..4];
                    let sum = ((1i32 << 29) + (1i32 << 21))
                        + (i32::from(values[0].wrapping_sub(32768) as i16) * i32::from(w0 as i16)
                            + i32::from(values[1].wrapping_sub(32768) as i16) * i32::from(w1 as i16))
                        + (i32::from(values[2].wrapping_sub(32768) as i16) * i32::from(w2 as i16)
                            + i32::from(values[3].wrapping_sub(32768) as i16) * i32::from(w3 as i16));
                    out[place as usize] = (sum as u32 >> 22) as u8;
                    place += path.column;
                }
            } else {
                for (&start, weights) in
                    self.across.starts.iter().zip(self.across.weights.chunks_exact(across_groups))
                {
                    out[place as usize] = blend(&line[start - left..], weights);
                    place += path.column;
                }
            }
        }
    }
}

fn add(source: &[u8], weight: u16, sums: &mut [u32]) {
    for (sum, &value) in sums.iter_mut().zip(source) {
        *sum += u32::from(value) * u32::from(weight);
    }
}

fn blend(line: &[u16], weights: &[[u16; 4]]) -> u8 {
    let mut sum = (1i32 << 29) + (1i32 << 21);
    for (values, weights) in line.as_chunks::<4>().0.iter().zip(weights) {
        sum += (i32::from(values[0].wrapping_sub(32768) as i16) * i32::from(weights[0] as i16)
            + i32::from(values[1].wrapping_sub(32768) as i16) * i32::from(weights[1] as i16))
            + (i32::from(values[2].wrapping_sub(32768) as i16) * i32::from(weights[2] as i16)
                + i32::from(values[3].wrapping_sub(32768) as i16) * i32::from(weights[3] as i16));
    }
    (sum as u32 >> 22) as u8
}

struct Axis {
    taps: usize,
    starts: Vec<usize>,
    weights: Vec<[u16; 4]>,
}

impl Axis {
    fn new(offset: f64, length: f64, limit: usize, count: usize) -> Self {
        let ratio = length / count as f64;
        let shrinks = ratio >= 1.0;
        let taps = limit.min(if shrinks { ratio.ceil() as usize + 1 } else { 2 });
        let groups = taps.div_ceil(4);
        let mut starts = Vec::with_capacity(count);
        let mut weights = vec![[0; 4]; count * groups];
        for (index, weights) in weights.chunks_exact_mut(groups).enumerate() {
            let low = offset + index as f64 * ratio;
            let high = low + ratio;
            let center = (low + high) / 2.0 - 0.5;
            let first = if shrinks { low } else { center }.floor() as isize;
            let start = first.clamp(0, (limit - taps) as isize) as usize;
            let share = |place: usize| {
                let left = place as f64;
                let share = if shrinks { high.min(left + 1.0) - low.max(left) } else { 1.0 - (left - center).abs() };
                share.max(0.0)
            };
            let mut shares: Vec<f64> = (start..start + taps).map(share).collect();
            if shares.iter().sum::<f64>() <= 0.0 {
                shares[if center < start as f64 { 0 } else { taps - 1 }] = 1.0;
            }
            let scale = f64::from(ONE) / shares.iter().sum::<f64>();
            let mut row: Vec<i32> = shares.iter().map(|share| (share * scale).round() as i32).collect();
            let largest = (1..taps).fold(0, |best, tap| if row[tap] > row[best] { tap } else { best });
            row[largest] += ONE - row.iter().sum::<i32>();
            for (to, weight) in weights.as_flattened_mut().iter_mut().zip(row) {
                *to = weight as u16;
            }
            starts.push(start);
        }
        Self { taps, starts, weights }
    }

    fn rows(&self) -> impl Iterator<Item = (usize, &[[u16; 4]])> {
        self.starts.iter().copied().zip(self.weights.chunks_exact(self.taps.div_ceil(4)))
    }
}
