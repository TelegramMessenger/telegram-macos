use super::Source;
use crate::{
    Dict, File,
    budget::{Budget, Hold, nearest},
    color::Color,
    function::bits,
    matrix::Matrix,
};
use path_raster::Point;

const MOST_TRIANGLES: usize = 1 << 19;
const PARTS: usize = 10;
const SIDE: usize = PARTS + 1;

#[derive(Clone, Copy, Default)]
pub(super) struct Corner {
    point: Point,
    color: Color,
}

#[cfg(test)]
impl Corner {
    pub(super) fn new(point: Point, color: Color) -> Self {
        Self { point, color }
    }
}

pub(super) struct Patch {
    grid: [[Point; 4]; 4],
    colors: [Color; 4],
}

pub(super) enum Mesh {
    Free(Vec<[Corner; 3]>),
    Lattice { corners: Vec<Corner>, columns: usize },
    Patches(Vec<Patch>),
}

struct Reader<'b, 'a> {
    data: &'b [u8],
    at: usize,
    flag: usize,
    coordinate: usize,
    component: usize,
    count: usize,
    decode: &'b [f64],
    source: &'b Source<'a>,
}

impl Reader<'_, '_> {
    fn mark(&mut self) -> usize {
        let kind = bits(self.data, self.at, self.flag) as usize & 3;
        self.at += self.flag;
        kind
    }

    fn number(&mut self, width: usize, index: usize) -> f64 {
        let value = bits(self.data, self.at, width);
        self.at += width;
        let first = self.decode[index * 2];
        first + f64::from(value) / ((1u64 << width) - 1) as f64 * (self.decode[index * 2 + 1] - first)
    }

    fn point(&mut self) -> Point {
        [self.number(self.coordinate, 0), self.number(self.coordinate, 1)]
    }

    fn color(&mut self, budget: &mut Budget<'_>) -> Color {
        if self.source.function.is_some() {
            let share = f64::from(bits(self.data, self.at, self.component)) / ((1u64 << self.component) - 1) as f64;
            self.at += self.component;
            return [share as f32, 0., 0., 0.];
        }
        let mut values = [0.; 32];
        let input = &mut values[..self.count];
        for (i, value) in input.iter_mut().enumerate() {
            *value = self.number(self.component, i + 2);
        }
        self.source.color(input, budget)
    }

    fn triangles(&mut self, columns: Option<usize>, budget: &mut Budget<'_>) -> Option<Mesh> {
        let width = self.flag + 2 * self.coordinate + self.component * self.count;
        let end = self.data.len() * 8;
        let mut corners = Vec::new();
        let mut triangles = Vec::new();
        let mut triangle = [Corner::default(); 3];
        let mut known = 0;
        while self.at + width <= end
            && triangles.len() < MOST_TRIANGLES
            && corners.len() < MOST_TRIANGLES
            && budget.left() > 0
        {
            let kind = self.mark();
            let corner = Corner { point: self.point(), color: self.color(budget) };
            self.at = self.at.next_multiple_of(8);
            if columns.is_some() {
                corners.push(corner);
                continue;
            }
            if known == 3 {
                if kind == 0 {
                    known = 0;
                } else {
                    if kind == 1 {
                        triangle[0] = triangle[1];
                    }
                    triangle[1] = triangle[2];
                    known = 2;
                }
            }
            triangle[known] = corner;
            known += 1;
            if known == 3 {
                if !budget.spend(128) {
                    return None;
                }
                triangles.push(triangle);
            }
        }
        let Some(columns) = columns else { return Some(Mesh::Free(triangles)) };
        let cells = (corners.len() / columns).saturating_sub(1) * (columns - 1);
        charge_triangles(cells * 2, budget)?;
        Some(Mesh::Lattice { corners, columns })
    }

    fn patches(&mut self, total: usize, budget: &mut Budget<'_>) -> Option<Mesh> {
        let end = self.data.len() * 8;
        let mut patches = Vec::new();
        let mut points = [[0.; 2]; 16];
        let mut colors = [[0.; 4]; 4];
        while self.at + self.flag < end && patches.len() * 2 * PARTS * PARTS < MOST_TRIANGLES && budget.left() > 0 {
            let kind = self.mark();
            let reuse = kind != 0 && !patches.is_empty();
            let known = if reuse { 4 } else { 0 };
            let shades = if reuse { 2 } else { 0 };
            let need = (total - known) * self.coordinate * 2 + (4 - shades) * self.component * self.count;
            if self.at + need > end {
                break;
            }
            if reuse {
                let edge: [Point; 4] = std::array::from_fn(|i| points[(3 * kind + i) % 12]);
                points[..4].copy_from_slice(&edge);
                let pair = [colors[kind], colors[(kind + 1) % 4]];
                colors[..2].copy_from_slice(&pair);
            }
            for point in &mut points[known..total] {
                *point = self.point();
            }
            for color in &mut colors[shades..] {
                *color = self.color(budget);
            }
            self.at = self.at.next_multiple_of(8);
            charge_triangles(2 * PARTS * PARTS, budget)?;
            patches.push(Patch::new(&points, colors, total == 16));
        }
        Some(Mesh::Patches(patches))
    }
}

fn charge_triangles(count: usize, budget: &mut Budget<'_>) -> Option<()> {
    for _ in 0..count {
        if !budget.spend(128) {
            return None;
        }
    }
    Some(())
}

impl Mesh {
    pub(super) fn read<'a>(
        kind: i64,
        data: &[u8],
        values: &Dict<'a>,
        file: &mut File<'a>,
        source: &Source<'a>,
    ) -> Option<Self> {
        let coordinate = file.integer(values.get("BitsPerCoordinate"))?;
        if !matches!(coordinate, 1 | 2 | 4 | 8 | 12 | 16 | 24 | 32) {
            return None;
        }
        let component = file.integer(values.get("BitsPerComponent"))?;
        if !matches!(component, 1 | 2 | 4 | 8 | 12 | 16) {
            return None;
        }
        let decode = file.numbers(values.get("Decode"))?;
        let flag = if kind == 5 { 0 } else { file.integer(values.get("BitsPerFlag")).unwrap_or(8) };
        let count = if source.function.is_some() { 1 } else { source.space.components() };
        if !matches!(flag, 0 | 2 | 4 | 8) || decode.len() < 4 + 2 * count || !file.budget.charge(data.len(), 4) {
            return None;
        }
        let mut reader = Reader {
            data,
            at: 0,
            flag: flag as usize,
            coordinate: coordinate as usize,
            component: component as usize,
            count,
            decode: &decode,
            source,
        };
        match kind {
            4 => reader.triangles(None, &mut file.budget),
            5 => {
                let columns = file.integer(values.get("VerticesPerRow")).filter(|n| (2..1 << 16).contains(n))?;
                reader.triangles(Some(columns as usize), &mut file.budget)
            }
            6 | 7 => reader.patches(if kind == 6 { 12 } else { 16 }, &mut file.budget),
            _ => None,
        }
    }

    pub(super) fn paint(
        self,
        matrix: Matrix,
        width: usize,
        height: usize,
        clear: Color,
        budget: &mut Budget<'_>,
    ) -> Option<Sheet> {
        let count = width.checked_mul(height)?;
        let hold = budget.hold(count.checked_mul(16)?)?;
        if width == 0 || height == 0 || !budget.spend(count) {
            return None;
        }
        let mut sheet = Sheet { width, height, pixels: vec![clear; count], _hold: hold };
        match self {
            Self::Free(triangles) => {
                for corners in triangles {
                    sheet.triangle(matrix, corners, budget)?;
                }
            }
            Self::Lattice { corners, columns } => sheet.lattice(matrix, &corners, columns, budget)?,
            Self::Patches(patches) => {
                let steps: [[f64; 4]; SIDE] = std::array::from_fn(|i| {
                    let t = i as f64 / PARTS as f64;
                    let s = 1.0 - t;
                    [s * s * s, 3.0 * t * s * s, 3.0 * t * t * s, t * t * t]
                });
                for patch in patches {
                    let corners = patch.corners(&steps);
                    sheet.lattice(matrix, &corners, SIDE, budget)?;
                }
            }
        }
        Some(sheet)
    }
}

impl Patch {
    fn new(p: &[Point; 16], colors: [Color; 4], tensor: bool) -> Self {
        let mut grid = [
            [p[0], p[11], p[10], p[9]],
            [p[1], p[12], p[15], p[8]],
            [p[2], p[13], p[14], p[7]],
            [p[3], p[4], p[5], p[6]],
        ];
        if !tensor {
            for (row, column) in [(1, 1), (1, 2), (2, 1), (2, 2)] {
                let near = if row == 1 { 0 } else { 3 };
                let side = if column == 1 { 0 } else { 3 };
                let far = 3 - near;
                let other = 3 - side;
                grid[row][column] = std::array::from_fn(|axis| {
                    let mut sum = (grid[near][column][axis] + grid[row][side][axis]) * 6.;
                    sum -= grid[near][side][axis] * 4.;
                    sum -= (grid[near][other][axis] + grid[far][side][axis]) * 2.;
                    sum += (grid[far][column][axis] + grid[row][other][axis]) * 3.;
                    sum -= grid[far][other][axis];
                    sum / 9.
                });
            }
        }
        Self { grid, colors }
    }

    fn corners(&self, steps: &[[f64; 4]; SIDE]) -> [Corner; SIDE * SIDE] {
        let mut corners = [Corner::default(); SIDE * SIDE];
        for (u, row) in corners.as_chunks_mut::<SIDE>().0.iter_mut().enumerate() {
            let across = u as f32 / PARTS as f32;
            let near = mix(self.colors[0], self.colors[1], across);
            let far = mix(self.colors[3], self.colors[2], across);
            for (v, corner) in row.iter_mut().enumerate() {
                for (i, line) in self.grid.iter().enumerate() {
                    for (j, point) in line.iter().enumerate() {
                        let weight = steps[u][i] * steps[v][j];
                        corner.point[0] += point[0] * weight;
                        corner.point[1] += point[1] * weight;
                    }
                }
                corner.color = mix(near, far, v as f32 / PARTS as f32);
            }
        }
        corners
    }
}

fn mix(a: Color, b: Color, t: f32) -> Color {
    std::array::from_fn(|i| a[i] * (1.0 - t) + b[i] * t)
}

pub(super) struct Sheet {
    width: usize,
    height: usize,
    pixels: Vec<Color>,
    _hold: Hold,
}

fn clip_edge(lo: &mut f64, hi: &mut f64, slope: f64, rhs: f64, tol: f64) {
    if slope == 0.0 {
        if rhs > tol {
            *hi = *lo - 1.0;
        }
        return;
    }
    let bound = (rhs - tol) / slope;
    if !bound.is_finite() {
        return;
    }
    if slope > 0.0 {
        if bound > *lo {
            *lo = bound;
        }
    } else if bound < *hi {
        *hi = bound;
    }
}

impl Sheet {
    #[cfg(test)]
    pub(super) fn pixels(&self) -> &[Color] {
        &self.pixels
    }

    pub(super) fn look_up(&mut self, colors: &[Color; 256], clear: Color) {
        for pixel in &mut self.pixels {
            *pixel = if pixel[3] > 0. {
                let [red, green, blue, _] = colors[(pixel[0] * 255. + 0.5) as u8 as usize];
                [red, green, blue, 1.]
            } else {
                clear
            };
        }
    }

    pub(super) fn row(&self, x: usize, y: usize, out: &mut [Color], clear: Color) {
        if x >= self.width || y >= self.height {
            out.fill(clear);
            return;
        }
        let start = y * self.width + x;
        let count = out.len().min(self.width - x);
        out[..count].copy_from_slice(&self.pixels[start..start + count]);
        out[count..].fill(clear);
    }

    fn lattice(&mut self, matrix: Matrix, corners: &[Corner], columns: usize, budget: &mut Budget<'_>) -> Option<()> {
        let rows = corners.chunks_exact(columns);
        for (row, next) in rows.clone().zip(rows.skip(1)) {
            for i in 0..columns - 1 {
                self.triangle(matrix, [row[i], row[i + 1], next[i]], budget)?;
                self.triangle(matrix, [row[i + 1], next[i], next[i + 1]], budget)?;
            }
        }
        Some(())
    }

    fn triangle(&mut self, matrix: Matrix, corners: [Corner; 3], budget: &mut Budget<'_>) -> Option<()> {
        let [[x, y], [x1, y1], [x2, y2]] = corners.map(|corner| matrix.apply(corner.point));
        let (u, v) = (x1 - x, y1 - y);
        let (s, t) = (x2 - x, y2 - y);
        let area = u * t - s * v;
        if area == 0.0 || !area.is_finite() {
            return Some(());
        }
        let left = nearest(x.min(x1).min(x2).floor(), 0, self.width as i64) as usize;
        let right = nearest(x.max(x1).max(x2).ceil(), 0, self.width as i64) as usize;
        let top = nearest(y.min(y1).min(y2).floor(), 0, self.height as i64) as usize;
        let bottom = nearest(y.max(y1).max(y2).ceil(), 0, self.height as i64) as usize;
        if !budget.charge((right - left) * (bottom - top) + 32, 4) {
            return None;
        }
        if left >= right || top >= bottom {
            return Some(());
        }
        let [a, b, c] = corners.map(|corner| corner.color);
        let width = right - left;
        let height = bottom - top;
        let clip = (width > 16 && height > 1 && width.saturating_mul(height) >= 256).then(|| {
            let abs_area = area.abs();
            let sign = if area > 0.0 { 1.0 } else { -1.0 };
            let max_x = (left as f64 + 0.5 - x).abs().max((right as f64 - 0.5 - x).abs());
            let max_y = (top as f64 + 0.5 - y).abs().max((bottom as f64 - 0.5 - y).abs());
            let mag = (t.abs() + v.abs()) * max_x + (s.abs() + u.abs()) * max_y + abs_area * 1.002;
            let safe_coord = x.abs() < 1e9 && y.abs() < 1e9 && max_x < 1e9 && max_y < 1e9;
            (abs_area >= 1e-100 && safe_coord && mag.is_finite() && mag < 1e100).then_some((
                sign,
                mag * (f64::EPSILON * 64.0),
                -0.001 * abs_area,
                -1.001 * abs_area,
                sign * t,
                -sign * v,
                -sign * (t - v),
                left as f64 + 0.5 - x,
                (right - 1) as f64 + 0.5 - x,
            ))
        }).flatten();
        for row in top..bottom {
            let dy = row as f64 + 0.5 - y;
            let (col_start, col_end) = if let Some((sign, tol, low_edge, high_edge, s2, s3, s1, dx_left, dx_right)) = clip {
                let (mut lo, mut hi) = (dx_left, dx_right);
                clip_edge(&mut lo, &mut hi, s2, sign * s * dy + low_edge, tol);
                clip_edge(&mut lo, &mut hi, s3, -sign * u * dy + low_edge, tol);
                clip_edge(&mut lo, &mut hi, s1, sign * (u - s) * dy + high_edge, tol);
                if lo > hi {
                    continue;
                }
                let start = ((lo + x - 0.5).floor() - 1.0).max(left as f64);
                let end = ((hi + x - 0.5).ceil() + 2.0).min(right as f64);
                if !(start.is_finite() && end.is_finite()) || start >= end {
                    continue;
                }
                (start as usize, end as usize)
            } else {
                (left, right)
            };
            let offset = row * self.width;
            for (column, pixel) in self.pixels[offset + col_start..offset + col_end].iter_mut().enumerate() {
                let dx = (column + col_start) as f64 + 0.5 - x;
                let second = (dx * t - s * dy) / area;
                let third = (u * dy - dx * v) / area;
                if second >= -0.001 && third >= -0.001 && second + third <= 1.001 {
                    let first = (1.0 - second - third) as f32;
                    for i in 0..3 {
                        pixel[i] = a[i] * first + b[i] * second as f32 + c[i] * third as f32;
                    }
                    pixel[3] = 1.0;
                }
            }
        }
        Some(())
    }
}
