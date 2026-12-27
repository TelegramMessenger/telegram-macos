use super::{Painter, State, polygon};
use crate::{
    Bytes, Dict, File, Lexer, Object, PageBox, Reference, Stream,
    budget::Budget,
    canvas::{Brush, Canvas, PictureBrush, Sheet, Stencil},
    color::{Color, ColorSpace},
    function::Function,
    matrix::Matrix,
    picture::{Picture, Plate, Veil, steps},
    space,
};
use path_raster::{Contours, Point, light};
use std::collections::HashMap;

const MOST_PICTURES: usize = 64 << 20;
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
    if let Some(back) = state.matrix.inverse() {
        fill(canvas, state, &PictureBrush::new(picture, back), budget);
    }
}

fn levels(pixels: &[u8], output: &mut [u8], backdrop: Option<f32>, curve: &[u8; 256]) {
    let rows = pixels.as_chunks::<4>().0;
    if let Some(backdrop) = backdrop {
        for (&[r, g, b, a], out) in rows.iter().zip(output) {
            let value =
                0.3 * f32::from(r) + 0.59 * f32::from(g) + 0.11 * f32::from(b) + backdrop * (1. - f32::from(a) / 255.);
            *out = curve[usize::from((value + 0.5).min(255.) as u8)];
        }
    } else {
        for (pixel, out) in rows.iter().zip(output) {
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
            self.draw_plate(&plate, None, None, None, resources);
        }
    }

    pub(super) fn image(&mut self, stream: &Stream<'a>, reference: Option<Reference>, resources: &Dict<'a>) {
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
        let Some(mut plate) = Plate::read(self.file.plain(stream), dict, resources, self.file, false, size) else {
            return;
        };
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
        self.draw_plate(&plate, reference, veil, matte, resources);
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
        veil: Option<Veil>,
        matte: Option<Color>,
        resources: &Dict<'a>,
    ) {
        let size = extent(self.state.matrix);
        let (across, down) = steps(size, plate.width() as i64, plate.height() as i64);
        if plate.is_stencil() {
            if let Some(back) = self.state.matrix.inverse()
                && let Some(paint) = self.paint(&self.state.fill.clone(), resources)
                && let Some(shares) = plate.veil(across, down, &mut self.file.budget)
            {
                let brush = Stencil::new(paint, &shares, back);
                fill(&mut self.canvas, &self.state, &brush, &mut self.file.budget);
            }
            return;
        }
        let smooth = plate.is_smooth() || size[0] < plate.width() as f64 * 2. && size[1] < plate.height() as f64 * 2.;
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
        if let Some(bounds) = self.file.bounds(dict.get("BBox")) {
            let shape = polygon(bounds.corners().map(|p| matrix.apply(p)));
            self.state.clip = self.canvas.clip(&shape, false, &self.state.clip, &mut self.file.budget);
        }
        self.run(data, &own);
        let layer = self.canvas.end();
        self.state = outer;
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
        let mut mask = vec![0; count];
        levels(layer.values(), &mut mask, luminosity.then_some(backdrop), &curve);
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
}
