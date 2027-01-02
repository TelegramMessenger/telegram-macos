use super::{Painter, State, paint::Paint, polygon};
use crate::{
    Bytes, Dict, File, Lexer, Object, PageBox, Reference, Stream,
    budget::{Bill, Budget},
    canvas::{Brush, Canvas, Clip, PictureBrush, Sheet, Stencil},
    color::{Color, ColorSpace},
    function::Function,
    matrix::Matrix,
    picture::{Picture, Plate, Veil, steps},
    space,
};
use path_raster::{Contours, Point, light};
use std::{collections::HashMap, rc::Rc};

const MOST_PICTURES: usize = 64 << 20;
const MOST_SHARES: usize = 1 << 20;
const FIELDS: [(&str, &str); 10] = [
    ("W", "Width"),
    ("H", "Height"),
    ("BPC", "BitsPerComponent"),
    ("CS", "ColorSpace"),
    ("F", "Filter"),
    ("DP", "DecodeParms"),
    ("IM", "ImageMask"),
    ("D", "Decode"),
    ("I", "Interpolate"),
    ("Mask", "Mask"),
];

type Steps = (usize, usize);

struct Cached {
    steps: Steps,
    picture: Picture,
}

#[derive(Default)]
pub(super) struct Pictures(HashMap<Reference, Cached>);

impl Pictures {
    fn get(&self, reference: Reference, steps: Steps) -> Option<&Picture> {
        self.0.get(&reference).filter(|entry| entry.steps == steps).map(|entry| &entry.picture)
    }

    fn insert(&mut self, reference: Reference, steps: Steps, picture: Picture) -> &Picture {
        let size = picture.pixels().len();
        if self.0.len() > 16
            || size + self.0.values().map(|entry| entry.picture.pixels().len()).sum::<usize>() > MOST_PICTURES
        {
            self.0.clear();
        }
        &self.0.entry(reference).insert_entry(Cached { steps, picture }).into_mut().picture
    }
}

struct Shape {
    shares: Rc<Veil>,
    plate: (usize, usize),
    bill: Bill,
}

#[derive(Default)]
pub(crate) struct Stencils(HashMap<(Reference, Steps), Shape>);

impl Stencils {
    fn insert(&mut self, key: (Reference, Steps), shape: Shape) {
        let size = shape.shares.values().len();
        let kept: usize = self.0.values().map(|shape| shape.shares.values().len()).sum();
        if self.0.len() >= 64 || size + kept > MOST_SHARES {
            self.0.clear();
        }
        if size <= MOST_SHARES {
            self.0.insert(key, shape);
        }
    }
}

fn inline_values<'a>(lexer: &mut Lexer<'a>) -> Option<Dict<'a>> {
    let mut values: [Option<Object<'a>>; FIELDS.len()] = [const { None }; FIELDS.len()];
    let mut short = [false; FIELDS.len()];
    while let Some(key) = lexer.next() {
        if key.word() == Some("ID") {
            break;
        }
        let name = key.name()?;
        let value = lexer.next()?;
        if let Some(i) = FIELDS.iter().position(|&(alias, full)| alias == name || full == name) {
            let alias = FIELDS[i].0 == name;
            if alias || !short[i] {
                values[i] = Some(value);
                short[i] = alias;
            }
        }
    }
    let pairs =
        FIELDS.into_iter().zip(values).filter_map(|((_, key), value)| Some((Bytes::new(key.as_bytes()), value?)));
    Some(Dict::new(pairs.collect()))
}

fn inline_size<'a>(dict: &Dict<'a>, resources: &Dict<'a>, file: &mut File<'a>) -> Option<usize> {
    if dict.get("Filter").is_some() {
        return None;
    }
    let width = dict.get("Width")?.integer()?;
    let height = dict.get("Height")?.integer()?;
    if !(1..1 << 16).contains(&width) || !(1..1 << 16).contains(&height) {
        return None;
    }
    let (count, bits) = if dict.get("ImageMask").and_then(Object::flag) == Some(true) {
        (1, 1)
    } else {
        let bits = dict.get("BitsPerComponent").and_then(Object::integer).unwrap_or(8);
        let count = ColorSpace::read(dict.get("ColorSpace"), resources, file).map_or(1, |space| space.components());
        (count, bits.clamp(1, 16) as usize)
    };
    Some((width as usize * count * bits).div_ceil(8).saturating_mul(height as usize))
}

fn inline_end(bytes: &[u8], start: usize, size: Option<usize>) -> usize {
    let first = start.saturating_add(size.unwrap_or(0)).min(bytes.len());
    let mut end = first;
    while end + 1 < bytes.len() {
        if bytes[end] == b'E'
            && bytes[end + 1] == b'I'
            && (end == start || space(bytes[end - 1]))
            && bytes.get(end + 2).is_none_or(|&b| space(b))
            && (size.is_some() && end - first < 4
                || bytes[end + 2..].iter().take(10).all(|&b| space(b) && b != 0 || (32..=126).contains(&b)))
        {
            break;
        }
        end += 1;
    }
    end
}

fn extent(matrix: Matrix) -> Point {
    let [a, b, c, d, ..] = matrix.0;
    [(a * a + b * b).sqrt(), (c * c + d * d).sqrt()]
}

fn frame(matrix: Matrix) -> Contours {
    let mut corners = PageBox { left: 0., bottom: 0., right: 1., top: 1. }.corners().map(|p| matrix.apply(p));
    let [a, b, c, d, ..] = matrix.0;
    if b.abs() + c.abs() < 1e-6 || a.abs() + d.abs() < 1e-6 {
        let [mut left, mut bottom] = corners[0];
        let [mut right, mut top] = corners[0];
        for &[x, y] in &corners[1..] {
            if x < left {
                left = x
            }
            if y < bottom {
                bottom = y
            }
            if x > right {
                right = x
            }
            if y > top {
                top = y
            }
        }
        corners = PageBox {
            left: (left + 0.01).floor(),
            bottom: (bottom + 0.01).floor(),
            right: (right - 0.01).ceil(),
            top: (top - 0.01).ceil(),
        }
        .corners();
    }
    polygon(corners)
}

fn fill(canvas: &mut Canvas, state: &State<'_>, brush: &impl Brush, budget: &mut Budget<'_>) {
    canvas.fill(
        &frame(state.matrix),
        false,
        brush,
        state.fill_alpha,
        state.blend,
        &state.clip,
        state.mask.as_ref(),
        budget,
    );
}

fn draw(canvas: &mut Canvas, state: &State<'_>, picture: &Picture, budget: &mut Budget<'_>) {
    let Some(back) = state.matrix.inverse() else { return };
    if let Some(curves) = &state.transfer {
        if let Some(picture) = picture.mapped(curves, budget) {
            fill(canvas, state, &PictureBrush::new(&picture, back), budget);
        }
    } else {
        fill(canvas, state, &PictureBrush::new(picture, back), budget);
    }
}

const fn channel_lut(factor: f32) -> [f32; 256] {
    let mut table = [0.0; 256];
    let mut i = 0;
    while i < 256 {
        table[i] = factor * i as f32;
        i += 1;
    }
    table
}

const RED: [f32; 256] = channel_lut(0.3);
const GREEN: [f32; 256] = channel_lut(0.59);
const BLUE: [f32; 256] = channel_lut(0.11);

struct Luminosity {
    alpha: [f32; 256],
    empty: u8,
}

impl Luminosity {
    fn new(backdrop: f32, curve: &[u8; 256]) -> Self {
        Self {
            alpha: std::array::from_fn(|i| backdrop * (1. - i as f32 / 255.)),
            empty: curve[usize::from((backdrop + 0.5).min(255.) as u8)],
        }
    }

    fn pixel(&self, pixel: &[u8; 4], curve: &[u8; 256]) -> u8 {
        let value = ((RED[usize::from(pixel[0])] + GREEN[usize::from(pixel[1])]) + BLUE[usize::from(pixel[2])])
            + self.alpha[usize::from(pixel[3])];
        curve[usize::from((value + 0.5).min(255.) as u8)]
    }

    fn map(&self, pixels: &[u8], output: &mut [u8], curve: &[u8; 256]) {
        let mut last_px = 0;
        let mut last_out = self.empty;
        for (pixel, dst) in pixels.as_chunks::<4>().0.iter().zip(output) {
            let bits = u32::from_ne_bytes(*pixel);
            if bits == 0 {
                *dst = self.empty;
            } else {
                if bits != last_px {
                    last_px = bits;
                    last_out = self.pixel(pixel, curve);
                }
                *dst = last_out;
            }
        }
    }
}

fn levels(pixels: &[u8], output: &mut [u8], backdrop: Option<f32>, curve: &[u8; 256]) {
    if let Some(backdrop) = backdrop {
        Luminosity::new(backdrop, curve).map(pixels, output, curve);
    } else {
        for (pixel, out) in pixels.as_chunks::<4>().0.iter().zip(output) {
            *out = curve[usize::from(pixel[3])];
        }
    }
}

impl<'a> Painter<'_, 'a> {
    pub(super) fn inline(&mut self, lexer: &mut Lexer<'a>, bytes: &Bytes<'a>, resources: &Dict<'a>) {
        let Some(dict) = inline_values(lexer) else { return };
        let start = (lexer.at + 1).min(bytes.len());
        let end = inline_end(bytes, start, inline_size(&dict, resources, self.file));
        lexer.at = (end + 2).min(bytes.len());
        if self.hidden == 0
            && !self.text_only
            && let Some(plate) = Plate::read(
                bytes.shared_slice(start..end),
                &dict,
                resources,
                self.file,
                false,
                extent(self.state.matrix),
            )
        {
            self.draw_plate(&plate, None, None, None, None, resources);
        }
    }

    pub(super) fn image(&mut self, stream: &Stream<'a>, reference: Option<Reference>, resources: &Dict<'a>) {
        let dict = &stream.dictionary;
        let own = self.file.stream(dict.get("SMask")).is_some()
            || self.file.integer(dict.get("SMaskInData")).is_some_and(|kind| kind > 0);
        let outer = if own { self.state.mask.take() } else { None };
        self.picture(stream, reference, resources);
        if own {
            self.state.mask = outer;
        }
    }

    fn picture(&mut self, stream: &Stream<'a>, reference: Option<Reference>, resources: &Dict<'a>) {
        if self.state.clip.is_empty() {
            return;
        }
        let dict = &stream.dictionary;
        let size = extent(self.state.matrix);
        let width = self.file.integer(dict.get("Width")).unwrap_or(1);
        let height = self.file.integer(dict.get("Height")).unwrap_or(1);
        if let Some(picture) = reference.and_then(|key| self.pictures.get(key, steps(size, width, height))) {
            return draw(&mut self.canvas, &self.state, picture, &mut self.file.budget);
        }
        if let Some(key) = reference
            && let Some(shape) = self.file.stencils.0.get(&(key, steps(size, width, height)))
            && self.file.budget.repeat(&shape.bill)
        {
            let (shares, plate) = (shape.shares.clone(), shape.plate);
            if let Some((paint, back)) = self.ink(resources)
                && (0..plate.1).all(|_| self.file.budget.charge(plate.0, 2))
            {
                self.press(paint, &shares, back);
            }
            return;
        }
        let (plate, bill) =
            Budget::record(self.file, |file| Plate::read(file.plain(stream), dict, resources, file, false, size));
        let Some(mut plate) = plate else { return };
        let bill =
            bill.filter(|_| plate.is_bitmap() && (plate.width() as i64, plate.height() as i64) == (width, height));
        let mut veil = None;
        let mut matte = None;
        if let Some(mask) = self.file.stream(dict.get("SMask")).or_else(|| self.file.stream(dict.get("Mask")))
            && !plate.is_stencil()
            && let Some(other) = Plate::read(self.file.plain(&mask), &mask.dictionary, resources, self.file, true, size)
        {
            let (across, down) = steps(size, other.width() as i64, other.height() as i64);
            veil = other.veil(across, down, &mut self.file.budget);
            if other.is_stencil() {
                if let Some(veil) = &mut veil {
                    veil.turn();
                }
            } else if other.whole() == plate.whole() {
                matte = self.matte(&mask.dictionary, &plate);
            }
        } else if let Some(other) = plate.opacity() {
            let (across, down) = steps(size, other.width() as i64, other.height() as i64);
            veil = other.veil(across, down, &mut self.file.budget);
            if plate.is_premultiplied() {
                matte = self.matte(dict, &plate).or(Some([0.; 4]));
            }
        }
        self.draw_plate(&plate, reference, bill, veil, matte, resources);
    }

    fn ink(&mut self, resources: &Dict<'a>) -> Option<(Paint<'a>, Matrix)> {
        let back = self.state.matrix.inverse()?;
        Some((self.paint(&self.state.fill.clone(), resources)?, back))
    }

    fn press(&mut self, paint: Paint<'a>, shares: &Veil, back: Matrix) {
        fill(&mut self.canvas, &self.state, &Stencil::new(paint, shares, back), &mut self.file.budget);
    }

    fn matte(&mut self, dict: &Dict<'a>, plate: &Plate<'a>) -> Option<Color> {
        let input = self.file.numbers(dict.get("Matte"))?;
        (input.len() == plate.space().components())
            .then(|| plate.space().color(&input, &mut self.file.budget).map(|n| n * 255.))
    }

    fn draw_plate(
        &mut self,
        plate: &Plate<'a>,
        reference: Option<Reference>,
        bill: Option<Bill>,
        veil: Option<Veil>,
        matte: Option<Color>,
        resources: &Dict<'a>,
    ) {
        let size = extent(self.state.matrix);
        let (across, down) = steps(size, plate.width() as i64, plate.height() as i64);
        if plate.is_stencil() {
            let Some((paint, back)) = self.ink(resources) else { return };
            let Some(shares) = plate.veil(across, down, &mut self.file.budget) else { return };
            let shares = Rc::new(shares.free());
            self.press(paint, &shares, back);
            if let Some(key) = reference
                && let Some(bill) = bill
            {
                let shape = Shape { shares, plate: (plate.width(), plate.height()), bill };
                self.file.stencils.insert((key, (across, down)), shape);
            }
            return;
        }
        let (width, height) = veil.as_ref().map_or((0, 0), |veil| (veil.width(), veil.height()));
        let (width, height) = (width.max(plate.width()) as f64, height.max(plate.height()) as f64);
        let smooth = plate.is_smooth() || size[0] < width * 2. && size[1] < height * 2.;
        let Some(picture) = plate.picture(across, down, veil.as_ref(), matte, smooth, &mut self.file.budget) else {
            return;
        };
        drop(veil);
        let picture = if let Some(key) = reference
            && picture.pixels().len() < MOST_PICTURES / 4
        {
            let (width, height) = plate.whole();
            self.pictures.insert(key, steps(size, width as i64, height as i64), picture)
        } else {
            &picture
        };
        draw(&mut self.canvas, &self.state, picture, &mut self.file.budget);
    }

    pub(super) fn soft_mask(&mut self, values: &Dict<'a>, resources: &Dict<'a>) -> Option<Sheet> {
        let stream = self.file.stream(values.get("G"))?;
        let data = self.file.data(&stream)?;
        if self.depth >= 12 || !self.canvas.begin(&mut self.file.budget) {
            return None;
        }
        let dict = &stream.dictionary;
        let own = self.file.dictionary(dict.get("Resources")).unwrap_or_else(|| resources.clone());
        let luminosity = self.file.name(values.get("S")).as_deref() == Some(b"Luminosity");
        let matrix = Matrix(self.file.matrix(dict.get("Matrix"))) * self.state.matrix;
        let outer = std::mem::replace(&mut self.state, State::new(matrix, self.canvas.whole()));
        let parent = std::mem::replace(&mut self.base, matrix);
        if let Some(bounds) = self.file.bounds(dict.get("BBox")) {
            let shape = polygon(bounds.corners().map(|p| matrix.apply(p)));
            self.state.clip = self.canvas.clip(&shape, false, &self.state.clip, &mut self.file.budget);
        }
        let clip = &self.state.clip;
        let frame = Clip::new(clip.left, clip.top, clip.right, clip.bottom);
        self.run(data, &own);
        let layer = self.canvas.end();
        self.state = outer;
        self.base = parent;
        let mut backdrop = 0.;
        if luminosity && let Some(color) = self.file.numbers(values.get("BC")) {
            let space = self
                .file
                .dictionary(dict.get("Group"))
                .and_then(|group| ColorSpace::read(group.get("CS"), &own, self.file))
                .unwrap_or(match color.len() {
                    1 => ColorSpace::Gray,
                    4 => ColorSpace::Cmyk,
                    _ => ColorSpace::Rgb,
                });
            backdrop = light(space.color(&color, &mut self.file.budget), false) * 255.;
        }
        let function = values.get("TR").and_then(|value| Function::read(Some(value), self.file));
        let curve = std::array::from_fn(|n| {
            let Some(function) = &function else { return n as u8 };
            let mut output = [0.; 32];
            let input = [n as f64 / 255.];
            let values = function.evaluate(&input, &mut output, &mut self.file.budget);
            (values.first().copied().unwrap_or(0.) * 255.).round() as u8
        });
        let count = self.canvas.width * self.canvas.height;
        let hold = self.file.budget.hold(count)?;
        if !self.file.budget.charge(count, 4) {
            return None;
        }
        let backdrop = luminosity.then_some(backdrop);
        let table = backdrop.map(|backdrop| Luminosity::new(backdrop, &curve));
        let empty = table.as_ref().map_or(curve[0], |table| table.empty);
        let mut mask = vec![empty; count];
        let width = self.canvas.width;
        if !frame.is_empty() {
            for y in frame.top..frame.bottom {
                let row = y * width + frame.left..y * width + frame.right;
                let pixels = &layer.values()[row.start * 4..row.end * 4];
                match &table {
                    Some(table) => table.map(pixels, &mut mask[row], &curve),
                    None => levels(pixels, &mut mask[row], None, &curve),
                }
            }
        }
        self.canvas.reuse(layer, &frame);
        Some(Sheet::new(mask, hold))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::budget::MOST_HELD;

    fn file() -> File<'static> {
        File::open(b"%PDF-\n1 0 obj<</Type/Catalog/Pages<<>>>>").expect("file")
    }

    fn values(bytes: &[u8]) -> Dict<'_> {
        inline_values(&mut Lexer::new(bytes, false)).expect("inline dictionary")
    }

    #[test]
    fn inline_aliases_win_and_size_rounds_each_row() {
        let mut file = file();
        let size = |dict: &Dict<'static>, file: &mut File<'static>| inline_size(dict, &Dict::default(), file);
        let dict = values(b"/W 1 /W 9 /Width 4 /H 2 /CS /RGB /BPC 1 /I true /Mask [0 5] ID");
        assert_eq!(dict.get("Width").and_then(Object::integer), Some(9));
        assert_eq!(dict.get("Interpolate").and_then(Object::flag), Some(true));
        assert!(matches!(dict.get("Mask"), Some(Object::Array(_))));
        assert_eq!(size(&dict, &mut file), Some(8));
        let left = file.budget.left();
        assert_eq!(size(&values(b"/IM true /W 9 /H 2 /BPC 16 /CS /RGB ID"), &mut file), Some(4));
        assert_eq!(size(&values(b"/F /AHx /W 9 /H 2 ID"), &mut file), None);
        assert_eq!(size(&values(b"/W 65536 /H 2 ID"), &mut file), None);
        assert_eq!(file.budget.left(), left);
        assert!(inline_values(&mut Lexer::new(b"/W 1 /H", false)).is_none());
    }

    #[test]
    fn inline_terminator_distinguishes_binary_data_and_truncated_input() {
        let bytes = b"AB EI \xff CD EI q";
        assert_eq!(inline_end(bytes, 0, None), 11);
        assert_eq!(inline_end(bytes, 0, Some(2)), 3);
        assert_eq!(inline_end(bytes, 0, Some(5)), 11);
        assert_eq!(inline_end(b"xxEI EIq EI", 0, None), 9);
        assert_eq!(inline_end(b"ABC", 1, None), 2);
        assert_eq!(inline_end(b"ABC", 1, Some(9)), 3);
        assert_eq!(inline_end(b"", 0, None), 0);
    }

    #[test]
    fn image_frame_snaps_only_when_axis_aligned() {
        let mirrored = Matrix([-5., 0., 0., 2., 6.001, 1.992]);
        assert_eq!(frame(mirrored).points(), &[[1., 2.], [6., 2.], [6., 4.], [1., 4.]]);
        let sheared = Matrix([2., 0.5, 0.25, 3., 0.5, 0.25]);
        assert_eq!(frame(sheared).points(), &[[0.5, 0.25], [2.5, 0.75], [2.75, 3.75], [0.75, 3.25]]);
        assert_eq!(steps(extent(Matrix([3., 4., 12., 5., 0., 0.])), 13, 100), (2, 7));
        assert_eq!(steps([0., f64::INFINITY], 1 << 40, 512), (4096, 1));
    }

    #[test]
    fn luminosity_uses_premultiplied_channels_then_applies_the_curve() {
        let pixels = [255, 0, 0, 255, 0, 127, 0, 128, 0, 0, 0, 0, 255, 255, 255, 255];
        let mut output = [0; 4];
        let curve = std::array::from_fn(|i| 255 - i as u8);
        levels(&pixels, &mut output, Some(100.), &curve);
        assert_eq!(output, [178, 130, 155, 0]);
        levels(&pixels, &mut output, None, &curve);
        assert_eq!(output, [0, 127, 255, 0]);
    }

    #[test]
    fn luminosity_table_matches_scalar_formula_exactly() {
        let reference = |pixels: &[u8], out: &mut [u8], backdrop: f32, curve: &[u8; 256]| {
            let empty = curve[usize::from((backdrop + 0.5).min(255.) as u8)];
            for (pixel, dst) in pixels.as_chunks::<4>().0.iter().zip(out) {
                *dst = if *pixel == [0; 4] {
                    empty
                } else {
                    let [r, g, b, a] = pixel.map(f32::from);
                    let value = 0.3 * r + 0.59 * g + 0.11 * b + backdrop * (1. - a / 255.);
                    curve[usize::from((value + 0.5).min(255.) as u8)]
                };
            }
        };
        let curve = std::array::from_fn(|i| (i.wrapping_mul(37).wrapping_add(13)) as u8);
        let samples = [0u8, 1, 127, 128, 254, 255];
        let mut pixels = vec![0; 16];
        for &r in &samples {
            for &g in &samples {
                for &b in &samples {
                    for &a in &samples {
                        pixels.extend_from_slice(&[r, g, b, a]);
                    }
                }
            }
        }
        pixels.extend_from_slice(&[10, 20, 30, 40, 0, 0, 0, 0, 255, 128, 64, 32]);
        for backdrop in [0., -0., 0.5, 1., 63.75, 100., 127.5, 255., -10., 300., f32::NAN, f32::INFINITY, f32::NEG_INFINITY] {
            for count in [0, 1, 3, 4, 5, 17, pixels.len() / 4] {
                let mut expected = vec![0; count];
                let mut actual = vec![0; count];
                reference(&pixels[..count * 4], &mut expected, backdrop, &curve);
                levels(&pixels[..count * 4], &mut actual, Some(backdrop), &curve);
                assert_eq!(actual, expected, "{backdrop:?} {count}");
            }
            let mut short_out = [0xAA; 3];
            let mut short_ref = [0xAA; 3];
            reference(&pixels[..20], &mut short_ref, backdrop, &curve);
            levels(&pixels[..20], &mut short_out, Some(backdrop), &curve);
            assert_eq!(short_out, short_ref, "short out {backdrop:?}");
        }
    }

    #[test]
    fn inline_image_in_a_soft_mask_preserves_the_parent_layer() {
        let pdf = b"%PDF-\n1 0 obj<</Type/Catalog/Pages<<>>>>endobj\n2 0 obj<<>>stream\n2 0 0 1 0 0 cm BI /W 2 /H 1 /CS /G /F /AHx ID 00ff> EI\nendstream endobj";
        let mask = b"<</S/Luminosity/G 2 0 R/BC[.25]/TR<</FunctionType 2/Domain[0 1]/C0[1]/C1[0]/N 1>>>>";
        let Some(Object::Dictionary(dict)) = Lexer::new(mask, true).next() else { panic!() };
        let mut file = File::open(pdf).expect("file");
        let mut canvas = Canvas::new(4, 1, &mut file.budget).expect("canvas");
        canvas.erase(255);
        let mut painter = Painter::new(&mut file, canvas, Matrix::default(), false, &());
        let sheet = painter.soft_mask(&dict, &Dict::default()).expect("mask");
        assert_eq!(sheet.values(), &[255, 0, 191, 191]);
        assert_eq!(painter.canvas.pixels, [255; 16]);
        assert_eq!(painter.state.matrix, Matrix::default());
        painter.depth = 12;
        let data = painter.file.budget.data();
        assert!(painter.soft_mask(&dict, &Dict::default()).is_none());
        assert!(painter.file.budget.data() < data);
    }

    #[test]
    fn none_separation_leaves_the_background_visible_without_an_explicit_mask() {
        let mut file = file();
        let dict = values(b"/W 1 /H 1 /CS [/Separation /None /DeviceGray <</FunctionType 2 /Domain [0 1] /N 1>>] ID");
        let plate = Plate::read(Bytes::new(&[42]), &dict, &Dict::default(), &mut file, false, [1.; 2]).expect("plate");
        let matrix = Matrix([40., 0., 0., 20., 0., 0.]);
        let back = matrix.inverse().expect("inverse");
        for smooth in [false, true] {
            let picture = plate.picture(1, 1, None, None, smooth, &mut file.budget).expect("picture");
            assert!(!picture.has_alpha());
            let mut canvas = Canvas::new(40, 20, &mut file.budget).expect("canvas");
            let green = [0, 255, 0, 255];
            canvas.pixels.as_chunks_mut::<4>().0.fill(green);
            let brush = PictureBrush::new(&picture, back);
            canvas.fill(
                &frame(matrix),
                false,
                &brush,
                1.,
                path_raster::Blend::Normal,
                &canvas.whole(),
                None,
                &mut file.budget,
            );
            assert!(canvas.pixels.as_chunks::<4>().0.iter().all(|&pixel| pixel == green));
        }
    }

    #[test]
    fn picture_cache_uses_both_steps_and_releases_evicted_buffers() {
        let mut file = file();
        let dict = values(b"/W 1 /H 1 /CS /G ID");
        let plate = Plate::read(Bytes::new(&[42]), &dict, &Dict::default(), &mut file, false, [1.; 2]).expect("plate");
        let mut pictures = Pictures::default();
        let key = |number| Reference { number, generation: 1 };
        let mut picture = || plate.picture(1, 1, None, None, false, &mut file.budget).expect("picture");
        for i in 1..=17 {
            pictures.insert(key(i), (1, 1), picture());
        }
        assert!(pictures.get(key(1), (1, 1)).is_some());
        assert!(pictures.get(key(1), (1, 2)).is_none());
        assert!(pictures.get(key(1), (2, 1)).is_none());
        pictures.insert(key(18), (1, 1), picture());
        assert!(pictures.get(key(1), (1, 1)).is_none());
        assert!(pictures.get(key(18), (1, 1)).is_some());
        assert!(file.budget.hold(MOST_HELD - 4).is_some());
        assert!(file.budget.hold(MOST_HELD - 3).is_none());
    }

    fn painter<'f, 'a>(file: &'f mut File<'a>, matrix: Matrix) -> Painter<'f, 'a> {
        let mut canvas = Canvas::new(8, 4, &mut file.budget).expect("canvas");
        canvas.erase(255);
        Painter::new(file, canvas, matrix, false, &())
    }

    #[test]
    fn a_stencil_used_again_costs_and_paints_the_same() {
        let pdf =
            b"%PDF-\n1 0 obj<</Type/Catalog/Pages<<>>>>endobj\n2 0 obj<</Subtype/Image/ImageMask true/Width 9/Height 3\
            /Filter/ASCIIHexDecode/Decode 3 0 R>>stream\na5805a00ff80>\nendstream endobj\n3 0 obj[1 0]endobj";
        let mut file = File::open(pdf).expect("file");
        let object = Object::Reference(Reference { number: 2, generation: 0 });
        let stream = file.stream(Some(&object)).expect("stream");
        let mut painter = painter(&mut file, Matrix([4., 0., 0., 3., 1., 0.]));
        let mut uses = Vec::new();
        for shared in [true, true, true, false] {
            if !shared {
                painter.file.stencils = Stencils::default();
            }
            painter.canvas.erase(255);
            let (left, data) = (painter.file.budget.left(), painter.file.budget.data());
            painter.image(&stream, object.reference(), &Dict::default());
            let cost = (left - painter.file.budget.left(), data - painter.file.budget.data());
            uses.push((cost, painter.canvas.pixels.clone()));
        }
        assert_eq!(painter.file.stencils.0.len(), 1);
        assert_eq!(uses[1], uses[3]);
        assert_eq!(uses[2], uses[3]);
        assert_eq!(uses[0].1, uses[3].1);
        painter.state.fill.color = [1., 0., 0., 1.];
        painter.canvas.erase(255);
        painter.image(&stream, object.reference(), &Dict::default());
        assert!(painter.canvas.pixels.as_chunks::<4>().0.iter().all(|pixel| pixel[0] == 255));
        assert!(painter.canvas.pixels.iter().any(|&value| value < 255));
        painter.file.clear_cache();
        assert!(painter.file.stencils.0.is_empty());
    }

    #[test]
    fn a_fax_stencil_of_other_columns_is_not_kept() {
        let pdf = b"%PDF-\n1 0 obj<</Type/Catalog/Pages<<>>>>endobj\n2 0 obj<</Subtype/Image/ImageMask true/Width 33/Height 1\
            /Filter/CCITTFaxDecode/DecodeParms<</K 0/Columns 8/Rows 1>>>>stream\n\x35\x14\nendstream endobj";
        let mut file = File::open(pdf).expect("file");
        let object = Object::Reference(Reference { number: 2, generation: 0 });
        let stream = file.stream(Some(&object)).expect("stream");
        let mut painter = painter(&mut file, Matrix([4., 0., 0., 3., 1., 0.]));
        painter.image(&stream, object.reference(), &Dict::default());
        assert!(painter.canvas.pixels.iter().any(|&value| value < 255));
        assert!(painter.file.stencils.0.is_empty());
    }

    #[test]
    fn a_soft_mask_reads_only_its_box_and_leaves_the_next_layer_empty() {
        let pdf = b"%PDF-\n1 0 obj<</Type/Catalog/Pages<<>>>>endobj\n2 0 obj<</BBox[2 1 5 3]>>stream\n\
            1 g 0 0 8 4 re f\nendstream endobj\n3 0 obj<</BBox[0 0 0 0]>>stream\n1 g 0 0 8 4 re f\nendstream endobj";
        let mut file = File::open(pdf).expect("file");
        let mut painter = painter(&mut file, Matrix::default());
        for (mask, inside, outside) in [
            (&b"<</S/Luminosity/G 2 0 R/BC[.5]>>"[..], 255, 128),
            (b"<</S/Alpha/G 2 0 R>>", 255, 0),
            (b"<</S/Luminosity/G 3 0 R>>", 0, 0),
        ] {
            let Some(Object::Dictionary(dict)) = Lexer::new(mask, true).next() else { panic!() };
            let sheet = painter.soft_mask(&dict, &Dict::default()).expect("mask");
            let expected: Vec<_> = (0..32)
                .map(|i| if (2..5).contains(&(i % 8)) && (1..3).contains(&(i / 8)) { inside } else { outside })
                .collect();
            assert_eq!(sheet.values(), expected);
            assert!(painter.canvas.begin(&mut painter.file.budget));
            assert_eq!(painter.canvas.pixels, [0; 128]);
            painter.canvas.end();
        }
    }
}
